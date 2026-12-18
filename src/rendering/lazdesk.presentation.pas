unit lazdesk.presentation;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.render,
  lazdesk.cursor;

type
  /// Optional renderer capability. Frame is always a complete immutable
  // snapshot. BaseSequence=0 requests a full refresh. A renderer must fall
  // back to a full refresh if it does not hold that exact base sequence.
  ILdFrameUpdateSink = interface
    ['{F31B238D-2C75-4AFB-A954-C25D286B0DA1}']
    /// Present an updated frame using damage relative to the supplied base sequence.
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
  end;

  /// An asynchronous sink acknowledges actual renderer acceptance separately.
  ILdPresentationFeedback = interface
    ['{B52D8C3D-EADA-4D0A-BA66-E73C0286D163}']
    function PresentedSequence: QWord;
  end;

  /// Thread-safe latest snapshot/clear/cursor mailbox. Session calls Consume;
  // GUI calls PresentTo on its own thread. Keep an interface reference alive.
  TLdPresentationMailbox = class(TInterfacedObject, ILdFrameSink,
    ILdFrameClearSink, ILdFrameUpdateSink, ILdCursorSink, ILdPresentationFeedback)
  private
    FLock: TRTLCriticalSection;
    FFrame: TLdFrame;
    FAreas: TLdRects;
    FCursor: TLdCursor;
    FBase,FGeneration,FSerial,FCursorSerial,FConfirmed: QWord;
    // Accessed only by the single presentation thread.
    FGuiGeneration,FGuiSerial,FGuiCursor,FGuiSequence: QWord;
  public
    constructor Create;
    destructor Destroy; override;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    function ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
    procedure ClearFrame;
    function PresentedSequence: QWord;
    /// Present at most one latest frame. Never holds the mailbox lock during
    // renderer calls. Call again on GUI timer/paint; no network work here.
    function PresentTo(const Sink: ILdFrameSink): TLdStatus;
  end;

/// Clear a sink if it implements the optional frame-clear interface.
procedure ClearFrameSink(const Sink: ILdFrameSink);

/// Use the update-aware sink when available, otherwise deliver the complete frame.
function DeliverFrame(const Sink: ILdFrameSink; const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;

implementation

uses
  SysUtils;

constructor TLdPresentationMailbox.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FGeneration := 1;
end;

destructor TLdPresentationMailbox.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdPresentationMailbox.Consume(const Frame: TLdFrame): TLdStatus;
begin
  Result := ConsumeUpdate(Frame,0,nil);
end;

function TLdPresentationMailbox.ConsumeUpdate(const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;
begin
  if not ValidFrame(Frame) then Exit(lsInvalid);
  EnterCriticalSection(FLock);
  try
    FFrame := Frame;
    FBase := BaseSequence;
    FAreas := Areas;
    Inc(FSerial);
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := lsOk;
end;

function TLdPresentationMailbox.ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
begin
  EnterCriticalSection(FLock);
  try
    FCursor := Cursor;
    Inc(FCursorSerial);
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := lsOk;
end;

procedure TLdPresentationMailbox.ClearFrame;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FGeneration);
    Inc(FSerial);
    Inc(FCursorSerial);
    FConfirmed := 0;
    FFrame := Default(TLdFrame);
    FAreas := nil;
    FBase := 0;
    FCursor := Default(TLdCursor);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdPresentationMailbox.PresentedSequence: QWord;
begin
  EnterCriticalSection(FLock);
  try Result := FConfirmed;
  finally LeaveCriticalSection(FLock); end;
end;

function TLdPresentationMailbox.PresentTo(const Sink: ILdFrameSink): TLdStatus;
var
  Frame: TLdFrame;
  Areas: TLdRects;
  Cursor: TLdCursor;
  CursorSink: ILdCursorSink;
  ClearSink: ILdFrameClearSink;
  Generation, Serial, CursorSerial, Base: QWord;
  Stale: Boolean;
begin
  if (Sink=nil) or not Supports(Sink,ILdFrameClearSink,ClearSink) then Exit(lsInvalid);
  EnterCriticalSection(FLock);
  try
    Frame := FFrame;
    Areas := FAreas;
    Cursor := FCursor;
    Generation := FGeneration;
    Serial := FSerial;
    CursorSerial := FCursorSerial;
    Base := FBase;
  finally
    LeaveCriticalSection(FLock);
  end;
  if (Generation=FGuiGeneration) and (Serial=FGuiSerial) and
    (CursorSerial=FGuiCursor) then Exit(lsAgain);
  if Generation<>FGuiGeneration then
  begin
    ClearFrameSink(Sink);
    FGuiSequence := 0;
  end;
  if (Serial<>FGuiSerial) and ValidFrame(Frame) then
  begin
    if Base<>FGuiSequence then
    begin
      Areas := nil;
      Base := 0;
    end;
    Result := DeliverFrame(Sink,Frame,Base,Areas);
    if Result<>lsOk then
    begin
      ClearFrameSink(Sink);
      FGuiSequence := 0;
      EnterCriticalSection(FLock);
      try FConfirmed := 0;
      finally LeaveCriticalSection(FLock); end;
      Exit;
    end;
    FGuiSequence := Frame.Info.Sequence;
  end;
  if ((CursorSerial<>FGuiCursor) or (Generation<>FGuiGeneration)) and
    Supports(Sink,ILdCursorSink,CursorSink) then CursorSink.ConsumeCursor(Cursor);
  FGuiSerial := Serial;
  FGuiCursor := CursorSerial;
  FGuiGeneration := Generation;
  EnterCriticalSection(FLock);
  try
    Stale := FGeneration<>Generation;
    if not Stale then FConfirmed := FGuiSequence;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Stale then
  begin
    // Revocation raced with a renderer call. The GUI thread clears its
    // own surface immediately; no stale sequence can be confirmed.
    ClearFrameSink(Sink);
    FGuiSequence := 0;
    Exit(lsAgain);
  end;
  Result := lsOk;
end;

procedure ClearFrameSink(const Sink: ILdFrameSink);
var
  C: ILdFrameClearSink;
begin
  if (Sink <> nil) and Supports(Sink, ILdFrameClearSink, C) then
    try
      C.ClearFrame;
    except
    end;
end;

function DeliverFrame(const Sink: ILdFrameSink; const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;
var
  UpdateSink: ILdFrameUpdateSink;
begin
  if (Sink = nil) or not ValidFrame(Frame) then
    Exit(lsInvalid);
  if Supports(Sink, ILdFrameUpdateSink, UpdateSink) then
    Result := UpdateSink.ConsumeUpdate(Frame, BaseSequence, Areas)
  else
    Result := Sink.Consume(Frame);
end;

end.
