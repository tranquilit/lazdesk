/// Example-local adapters: one acquisition owner, independent preview/share.
unit server_gui_support;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core, lazdesk.capture, lazdesk.desktop, lazdesk.pipeline,
  lazdesk.cursor, lazdesk.input, lazdesk.recording.session;

type
  // The form calls BeginCapture / Pipeline.Step; the server only calls Next.
  // All operations are on the same owner thread. Never publish an old frame
  // after a revision change, guard failure or acquisition timeout.
  TGuiCaptureFeed = class(TInterfacedObject, ILdFrameSink, ILdCapture,
    ILdCaptureLayout)
  private
    fSource: ILdCapture;
    fGuard: ILdDesktopGuard;
    fRevision: ILdDesktopRevision;
    fProvider: ILdCaptureLayout;
    fAllowUnverified, fClosed: Boolean;
    fFrame: TLdFrame;
    fLayout: TLdDisplayLayout;
    fEpoch, fCaptureEpoch, fStoredAt, fReadSequence: QWord;
    function CurrentRevision: QWord;
    procedure Invalidate;
  public
    constructor Create(const Source: ILdCapture; AllowUnverified: Boolean);
    function Check: TLdStatus;
    function BeginCapture: TLdStatus;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function Snapshot(out Frame: TLdFrame; out Layout: TLdDisplayLayout;
      out Epoch: QWord): TLdStatus;
    procedure ResetReader;
    function Next(out Frame: TLdFrame): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

  // The local capture owns the recording's video and cursor clock. A server
  // observer contributes ONLY remote input/receipts/notices, not its own video
  // sequence. Scope server-local peer IDs to each new share (LDREC002 markers).
  TGuiInputRecorder = class(TInterfacedObject, ILdSessionRecorder)
  private
    fRecorder: ILdSessionRecorder;
    fPeerBase: QWord;
    function ScopedPeer(Peer: QWord): QWord;
  public
    constructor Create(const Recorder: ILdSessionRecorder; ShareNumber: Cardinal);
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    procedure Cursor(const Value: TLdCursor);
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    procedure Notice(Peer: QWord; const Value: RawByteString);
    function LastStatus: TLdStatus;
    function Finish: TLdStatus;
  end;

implementation

uses
  SysUtils;

const
  MaxSnapshotAgeMs = 1000;

constructor TGuiCaptureFeed.Create(const Source: ILdCapture; AllowUnverified: Boolean);
begin
  inherited Create;
  if Source = nil then
    raise ELazDesk.Create('Missing capture source');
  fSource := Source;
  fAllowUnverified := AllowUnverified;
  Supports(Source, ILdDesktopGuard, fGuard);
  Supports(Source, ILdDesktopRevision, fRevision);
  Supports(Source, ILdCaptureLayout, fProvider);
end;

function TGuiCaptureFeed.CurrentRevision: QWord;
begin
  Result := 0;
  if fRevision <> nil then
    Result := fRevision.Revision;
end;

procedure TGuiCaptureFeed.Invalidate;
begin
  fFrame := Default(TLdFrame);
  fLayout := Default(TLdDisplayLayout);
  fStoredAt := 0;
end;

function TGuiCaptureFeed.Check: TLdStatus;
begin
  if fClosed then
    Exit(lsClosed);
  if not DesktopAccessAllowed(fGuard, fAllowUnverified) then
  begin
    Invalidate;
    Exit(lsDenied);
  end;
  if ValidFrame(fFrame) and ((fEpoch <> CurrentRevision) or
     (GetTickCount64 - fStoredAt >= MaxSnapshotAgeMs)) then
    Invalidate;
  Result := lsOk;
end;

function TGuiCaptureFeed.BeginCapture: TLdStatus;
begin
  Result := Check;
  if Result = lsOk then
    fCaptureEpoch := CurrentRevision;
end;

function TGuiCaptureFeed.Consume(const Frame: TLdFrame): TLdStatus;
var
  Layout: TLdDisplayLayout;
  S: TLdStatus;
begin
  Result := Check;
  if Result <> lsOk then Exit;
  if fCaptureEpoch <> CurrentRevision then Exit(lsAgain);
  if not ValidFrame(Frame) or (Frame.Info.Sequence = 0) then
  begin
    Invalidate;
    Exit(lsInvalid);
  end;
  Layout := SurfaceLayout(Frame.Info.Width, Frame.Info.Height);
  if fProvider <> nil then
  begin
    S := fProvider.DescribeLayout(Frame.Info, Layout);
    if S = lsUnsupported then
      Layout := SurfaceLayout(Frame.Info.Width, Frame.Info.Height)
    else if S <> lsOk then
    begin
      Invalidate;
      Exit(S);
    end;
  end;
  if not ValidDisplayLayout(Layout) or (Layout.Width <> Frame.Info.Width) or
    (Layout.Height <> Frame.Info.Height) then
  begin
    Invalidate;
    Exit(lsInvalid);
  end;
  Result := Check;
  if Result <> lsOk then Exit;
  if fCaptureEpoch <> CurrentRevision then Exit(lsAgain);
  fFrame := Frame;
  fLayout := Layout;
  fEpoch := fCaptureEpoch;
  fStoredAt := GetTickCount64;
end;

function TGuiCaptureFeed.Snapshot(out Frame: TLdFrame; out Layout: TLdDisplayLayout;
  out Epoch: QWord): TLdStatus;
begin
  Frame := Default(TLdFrame);
  Layout := Default(TLdDisplayLayout);
  Epoch := 0;
  Result := Check;
  if Result <> lsOk then Exit;
  if not ValidFrame(fFrame) then Exit(lsAgain);
  Frame := fFrame;
  Layout := fLayout;
  Epoch := fEpoch;
end;

procedure TGuiCaptureFeed.ResetReader;
begin
  fReadSequence := 0;
end;

function TGuiCaptureFeed.Next(out Frame: TLdFrame): TLdStatus;
var
  Layout: TLdDisplayLayout;
  Epoch: QWord;
begin
  Result := Snapshot(Frame, Layout, Epoch);
  if Result <> lsOk then Exit;
  if fReadSequence = Frame.Info.Sequence then
  begin
    Frame := Default(TLdFrame);
    Exit(lsAgain);
  end;
  fReadSequence := Frame.Info.Sequence;
end;

function TGuiCaptureFeed.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := Default(TLdDisplayLayout);
  Result := Check;
  if Result <> lsOk then Exit;
  if not ValidFrame(fFrame) or (fReadSequence <> Info.Sequence) or
    (fFrame.Info.Sequence <> Info.Sequence) or (fFrame.Info.Width <> Info.Width) or
    (fFrame.Info.Height <> Info.Height) or (fFrame.Info.Format <> Info.Format) or
    (fFrame.Info.Stride <> Info.Stride) then Exit(lsAgain);
  Layout := fLayout;
end;

function TGuiCaptureFeed.Backend: string;
begin
  Result := fSource.Backend;
end;

function TGuiCaptureFeed.Capabilities: TLdCapabilities;
begin
  if fClosed then Result := [] else Result := fSource.Capabilities;
end;

procedure TGuiCaptureFeed.Close;
begin
  fClosed := True;
  Invalidate;
  // The form, not the server's view of this feed, owns the native source.
end;

constructor TGuiInputRecorder.Create(const Recorder: ILdSessionRecorder;
  ShareNumber: Cardinal);
begin
  inherited Create;
  if (Recorder = nil) or (ShareNumber = 0) then
    raise ELazDesk.Create('Invalid input recorder scope');
  fRecorder := Recorder;
  fPeerBase := QWord(ShareNumber) shl 32;
end;

function TGuiInputRecorder.ScopedPeer(Peer: QWord): QWord;
begin
  if Peer > High(Cardinal) then
    raise ELazDesk.Create('Peer ID outside example scope');
  Result := fPeerBase or Peer;
end;

procedure TGuiInputRecorder.Frame(const Value: TLdFrame;
  const Layout: TLdDisplayLayout; Epoch: QWord);
begin
  // Intentionally ignored: only the acquisition pipeline supplies video.
end;

procedure TGuiInputRecorder.Cursor(const Value: TLdCursor);
begin
  // Intentionally ignored: only the acquisition timer samples the cursor.
end;

procedure TGuiInputRecorder.Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
begin
  fRecorder.Input(ScopedPeer(Peer), Value, Status);
end;

procedure TGuiInputRecorder.Receipt(Peer: QWord; const Value: TLdTextReceipt);
begin
  fRecorder.Receipt(ScopedPeer(Peer), Value);
end;

procedure TGuiInputRecorder.Notice(Peer: QWord; const Value: RawByteString);
begin
  fRecorder.Notice(ScopedPeer(Peer), Value);
end;

function TGuiInputRecorder.LastStatus: TLdStatus;
begin
  Result := fRecorder.LastStatus;
end;

function TGuiInputRecorder.Finish: TLdStatus;
begin
  // Only the form may drain/finalize the common recorder.
  Result := lsUnsupported;
end;

end.
