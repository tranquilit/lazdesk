/// Example-local recording observer; capture sharing is in lazdesk.capture.feed.
unit server_gui_support;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.pipeline,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.recording.session;

type
  /// The local capture owns the recording's video and cursor clock. A server
  // observer contributes ONLY remote input/receipts/notices, not its own video
  // sequence. Scope server-local peer IDs to each new share (LDREC002 markers).
  TGuiInputRecorder = class(TInterfacedObject, ILdSessionRecorder)
  private
    fRecorder: ILdSessionRecorder;
    fPeerBase: QWord;
    function ScopedPeer(Peer: QWord): QWord;
  public
    /// Associate the recorder with a share number used to scope its peer identifiers.
    constructor Create(const Recorder: ILdSessionRecorder; ShareNumber: Cardinal);
    /// Ignore server video: the independent capture recorder owns the recording's video clock.
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    /// Ignore server cursor updates: the local capture branch records cursor state.
    procedure Cursor(const Value: TLdCursor);
    /// Forward an input event with its scoped peer identifier.
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    /// Forward the text receipt with its scoped peer identifier.
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    /// Forward the notice with its scoped peer identifier.
    procedure Notice(Peer: QWord; const Value: RawByteString);
    /// Return the underlying recorder's latest status.
    function LastStatus: TLdStatus;
    /// Return the observer's completion status without finalizing the independent recorder.
    function Finish: TLdStatus;
  end;

implementation

uses
  SysUtils;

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
