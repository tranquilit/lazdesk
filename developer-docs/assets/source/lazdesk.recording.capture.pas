unit lazdesk.recording.capture;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.codec,
  lazdesk.processing,
  lazdesk.recording;

type
  /// Owner-thread adapter from a capture to LDREC. No native input monitoring,
  // network or LCL dependency. Caller owns the capture and finalizes the writer.
  // Stop using this instance after a terminal error (including a write error).
  TLdCaptureRecorder = class
  private
    fCapture: ILdCapture;
    fGuard: ILdDesktopGuard;
    fRevision: ILdDesktopRevision;
    fLayoutProvider: ILdCaptureLayout;
    fCursorProvider: ILdCursorProvider;
    fEncoder: ILdEncoder;
    fWriter: ILdSessionRecordingWriter;
    fDetector: ILdDamageDetector;
    fPrevious: TLdFrame;
    fCursor: TLdCursor;
    fLayoutData, fCursorData: RawByteString;
    fLastRevision, fEpoch, fLastFull: QWord;
    fCaptured, fVideoUpdates, fBlocks: QWord;
    fAllowUnverified: Boolean;
    function AccessAllowed: Boolean;
    function Revision: QWord;
    function Write(const Event: TLdRecordEvent): TLdStatus;
  public
    /// Bind an authorized capture, encoder and recording writer for owner-thread acquisition.
    constructor Create(const Source: ILdCapture; const Encoder: ILdEncoder;
      const Writer: ILdSessionRecordingWriter; const CursorProvider: ILdCursorProvider;
      Differential, AllowUnverified: Boolean);
    /// lsOk = acquired frame (possibly no changed pixels). lsAgain = no frame.
    function CaptureFrame(out Frame: TLdFrame): TLdStatus;
    /// lsOk = a changed cursor snapshot was written. lsAgain = no update.
    function SampleCursor: TLdStatus;
    /// Append a marker to the capture recording.
    function AddMarker(const Value: RawByteString): TLdStatus;
    /// Return the latest sampled cursor state.
    property Cursor: TLdCursor read fCursor;
    /// Number of frames acquired by the capture recorder.
    property Captured: QWord read fCaptured;
    /// Number of video updates written by the capture recorder.
    property VideoUpdates: QWord read fVideoUpdates;
    /// Number of recording blocks produced by the capture recorder.
    property Blocks: QWord read fBlocks;
  end;

implementation

uses
  SysUtils,
  lazdesk.delta,
  lazdesk.serialization;

constructor TLdCaptureRecorder.Create(const Source: ILdCapture; const Encoder: ILdEncoder;
  const Writer: ILdSessionRecordingWriter; const CursorProvider: ILdCursorProvider;
  Differential, AllowUnverified: Boolean);
begin
  inherited Create;
  if (Source = nil) or (Encoder = nil) or (Writer = nil) then
    raise ELazDesk.Create('Missing recording capture, encoder or writer');
  fCapture := Source;
  fEncoder := Encoder;
  fWriter := Writer;
  fCursorProvider := CursorProvider;
  fAllowUnverified := AllowUnverified;
  Supports(fCapture, ILdDesktopGuard, fGuard);
  Supports(fCapture, ILdDesktopRevision, fRevision);
  Supports(fCapture, ILdCaptureLayout, fLayoutProvider);
  if Differential then
    fDetector := CreateDamageDetector(128);
end;

function TLdCaptureRecorder.AccessAllowed: Boolean;
begin
  Result := DesktopAccessAllowed(fGuard, fAllowUnverified);
end;

function TLdCaptureRecorder.Revision: QWord;
begin
  if fRevision = nil then
    Result := 0
  else
    Result := fRevision.Revision;
end;

function TLdCaptureRecorder.Write(const Event: TLdRecordEvent): TLdStatus;
begin
  Result := fWriter.WriteEvent(Event);
  if Result = lsOk then
    Inc(fBlocks);
end;

function TLdCaptureRecorder.CaptureFrame(out Frame: TLdFrame): TLdStatus;
var
  Work: TLdFrame;
  Layout: TLdDisplayLayout;
  LayoutData: RawByteString;
  CurrentRevision, Stamp: QWord;
  Changed, Full, HaveVideo: Boolean;
  Video, Metadata: TLdRecordEvent;
begin
  Frame := Default(TLdFrame);
  if not AccessAllowed then
    Exit(lsDenied);
  Result := fCapture.Next(Work);
  if Result <> lsOk then
    Exit;
  if not AccessAllowed then
    Exit(lsDenied);
  if not ValidFrame(Work) or (Work.Info.Sequence = 0) then
    Exit(lsInvalid);
  CurrentRevision := Revision;
  Result := lsUnsupported;
  if fLayoutProvider <> nil then
    Result := fLayoutProvider.DescribeLayout(Work.Info, Layout);
  if Result = lsUnsupported then
    Layout := SurfaceLayout(Work.Info.Width, Work.Info.Height)
  else if Result <> lsOk then
    Exit;
  if (Layout.Width <> Work.Info.Width) or (Layout.Height <> Work.Info.Height) then
    Exit(lsInvalid);
  LayoutData := PackDisplayLayout(Layout);
  if LayoutData = '' then
    Exit(lsInvalid);
  Stamp := fWriter.ElapsedMs;
  Changed := not ValidFrame(fPrevious) or (LayoutData <> fLayoutData) or
    (CurrentRevision <> fLastRevision) or
    (Work.Info.Format <> fPrevious.Info.Format) or
    (Work.Info.Stride <> fPrevious.Info.Stride);
  Full := Changed or (fDetector = nil) or (Stamp - fLastFull >= 2000);
  HaveVideo := True;
  Video := Default(TLdRecordEvent);
  if not Full then
  begin
    Video.Kind := rkDelta;
    Result := EncodeDelta(Work, fPrevious, fDetector, fEncoder,
      LDMaxPayload - 8, Video.Delta);
    case Result of
      lsOk: ;
      lsAgain: HaveVideo := False;
      lsFull, lsInvalid: Full := True;
    else
      Exit;
    end;
  end;
  if Full then
  begin
    Video.Kind := rkFrame;
    Result := fEncoder.Encode(Work, Video.Encoded);
    if Result <> lsOk then
      Exit;
    HaveVideo := True;
  end;
  // The encode may take time. Do not publish pixels or geometry if access
  // was revoked or the source changed while preparing the update.
  if not AccessAllowed then
    Exit(lsDenied);
  if Revision <> CurrentRevision then
    Exit(lsAgain);
  // All blocks in this transaction share the acquisition timestamp. No other
  // call may write to the writer while CaptureFrame is in progress.
  if Changed then
  begin
    Inc(fEpoch);
    Metadata := Default(TLdRecordEvent);
    Metadata.Kind := rkEpoch;
    Metadata.TimeMs := Stamp;
    Metadata.Epoch := fEpoch;
    Result := Write(Metadata);
    if Result <> lsOk then
      Exit;
    Metadata.Kind := rkLayout;
    Metadata.Layout := Layout;
    Result := Write(Metadata);
    if Result <> lsOk then
      Exit;
    fLayoutData := LayoutData;
    fLastRevision := CurrentRevision;
    fCursorData := '';
    fCursor := Default(TLdCursor);
  end;
  if HaveVideo then
  begin
    Video.TimeMs := Stamp;
    Result := Write(Video);
    if Result <> lsOk then
      Exit;
    // Compare against the last actually written reference, not a skipped frame.
    fPrevious := Work;
    if Full then
      fLastFull := Stamp;
    Inc(fVideoUpdates);
  end;
  Frame := Work;
  Inc(fCaptured);
  Result := lsOk;
end;

function TLdCaptureRecorder.SampleCursor: TLdStatus;
var
  Snapshot: TLdCursor;
  Data: RawByteString;
  Event: TLdRecordEvent;
begin
  if not AccessAllowed then
    Exit(lsDenied);
  if not ValidFrame(fPrevious) or (Revision <> fLastRevision) then
    Exit(lsAgain);
  Snapshot := Default(TLdCursor);
  if (fCursorProvider = nil) or (capCursorEmbedded in fCapture.Capabilities) then
    Result := lsUnsupported
  else
    Result := fCursorProvider.ReadCursor(Snapshot);
  if Result = lsUnsupported then
  begin
    // No separate native cursor: clear an earlier overlay, if any, but do
    // not fabricate positions/shapes or a track of empty cursor events.
    if (fCursorData = '') or not fCursor.Visible then
      Exit(lsAgain);
    Snapshot := Default(TLdCursor);
  end
  else if Result <> lsOk then
    Exit;
  if not AccessAllowed then
    Exit(lsDenied);
  if Revision <> fLastRevision then
    Exit(lsAgain);
  Data := PackCursor(Snapshot);
  if Data = '' then
    Exit(lsInvalid);
  if Data = fCursorData then
    Exit(lsAgain);
  Event := Default(TLdRecordEvent);
  Event.Kind := rkCursor;
  Event.TimeMs := fWriter.ElapsedMs;
  Event.Cursor := Snapshot;
  Result := Write(Event);
  if Result = lsOk then
  begin
    fCursor := Snapshot;
    fCursorData := Data;
  end;
end;

function TLdCaptureRecorder.AddMarker(const Value: RawByteString): TLdStatus;
var
  Event: TLdRecordEvent;
begin
  if not AccessAllowed then
    Exit(lsDenied);
  if (Value = '') or (Length(Value) > 4096) then
    Exit(lsInvalid);
  Event := Default(TLdRecordEvent);
  Event.Kind := rkMarker;
  Event.TimeMs := fWriter.ElapsedMs;
  Event.Marker := Value;
  Result := Write(Event);
end;

end.
