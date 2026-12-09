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

end.
