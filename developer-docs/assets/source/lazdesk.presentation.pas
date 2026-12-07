unit lazdesk.presentation;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.pipeline,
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

  /// Counters for submitted, presented, coalesced and fully refreshed frames.
  TLdPresentationStats = record
    Submitted, Presented, Coalesced, FullRefreshes: QWord;
  end;

  /// One pending snapshot plus one cursor. Owner-thread only; no network,
  // widgetset or codec dependency. Submit acknowledges ownership transfer,
  // not successful painting. Drain is called at the consumer's cadence.
  TLdPresentationQueue = class
  private
    fSink: ILdFrameSink;
    fCursorSink: ILdCursorSink;
    fFrame: TLdFrame;
    fBase, fPresented: QWord;
    fAreas: TLdRects;
    fCursor: TLdCursor;
    fCursorPending: Boolean;
    fStats: TLdPresentationStats;
  public
    /// Initialize a presentation queue targeting the supplied frame sink.
    constructor Create(const Sink: ILdFrameSink);
    /// Queue a frame for presentation, coalescing any obsolete pending update.
    function Submit(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    /// Queue cursor state for presentation independently of frame pixels.
    function SubmitCursor(const Cursor: TLdCursor): TLdStatus;
    /// Present queued updates on the renderer's owner thread.
    function Drain: TLdStatus;
    /// Discard pending frame/cursor data and invalidate the remembered presentation sequence.
    procedure Reset;
    /// Return the sequence of the last successfully presented frame.
    property PresentedSequence: QWord read fPresented;
    /// Return presentation counters and timing information.
    property Stats: TLdPresentationStats read fStats;
  end;

/// Clear a sink if it implements the optional frame-clear interface.
procedure ClearFrameSink(const Sink: ILdFrameSink);

/// Use the update-aware sink when available, otherwise deliver the complete frame.
function DeliverFrame(const Sink: ILdFrameSink; const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;

implementation

uses
  SysUtils;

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

constructor TLdPresentationQueue.Create(const Sink: ILdFrameSink);
begin
  inherited Create;
  if Sink = nil then
    raise ELazDesk.Create('Missing presentation sink');
  fSink := Sink;
  Supports(Sink, ILdCursorSink, fCursorSink);
end;

procedure TLdPresentationQueue.Reset;
begin
  fFrame := Default(TLdFrame);
  fAreas := nil;
  fCursor := Default(TLdCursor);
  fCursorPending := False;
  fBase := 0;
  fPresented := 0;
end;

function TLdPresentationQueue.Submit(const Frame: TLdFrame; BaseSequence: QWord;
  const Areas: TLdRects): TLdStatus;
var
  I, N: Integer;
  Pending, CanDelta: Boolean;
begin
  if not ValidFrame(Frame) or (Frame.Info.Sequence = 0) or
     (Frame.Info.Sequence <= fPresented) or
     (Length(Areas) > LDMaxPatches) then
    Exit(lsInvalid);
  if BaseSequence <> 0 then
  begin
    if (BaseSequence >= Frame.Info.Sequence) or (Length(Areas) = 0) then
      Exit(lsInvalid);
    for I := 0 to High(Areas) do
      if not ValidRect(Areas[I], Frame.Info.Width, Frame.Info.Height) then
        Exit(lsInvalid);
  end;
  Pending := ValidFrame(fFrame);
  if Pending and (Frame.Info.Sequence <= fFrame.Info.Sequence) then
    Exit(lsInvalid);
  CanDelta := (BaseSequence <> 0) and (fPresented <> 0);
  if Pending then
  begin
    Inc(fStats.Coalesced);
    CanDelta := CanDelta and (fBase <> 0) and
      (BaseSequence = fFrame.Info.Sequence) and
      (Frame.Info.Width = fFrame.Info.Width) and
      (Frame.Info.Height = fFrame.Info.Height) and
      (Frame.Info.Format = fFrame.Info.Format) and
      (Length(fAreas) + Length(Areas) <= LDMaxPatches);
  end
  else
  begin
    CanDelta := CanDelta and (BaseSequence = fPresented);
    fBase := BaseSequence;
  end;
  if CanDelta then
  begin
    N := Length(fAreas);
    SetLength(fAreas, N + Length(Areas));
    for I := 0 to High(Areas) do
      fAreas[N + I] := Areas[I];
  end
  else
  begin
    fBase := 0;
    fAreas := nil;
  end;
  fFrame := Frame;
  Inc(fStats.Submitted);
  Result := lsOk;
end;

function TLdPresentationQueue.SubmitCursor(const Cursor: TLdCursor): TLdStatus;
begin
  if not ValidCursor(Cursor) then
    Exit(lsInvalid);
  fCursor := Cursor;
  fCursorPending := fCursorSink <> nil;
  Result := lsOk;
end;

function TLdPresentationQueue.Drain: TLdStatus;
begin
  Result := lsAgain;
  if ValidFrame(fFrame) then
  begin
    Result := DeliverFrame(fSink, fFrame, fBase, fAreas);
    if Result <> lsOk then
    begin
      // A sink could have partially updated its bitmap. Retry from a full
      // snapshot, never from an uncertain renderer base.
      fBase := 0;
      fAreas := nil;
      Exit;
    end;
    Inc(fStats.Presented);
    if fBase = 0 then
      Inc(fStats.FullRefreshes);
    fPresented := fFrame.Info.Sequence;
    fFrame := Default(TLdFrame);
    fAreas := nil;
    fBase := 0;
  end;
  if fCursorPending and (fPresented <> 0) then
  begin
    Result := fCursorSink.ConsumeCursor(fCursor);
    if Result = lsOk then
      fCursorPending := False;
  end;
end;

end.
