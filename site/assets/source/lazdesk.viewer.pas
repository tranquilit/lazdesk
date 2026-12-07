unit lazdesk.viewer;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.transport,
  lazdesk.session.types,
  lazdesk.session.client,
  lazdesk.settings,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.recording.session,
  lazdesk.security,
  lazdesk.clipboard,
  lazdesk.clipboard.sync,
  lazdesk.presentation;

type
  /// Owner-thread facade, reusable across connections. The renderer is borrowed
  // through an interface and must outlive the viewer. No network/LCL dependency.
  TLdViewer = class
  private
    FOptions: TLdViewerOptions;
    FSink: ILdFrameSink;
    FConnection: ILdConnection;
    FClient: TLdRemoteClient;
    FNextPresent: QWord;
    FError: TLdErrorInfo;
    FAttempt: ILdConnectionAttempt;
    FToken: RawByteString;
    FRecorder: ILdSessionRecorder;
    FClipboardSync: TLdClipboardSync;
    FRecordingStatus: TLdStatus;
    FBorrowedRecorder, FManualClipboardUsed: Boolean;
    procedure ReportError(Component: TLdComponentKind; Status: TLdStatus;
      const Message: string; Recoverable: Boolean);
    function PollConnection: TLdStatus;
  public
    /// Initialize a reusable owner-thread viewer with a sink and validated options.
    constructor Create(const Sink: ILdFrameSink; const Options: TLdViewerOptions);
    /// Disconnect and finalize managed recording before releasing viewer resources.
    destructor Destroy; override;
    /// Attach an established connection and begin application token authentication.
    procedure Connect(const Connection: ILdConnection; const Token: RawByteString);
    /// A nonblocking owner-thread rendezvous (the opener may use its own worker).
    // Step/Poll returns lsAgain until admission; Disconnect cancels the attempt.
    function BeginConnect(const Attempt: ILdConnectionAttempt; const Token: RawByteString): TLdStatus;
    /// Cancel a pending connection or close the session and finalize managed recording.
    procedure Disconnect;
    /// Report whether the viewer is disconnected, connecting, authenticating or connected.
    function ConnectionState: TLdViewerState;
    /// Progress connection establishment, network reception, decode and optional clipboard
    // synchronization.
    function Poll: TLdStatus;
    /// Deliver any pending presentation update on the renderer's owner thread.
    function Present: TLdStatus;
    /// Advance Poll and the configured presentation cadence.
    function Step: TLdStatus;
    /// Submit an input event subject to the current session's control and freshness checks.
    function SendInput(const E: TLdInputEvent): TLdStatus;
    /// Request or release remote input control.
    function RequestControl(Enable: Boolean): TLdStatus;
    /// Request a remote clipboard read when the manual clipboard API is available.
    function RequestClipboardRead: TLdStatus;
    /// Request replacement of remote clipboard text when the manual clipboard API is available.
    function RequestClipboardWrite(const Text: RawByteString): TLdStatus;
    /// Send a keyboard text request for the active session.
    function SendText(const Text: RawByteString): TLdStatus;
    /// Retrieve a pending text-injection receipt, if available.
    function TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
    /// Request an atomic sequence of virtual key transitions.
    function SendShortcut(const Keys: array of Word): TLdStatus;
    /// Retrieve a pending shortcut receipt, if available.
    function TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
    /// Return the latest remote cursor information if available.
    function CursorSnapshot(out Cursor: TLdCursor): Boolean;
    /// Return the current remote layout if available.
    function DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
    /// Report whether the remote desktop is paused or unavailable.
    function DesktopPaused: Boolean;
    /// Return the current remote desktop epoch marker.
    function DesktopEpoch: QWord;
    /// Return the permissions granted by the remote server.
    function Permissions: TLdPermissions;
    /// Report whether remote input control is enabled.
    function ControlEnabled: Boolean;
    /// Report whether a control change request remains pending.
    function ControlPending: Boolean;
    /// Return current session counters and timing information.
    function Stats: TLdClientStats;
    /// Return the presentation queue counters, when deferred presentation is configured.
    function PresentationStats: TLdPresentationStats;
    /// Return the underlying session authentication/connection state.
    function State: TLdSessionState;
    /// Retrieve the pending manual clipboard response if available.
    function ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
    /// Request release/reset of held remote input state.
    procedure ResetInput;
    /// Borrowed observer compatibility API; caller finalizes after detaching.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    /// Managed recording is finalized by StopRecording or Disconnect.
    procedure StartRecording(const Recorder: ILdSessionRecorder);
    /// Create and attach a managed file recorder for received video and selected events.
    procedure StartRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      const Protector: ILdProtector = nil; const FileContext: RawByteString = '';
      const Budget: ILdQueueBudget = nil);
    /// Detach and finalize the managed viewer recorder.
    function StopRecording: TLdStatus;
    /// Report whether a managed recorder is attached to the viewer.
    function Recording: Boolean;
    /// Return the latest managed viewer recording status.
    function RecordingStatus: TLdStatus;
    /// Enable after connection admission, before any manual clipboard API.
    // Poll drives the sync; manual requests are rejected until disconnect.
    procedure EnableClipboardSync(const Local: ILdClipboard; Directions: TLdClipboardDirections;
      IntervalMs: Cardinal = 500);
    /// Report whether automatic clipboard synchronization is attached.
    function ClipboardSyncEnabled: Boolean;
    /// Return clipboard synchronization statistics.
    function ClipboardSyncStats: TLdClipboardSyncStats;
    /// Borrowed low-level client session; may be nil during connection establishment.
    property Session: TLdRemoteClient read FClient;  // borrowed, advanced usage
    /// Most recently reported structured viewer error.
    property LastError: TLdErrorInfo read FError;
  end;

implementation

uses
  lazdesk.protocol;

constructor TLdViewer.Create(const Sink: ILdFrameSink; const Options: TLdViewerOptions);
begin
  inherited Create;
  if Sink = nil then
    raise ELazDesk.Create('Missing viewer sink');
  Require(ValidateViewerOptions(Options), 'Viewer options');
  FSink := Sink;
  FOptions := Options;
end;

destructor TLdViewer.Destroy;
begin
  try
    Disconnect;
  finally
    inherited Destroy;
  end;
end;

procedure TLdViewer.ReportError(Component: TLdComponentKind; Status: TLdStatus;
  const Message: string; Recoverable: Boolean);
begin
  FError := Default(TLdErrorInfo);
  FError.Component := Component;
  FError.Status := Status;
  FError.Message := Message;
  FError.Recoverable := Recoverable;
end;

procedure TLdViewer.Connect(const Connection: ILdConnection; const Token: RawByteString);
begin
  if (Connection = nil) or not Connection.Connected or (Connection = FConnection) then
    raise ELazDesk.Create('Missing live or duplicate connection');
  if (Length(Token) < 32) or (Length(Token) > 256) then
    raise ELazDesk.Create('Invalid application token');
  Disconnect;
  FError := Default(TLdErrorInfo);
  FConnection := Connection;
  try
    FClient := TLdRemoteClient.Create(Connection.Transport, CreateProtocol, FSink, Token,
      FOptions.Codec, FOptions.Requested, FOptions.AllowUnprotected, FOptions.StartControl);
    if FOptions.AsyncDecoding then
      FClient.EnableAsyncDecoding;
    if FOptions.PresentMaxFPS > 0 then
      FClient.EnableDeferredPresentation;
  except
    try
      Disconnect;
    except
    end;
    ReportError(ckSession, lsFailed, 'Unable to initialize client session', False);
    raise;
  end;
end;

function TLdViewer.BeginConnect(const Attempt: ILdConnectionAttempt; const Token: RawByteString): TLdStatus;
begin
  if (Attempt = nil) or (Length(Token) < 32) or (Length(Token) > 256) or
    (Attempt = FAttempt) then
      Exit(lsInvalid);
  Disconnect;
  FError := Default(TLdErrorInfo);
  FAttempt := Attempt;
  FToken := Token;
  Result := lsOk;
end;

function TLdViewer.PollConnection: TLdStatus;
var
  A: ILdConnectionAttempt;
  C: ILdConnection;
  Token: RawByteString;
  Msg: string;
begin
  A := FAttempt;
  try
    Result := A.TakeConnection(C);
    if Result = lsAgain then
      Exit;
    if Result = lsOk then
    begin
      FAttempt := nil;
      Token := FToken;
      FToken := '';
      Connect(C, Token);
      Exit;
    end;
    Msg := A.LastError;
    if Msg = '' then
      Msg := StatusText(Result);
  except
    on E: Exception do
    begin
      Result := lsFailed;
      Msg := 'Connection initialization failed: ' + E.ClassName;
    end;
  end;
  try
    A.Cancel;
  except
  end;
  try
    if C <> nil then
      C.Close;
  except
  end;
  FAttempt := nil;
  FToken := '';
  ReportError(ckTransport, Result, Msg, False);
end;

procedure TLdViewer.Disconnect;
var
  A: ILdConnectionAttempt;
  R: ILdSessionRecorder;
begin
  FreeAndNil(FClipboardSync);
  FBorrowedRecorder := False;
  FManualClipboardUsed := False;
  A := FAttempt;
  FAttempt := nil;
  FToken := '';
  R := FRecorder;
  FRecorder := nil;
  try
    FreeAndNil(FClient);
  except
    if FError.Status = lsOk then
      ReportError(ckSession, lsFailed, 'Client teardown failed', False);
  end;
  try
    if FConnection <> nil then
      FConnection.Close;
  except
    if FError.Status = lsOk then
      ReportError(ckTransport, lsFailed, 'Connection close failed', False);
  end;
  FConnection := nil;
  FNextPresent := 0;
  try
    if A <> nil then
      A.Cancel;
  except
    if FError.Status = lsOk then
      ReportError(ckTransport, lsFailed, 'Invitation cancellation failed', False);
  end;
  if R <> nil then
    try
      FRecordingStatus := R.Finish;
      if (FRecordingStatus <> lsOk) and (FError.Status = lsOk) then
        ReportError(ckRecording, FRecordingStatus, 'Recording incomplete', True);
    except
      FRecordingStatus := lsFailed;
      if FError.Status = lsOk then
        ReportError(ckRecording, lsFailed, 'Recording finalization failed', True);
    end;
end;

function TLdViewer.ConnectionState: TLdViewerState;
begin
  if FAttempt <> nil then
    Exit(vsConnecting);
  if FClient = nil then
    Exit(vsDisconnected);
  case FClient.State of
    ssWaiting: Result := vsAuthenticating;
    ssActive: Result := vsConnected;
  else
    Result := vsDisconnected;
  end;
end;

function TLdViewer.Poll: TLdStatus;
var
  S: TLdStatus;
begin
  if FAttempt <> nil then
  begin
    Result := PollConnection;
    if Result <> lsOk then
      Exit;
  end;
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.Poll;
  if Result <> lsOk then
  begin
    ReportError(ckSession, Result, FClient.LastError, False);
    if FError.Message = '' then
      FError.Message := StatusText(Result);
    Disconnect;
    Exit;
  end;
  if FClipboardSync <> nil then
  begin
    try
      S := FClipboardSync.Step;
    except
      S := lsFailed;
    end;
    if not (S in [lsOk, lsAgain]) then
      ReportError(ckClipboard, S, 'Clipboard synchronization: ' + StatusText(S), True);
  end;
  if FRecorder <> nil then
  begin
    S := FRecorder.LastStatus;
    if S <> lsOk then
    begin
      ReportError(ckRecording, S, 'Recording stopped: ' + StatusText(S), True);
      try
        StopRecording;
      except
      end;
    end;
  end;
end;

function TLdViewer.Present: TLdStatus;
begin
  if FAttempt <> nil then
    Exit(lsAgain);
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.PresentPending;
  if not (Result in [lsOk, lsAgain, lsFull]) then
  begin
    ReportError(ckPreview, Result, FClient.LastError, False);
    if FError.Message = '' then
      FError.Message := StatusText(Result);
    Disconnect;
  end;
end;

function TLdViewer.Step: TLdStatus;
var
  S: TLdStatus;
  NowMs: QWord;
begin
  Result := Poll;
  if (Result <> lsOk) or (FOptions.PresentMaxFPS = 0) then
    Exit;
  NowMs := GetTickCount64;
  if NowMs < FNextPresent then
    Exit;
  FNextPresent := NowMs + QWord((1000 + FOptions.PresentMaxFPS - 1) div FOptions.PresentMaxFPS);
  S := Present;
  if not (S in [lsOk, lsAgain, lsFull]) then
    Result := S;
end;

function TLdViewer.SendInput(const E: TLdInputEvent): TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.SendInput(E);
end;

function TLdViewer.RequestControl(Enable: Boolean): TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.RequestControl(Enable);
end;

function TLdViewer.RequestClipboardRead: TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  if FClipboardSync <> nil then
    Exit(lsDenied);
  FManualClipboardUsed := True;
  Result := FClient.RequestClipboardRead;
end;

function TLdViewer.RequestClipboardWrite(const Text: RawByteString): TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  if FClipboardSync <> nil then
    Exit(lsDenied);
  FManualClipboardUsed := True;
  Result := FClient.RequestClipboardWrite(Text);
end;

function TLdViewer.SendText(const Text: RawByteString): TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.SendText(Text);
end;

function TLdViewer.TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
begin
  Receipt := Default(TLdTextReceipt);
  Result := (FClient <> nil) and FClient.TakeTextReceipt(Receipt);
end;

function TLdViewer.SendShortcut(const Keys: array of Word): TLdStatus;
begin
  if FClient = nil then
    Exit(lsClosed);
  Result := FClient.SendShortcut(Keys);
end;

function TLdViewer.TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
begin
  Receipt := Default(TLdShortcutReceipt);
  Result := (FClient <> nil) and FClient.TakeShortcutReceipt(Receipt);
end;

function TLdViewer.CursorSnapshot(out Cursor: TLdCursor): Boolean;
begin
  Cursor := Default(TLdCursor);
  Result := (FClient <> nil) and FClient.CursorSnapshot(Cursor);
end;

function TLdViewer.DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
begin
  Layout := Default(TLdDisplayLayout);
  Result := (FClient <> nil) and FClient.DisplayLayout(Layout);
end;

function TLdViewer.DesktopPaused: Boolean;
begin
  Result := (FClient <> nil) and FClient.DesktopPaused;
end;

function TLdViewer.DesktopEpoch: QWord;
begin
  if FClient = nil then
    Exit(0);
  Result := FClient.DesktopEpoch;
end;

function TLdViewer.Permissions: TLdPermissions;
begin
  if FClient = nil then
    Exit([]);
  Result := FClient.Permissions;
end;

function TLdViewer.ControlEnabled: Boolean;
begin
  Result := (FClient <> nil) and FClient.ControlEnabled;
end;

function TLdViewer.ControlPending: Boolean;
begin
  Result := (FClient <> nil) and FClient.ControlPending;
end;

function TLdViewer.Stats: TLdClientStats;
begin
  Result := Default(TLdClientStats);
  if FClient <> nil then
    Result := FClient.Stats;
end;

function TLdViewer.PresentationStats: TLdPresentationStats;
begin
  Result := Default(TLdPresentationStats);
  if FClient <> nil then
    Result := FClient.PresentationStats;
end;

function TLdViewer.State: TLdSessionState;
begin
  if FClient = nil then
    Exit(ssClosed);
  Result := FClient.State;
end;

function TLdViewer.ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
begin
  Status := lsClosed;
  Text := '';
  if FClipboardSync <> nil then
  begin
    Status := lsDenied;
    Exit(False);
  end;
  Result := (FClient <> nil) and FClient.ClipboardReply(Status, Text);
end;

procedure TLdViewer.ResetInput;
begin
  if FClient <> nil then
    FClient.ResetInput;
end;

procedure TLdViewer.SetRecorder(const Recorder: ILdSessionRecorder);
begin
  if FClient = nil then
    raise ELazDesk.Create('Viewer not connected');
  if FRecorder <> nil then
    raise ELazDesk.Create('Stop managed recording first');
  FClient.SetRecorder(Recorder);
  FBorrowedRecorder := Recorder <> nil;
end;

procedure TLdViewer.StartRecording(const Recorder: ILdSessionRecorder);
begin
  if (FClient = nil) or (FClient.State = ssClosed) or (Recorder = nil) or Recording or FBorrowedRecorder then
    raise ELazDesk.Create('Invalid viewer recording state');
  FRecorder := Recorder;
  FRecordingStatus := lsOk;
  try
    FClient.SetRecorder(Recorder);
  except
    FClient.SetRecorder(nil);
    FRecorder := nil;
    raise;
  end;
end;

procedure TLdViewer.StartRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
  const Protector: ILdProtector; const FileContext: RawByteString; const Budget: ILdQueueBudget);
begin
  if (FClient = nil) or (FClient.State = ssClosed) or Recording or FBorrowedRecorder then
    raise ELazDesk.Create('Invalid viewer recording state');
  if Options.ReuseNetworkFull then
    raise ELazDesk.Create('Viewer records decoded frames');
  StartRecording(CreateSdkRecorder(FileName, Options, Protector, FileContext, Budget));
end;

function TLdViewer.StopRecording: TLdStatus;
var
  R: ILdSessionRecorder;
begin
  R := FRecorder;
  FRecorder := nil;
  if R = nil then
    Exit(FRecordingStatus);
  if FClient <> nil then
    FClient.SetRecorder(nil);
  try
    FRecordingStatus := R.Finish;
  except
    FRecordingStatus := lsFailed;
  end;
  Result := FRecordingStatus;
end;

function TLdViewer.Recording: Boolean;
begin
  Result := FRecorder <> nil;
end;

function TLdViewer.RecordingStatus: TLdStatus;
begin
  if FRecorder <> nil then
    Result := FRecorder.LastStatus
  else
    Result := FRecordingStatus;
end;

procedure TLdViewer.EnableClipboardSync(const Local: ILdClipboard; Directions: TLdClipboardDirections;
  IntervalMs: Cardinal);
begin
  if (FClient = nil) or (FClient.State = ssClosed) or (FClipboardSync <> nil) or FManualClipboardUsed then
    raise ELazDesk.Create('Enable clipboard sync before any manual clipboard request');
  FClipboardSync := TLdClipboardSync.Create(FClient, Local, Directions, IntervalMs);
end;

function TLdViewer.ClipboardSyncEnabled: Boolean;
begin
  Result := FClipboardSync <> nil;
end;

function TLdViewer.ClipboardSyncStats: TLdClipboardSyncStats;
begin
  Result := Default(TLdClipboardSyncStats);
  if FClipboardSync <> nil then
    Result := FClipboardSync.Stats;
end;

end.
