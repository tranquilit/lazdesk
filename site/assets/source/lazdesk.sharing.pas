unit lazdesk.sharing;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.feed,
  lazdesk.capture.selection,
  lazdesk.pipeline,
  lazdesk.session.types,
  lazdesk.session.server,
  lazdesk.security,
  lazdesk.transport,
  lazdesk.codec,
  lazdesk.scheduler,
  lazdesk.input,
  lazdesk.cursor,
  lazdesk.clipboard,
  lazdesk.recording.session,
  lazdesk.settings,
  lazdesk.desktop,
  lazdesk.capture.displays,
  lazdesk.desktop.worker;

type
  /// Association of an admitted peer identifier and its owned connection reference.
  TLdSharingPeerConnection = record
    ID: QWord;
    Value: ILdConnection;
  end;

  /// Managed preview source, sink, demand control and observed/presented sequences.
  TLdSharingPreview = record
    Source: ILdCapture;
    Sink: ILdFrameSink;
    Control: ILdPreviewControl;
    LastPresented, LastObserved: QWord;
  end;

  /// Tracked admission attempt together with its pending or terminal result.
  TLdSharingAdmission = record
    Info: TLdAdmissionInfo;
    Attempt: ILdConnectionAttempt;
  end;

  /// Optional owner-thread facade. No LCL or networking dependency. Native
  // services may be attached explicitly. Legacy sources/raw transports remain caller-owned.
  // StopSharing keeps the feed/preview alive; StopCapture closes the facade.
  TLdSharing = class
  private
    FSource: ILdCapture;
    FRevocation: ILdDesktopRevocation;
    FFeed: ILdCaptureFeed;
    FShare: ILdCapture;
    FSelection: ILdCaptureSelection;
    FPipeline: TLdPipeline;
    FServer: TLdRemoteServer;
    FPending: ILdCapturePending;
    FNextCapture: QWord;
    FPeriod, FVideoFPS, FCaptureFPS: Integer;
    FScheduler: ILdCaptureScheduler;
    FDisplaySet: ILdDisplayCaptureSet;
    FDisplayPlanner: ILdDisplayDemandPlanner;
    FRequestedDisplays: TLdDisplayIDs;
    FRequested, FClosed, FPaused, FRevoked: Boolean;
    FAcquisitions: QWord;
    FOwnSource, FConfigured: Boolean;
    FOptions: TLdSharingOptions;
    FConnections: array of TLdSharingPeerConnection;
    FAdmissions: array of TLdSharingAdmission;
    FNextAdmission: QWord;
    FServices: TLdDesktopServices;
    FSessionRecorder: ILdSessionRecorder;
    FRecordingStatus, FSessionRecordingStatus: TLdStatus;
    FPreviews: array of TLdSharingPreview;
    FRecordSource: ILdCapture;
    FRecorder: ILdSessionRecorder;
    FRecordEpoch, FRecordNative, FRecordSelection: QWord;
    FError: TLdErrorInfo;
    FPendingSelection, FConfiguring: Boolean;
    procedure Init(const Source: ILdCapture; FPS: Integer; AllowUnverified: Boolean);
    procedure InitConfigured(const Source: ILdCapture; const Options: TLdSharingOptions;
      OwnSource: Boolean);
    procedure SweepConnections;
    procedure StepAdmissions;
    procedure CancelAdmissions;
    function PreviewIndex(const Preview: ILdCapture): Integer;
    procedure ResetPreview(Index: Integer);
    function AdmissionIndex(ID: QWord): Integer;
    function OwnsConnection(const Value: ILdConnection): Boolean;
    procedure StepConsumers;
    function ReconcileDisplays: TLdStatus;
    function SelectionAvailable(const Options: TLdShareOptions): TLdStatus;
    procedure ReportError(Component: TLdComponentKind; Status: TLdStatus;
      const Message: string; Recoverable: Boolean);
  public
    /// Wrap a caller-owned capture source using the legacy cadence configuration.
    constructor Create(const Source: ILdCapture; FPS: Integer;
      AllowUnverified: Boolean = False); overload;
    /// Validate options and create an SDK-owned capture through the registered factory.
    constructor Create(const Options: TLdSharingOptions); overload;
    /// Explicit native/worker/custom source with full SDK settings.
    constructor Create(const Source: ILdCapture; const Options: TLdSharingOptions;
      OwnSource: Boolean = False); overload;
    /// Services must belong to this same authorized capture context. Their
    // lifetime is retained by the SDK, with optional ownership of Capture.Close.
    constructor Create(const Services: TLdDesktopServices; const Options: TLdSharingOptions;
      OwnSource: Boolean = True); overload;
    /// Stop the capture context and release its managed sessions, previews and recorders.
    destructor Destroy; override;
    /// Return the layout of the current fresh authorized sample.
    function Layout(out Value: TLdDisplayLayout): TLdStatus;
    /// Return the current immutable authorized capture sample.
    function Snapshot(out Sample: TLdCaptureSample): TLdStatus;
    /// Create an independently scheduled capture reader; the caller handles rendering.
    function NewPreview: ILdCapture; overload;
    /// Create a caller-rendered preview reader with an explicit maximum cadence.
    function NewPreview(MaxFPS: Integer): ILdCapture; overload;
    /// Managed preview: release the sink before its control is destroyed.
    function CreatePreview(const Sink: ILdFrameSink): ILdCapture;
    /// Remove a managed preview and release its sink reference.
    procedure RemovePreview(const Preview: ILdCapture);
    /// Apply new selection options to a preview without changing the shared selection.
    function ConfigurePreview(const Preview: ILdCapture; const Options: TLdShareOptions): TLdStatus;
    /// Enable or suspend the managed preview's capture demand.
    function EnablePreview(const Preview: ILdCapture; Enabled: Boolean): TLdStatus;
    /// Set the managed preview's maximum frame cadence.
    function SetPreviewFPS(const Preview: ILdCapture; FPS: Integer): TLdStatus;
    /// Use after external renderer clear/recreation. Does not change sharing.
    function RefreshPreview(const Preview: ILdCapture): TLdStatus;
    /// Recording has its own demand and encoder. The SDK owns finalization
    // after attachment; keep the recorder/writer alive until StopRecording.
    procedure StartRecording(const Recorder: ILdSessionRecorder; FPS: Integer;
      const Selection: TLdShareOptions);
    /// Stop and finalize the independent local recording.
    function StopRecording: TLdStatus;
    /// Report whether an independent local recorder is attached.
    function Recording: Boolean;
    /// Create and attach an independent local file recorder with its own selection and cadence.
    procedure StartRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      FPS: Integer; const Selection: TLdShareOptions; const Protector: ILdProtector = nil;
      const FileContext: RawByteString = '');
    /// Session recording follows the actual shared video and authorized events.
    // Unlike independent recording, it does not drive capture without peers.
    procedure StartSessionRecording(const Recorder: ILdSessionRecorder);
    /// Create and attach a recorder following the shared session's video and permitted events.
    procedure StartSessionRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      const Protector: ILdProtector = nil; const FileContext: RawByteString = '');
    /// Detach and finalize the managed session recording.
    function StopSessionRecording: TLdStatus;
    /// Report whether a shared-session recorder is attached.
    function SessionRecording: Boolean;
    /// Return the last independent recording status.
    function RecordingStatus: TLdStatus;
    /// Return the last shared-session recording status.
    function SessionRecordingStatus: TLdStatus;
    /// Most recently reported structured SDK error.
    property LastError: TLdErrorInfo read FError;
    /// Return the current capture/sharing lifecycle state.
    function State: TLdSharingState;
    /// Return the available desktop authorization information for this context.
    function AccessInfo: TLdDesktopAccessInfo;
    /// May be retained by an OS notification callback; no SDK method may be
    // invoked off-thread. The next guard boundary observes the notification.
    property Revocation: ILdDesktopRevocation read FRevocation;
    /// Return the source's advertised features.
    function SourceCapabilities: TLdCapabilities;
    /// Return the source backend identifier.
    function SourceBackend: string;
    /// Request a one-shot acquisition (e.g. to enumerate layout without preview).
    procedure RequestCapture;
    /// Opt in before sharing. Freeze the initially active physical IDs as the
    // authorized catalogue. Never call SetDisplays externally after enabling.
    function EnableAutomaticDisplays: TLdStatus;
    /// Request a sample of a currently inactive approved monitor (0 = all).
    // After Step publishes it, apply the new selection before the next Step.
    function RequestDisplay(ID: QWord): TLdStatus;
    /// Set the upper limit on the physical capture cadence.
    procedure SetCaptureMaxFPS(Value: Integer);
    /// Count of successful physical acquisitions observed by the facade.
    property Acquisitions: QWord read FAcquisitions;
    /// Validate and apply new remote sharing geometry without replacing the server.
    function ConfigureShare(const Options: TLdShareOptions): TLdStatus;
    /// Owner-thread transaction for settings that do not replace the source,
    // encoder, worker or permissions. lsAgain means retry without changes.
    function LiveOptions: TLdLiveSharingOptions;
    /// Validate and apply the supported live configuration as one owner-thread operation.
    function ConfigureLive(const Value: TLdLiveSharingOptions): TLdStatus;
    /// Apply the stream settings to the active server.
    function ConfigureStream(const Options: TLdStreamOptions): TLdStatus;
    /// Start the server with explicit authentication and authorization; encoder/services depend on
    // the overload.
    procedure StartSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; AllowUnprotected: Boolean = False;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      const Cursor: ILdCursorProvider = nil); overload;
    /// Start the server with explicit authentication and authorization; encoder/services depend on
    // the overload.
    procedure StartSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      const Cursor: ILdCursorProvider = nil); overload;
    /// Apply all configured SDK stream settings to a host-selected encoder.
    procedure StartConfiguredSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; const Input: ILdInputInjector = nil;
      const Clipboard: ILdClipboard = nil; const Cursor: ILdCursorProvider = nil);
    /// Uses the optional services passed to the SDK constructor. Permissions
    // still require an explicit authenticator and authorization policy.
    procedure StartDesktopSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization);
    /// Pollable readiness: no capture is performed here. lsAgain requests a sample.
    function Prepare: TLdStatus;
    /// Attach an optional transport listener to the active sharing server.
    procedure SetListener(const Listener: ILdListener);
    /// Enable adaptive rate control using the specified minimum FPS and quality.
    procedure EnableAdaptive(MinFPS: Integer; MinQuality: Integer = 0);
    /// Set the diagnostic callback for the active sharing server.
    procedure SetDiagnostic(const Handler: TLdSessionDiagnostic);
    /// Read-only owner-thread notifications. Register after StartSharing and
    // before admitting peers. The sender is the underlying server, borrowed.
    procedure SetPeerEvents(const Added, Authenticated, Disconnected,
      PermissionsChanged: TLdPeerEvent);
    /// Return the number of admitted sessions, including those awaiting authentication.
    function ClientCount: Integer;
    /// Return a snapshot of the active server's peer descriptions.
    function Peers: TLdPeerInfos;
    /// Look up the specified peer and return its current information if found.
    function GetPeerInfo(PeerID: QWord; out Info: TLdPeerInfo): Boolean;
    /// Return a snapshot of the sharing server's current statistics.
    function Stats: TLdServerStats;
    /// Suspend video publication without disconnecting the sessions.
    procedure PauseSharing;
    /// Resume video publication using a fresh video reference.
    procedure ResumeSharing;
    /// Stop network sharing, cancel admissions and finalize the session recorder; keep local
    // capture.
    procedure StopSharing;
    /// Close the sharing context and its managed consumers; the facade cannot reopen it.
    procedure StopCapture;
    /// Admit a caller-managed transport and return its local peer identifier on success.
    function TryAddPeer(const Transport: ILdTransport; out PeerID: QWord): TLdStatus;
    /// Remove the specified admitted session and release its managed connection.
    function RemovePeer(PeerID: QWord): TLdStatus;
    /// Admit an established connection and retain it for the lifetime of the peer on success.
    function TryAddConnection(const Connection: ILdConnection; out PeerID: QWord): TLdStatus;
    /// Bounded one-shot admissions; result remains until TakeAdmission.
    // Successful queuing transfers responsibility for cancelling the attempt.
    function QueueConnection(const Attempt: ILdConnectionAttempt; out ID: QWord): TLdStatus;
    /// Read a pending or completed admission result without removing it.
    function GetAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
    /// Retrieve and remove a completed admission result, if available.
    function TakeAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
    /// Cancel a still-pending admission by its identifier.
    function CancelAdmission(ID: QWord): TLdStatus;
    /// Advance capture demand, local consumers, admissions and remote sessions on the owner
    // thread.
    function Step: TLdStatus;
    /// Borrowed underlying server, available only while sharing is active.
    property Server: TLdRemoteServer read FServer;  // borrowed, owner thread only
    /// Shared capture feed used by the local and remote consumers.
    property Feed: ILdCaptureFeed read FFeed;
  end;

implementation

uses
  lazdesk.presentation;

constructor TLdSharing.Create(const Source: ILdCapture; FPS: Integer; AllowUnverified: Boolean);
begin
  inherited Create;
  Init(Source, FPS, AllowUnverified);
end;

constructor TLdSharing.Create(const Options: TLdSharingOptions);
var
  Source: ILdCapture;
  CaptureOptions: TLdCaptureOptions;
begin
  inherited Create;
  Require(ValidateSharingOptions(Options), 'Sharing options');
  CaptureOptions := Options.Capture;
  CaptureOptions.FPS := Options.CaptureMaxFPS;
  Source := CreateCapture(CaptureOptions);
  InitConfigured(Source, Options, True);
end;

constructor TLdSharing.Create(const Source: ILdCapture; const Options: TLdSharingOptions;
  OwnSource: Boolean);
begin
  inherited Create;
  Require(ValidateSharingOptions(Options), 'Sharing options');
  InitConfigured(Source, Options, OwnSource);
end;

constructor TLdSharing.Create(const Services: TLdDesktopServices; const Options: TLdSharingOptions;
  OwnSource: Boolean);
begin
  inherited Create;
  Require(ValidateSharingOptions(Options), 'Sharing options');
  if (Services.Input <> nil) and not Options.Capture.AllowInput then
    raise ELazDesk.Create('Native input not enabled in capture options');
  InitConfigured(Services.Capture, Options, OwnSource);
  FServices := Services;
end;

procedure TLdSharing.InitConfigured(const Source: ILdCapture; const Options: TLdSharingOptions;
  OwnSource: Boolean);
begin
  FOptions := Options;
  FConfigured := True;
  FOwnSource := OwnSource;
  FSource := Source;
  Init(Source, Options.CaptureMaxFPS, Options.AllowUnverified);
  FVideoFPS := Options.Stream.FPS;
  FPendingSelection := True;  // validate against first authorized sample
  FRequested := True;
end;

procedure TLdSharing.Init(const Source: ILdCapture; FPS: Integer; AllowUnverified: Boolean);
begin
  if (Source = nil) or (FPS < 1) or (FPS > 60) then
    raise ELazDesk.Create('Invalid sharing source/FPS');
  FSource := Source;
  FCaptureFPS := FPS;
  FPeriod := (1000 + FPS - 1) div FPS;
  FScheduler := CreateCaptureScheduler;
  FVideoFPS := FPS;
  FRevocation := CreateDesktopRevocation;
  FFeed := CreateCaptureFeed(Source, AllowUnverified, 1000, FOptions.ResourceBudget, FRevocation);
  FPipeline := TLdPipeline.Create(Source, AllowUnverified);
  FPipeline.AddSampleSink(FFeed as ILdSampleSink);
  FShare := CreateSelectedCapture(FFeed, Default(TLdShareOptions));
  FSelection := FShare as ILdCaptureSelection;
  Supports(Source, ILdCapturePending, FPending);
end;

destructor TLdSharing.Destroy;
begin
  StopCapture;
  inherited Destroy;
end;

function TLdSharing.Snapshot(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  if FClosed then
    Exit(lsClosed);
  Result := FFeed.Snapshot(Sample);
  if Result = lsAgain then
    RequestCapture;
end;

function TLdSharing.Layout(out Value: TLdDisplayLayout): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Value := Default(TLdDisplayLayout);
  Result := Snapshot(S);
  if Result = lsOk then
    Value := S.Layout;
end;

function TLdSharing.NewPreview: ILdCapture;
begin
  if FConfigured then
    Result := NewPreview(FOptions.PreviewMaxFPS)
  else
    Result := NewPreview(FCaptureFPS);
end;

function TLdSharing.NewPreview(MaxFPS: Integer): ILdCapture;
var
  Options: TLdShareOptions;
begin
  if FClosed then
    raise ELazDesk.Create('Capture closed');
  Options := Default(TLdShareOptions);
  if FConfigured then
    Options := FOptions.Preview;
  Result := CreateSelectedCapture(FFeed, Options, FScheduler.NewDemand(MaxFPS));
end;

function TLdSharing.CreatePreview(const Sink: ILdFrameSink): ILdCapture;
var
  N: Integer;
begin
  if Sink = nil then
    raise ELazDesk.Create('Missing preview sink');
  Result := NewPreview;
  N := Length(FPreviews);
  SetLength(FPreviews, N + 1);
  FPreviews[N].Source := Result;
  FPreviews[N].Sink := Sink;
  FPreviews[N].Control := Result as ILdPreviewControl;
end;

function TLdSharing.PreviewIndex(const Preview: ILdCapture): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FPreviews) do
    if FPreviews[I].Source = Preview then
      Exit(I);
  Result := -1;
end;

procedure TLdSharing.ResetPreview(Index: Integer);
begin
  ClearFrameSink(FPreviews[Index].Sink);
  FPreviews[Index].LastPresented := 0;
  FPreviews[Index].LastObserved := 0;
end;

function TLdSharing.ConfigurePreview(const Preview: ILdCapture;
  const Options: TLdShareOptions): TLdStatus;
var
  I: Integer;
  Selection: ILdCaptureSelection;
  Changed: Boolean;
begin
  if FClosed then
    Exit(lsClosed);
  I := PreviewIndex(Preview);
  if I < 0 then
    Exit(lsInvalid);
  Result := SelectionAvailable(Options);
  if Result <> lsOk then
    Exit;
  Selection := Preview as ILdCaptureSelection;
  Changed := not SameShareOptions(Selection.Options, Options);
  Result := Selection.ApplyOptions(Options);
  if (Result = lsOk) and Changed then
    ResetPreview(I);
  if Result = lsAgain then
    if FDisplayPlanner <> nil then
      RequestDisplay(SelectionDisplayID(Options))
    else
      RequestCapture;
end;

function TLdSharing.EnablePreview(const Preview: ILdCapture; Enabled: Boolean): TLdStatus;
var
  I: Integer;
begin
  if FClosed then
    Exit(lsClosed);
  I := PreviewIndex(Preview);
  if I < 0 then
    Exit(lsInvalid);
  if FPreviews[I].Control.Enabled <> Enabled then
  begin
    FPreviews[I].Control.SetEnabled(Enabled);
    ResetPreview(I);
    if Enabled then
      FNextCapture := 0;
  end;
  Result := lsOk;
end;

function TLdSharing.SetPreviewFPS(const Preview: ILdCapture; FPS: Integer): TLdStatus;
var
  I: Integer;
begin
  if FClosed then
    Exit(lsClosed);
  I := PreviewIndex(Preview);
  if (I < 0) or (FPS < 1) or (FPS > 60) then
    Exit(lsInvalid);
  FPreviews[I].Control.SetMaxFPS(FPS);
  Result := lsOk;
end;

function TLdSharing.RefreshPreview(const Preview: ILdCapture): TLdStatus;
var
  I: Integer;
begin
  if FClosed then
    Exit(lsClosed);
  I := PreviewIndex(Preview);
  if I < 0 then
    Exit(lsInvalid);
  ResetPreview(I);
  if FPreviews[I].Control.Enabled then
  begin
    FPreviews[I].Control.SetEnabled(False);
    FPreviews[I].Control.SetEnabled(True);
    FNextCapture := 0;
  end;
  Result := lsOk;
end;

procedure TLdSharing.RemovePreview(const Preview: ILdCapture);
var
  I, J: Integer;
begin
  for I := 0 to High(FPreviews) do
    if FPreviews[I].Source = Preview then
    begin
      ClearFrameSink(FPreviews[I].Sink);
      FPreviews[I].Source.Close;
      for J := I to High(FPreviews) - 1 do
        FPreviews[J] := FPreviews[J + 1];
      SetLength(FPreviews, Length(FPreviews) - 1);
      Exit;
    end;
end;

procedure TLdSharing.ReportError(Component: TLdComponentKind; Status: TLdStatus;
  const Message: string; Recoverable: Boolean);
begin
  FError := Default(TLdErrorInfo);
  FError.Component := Component;
  FError.Status := Status;
  FError.Message := Message;
  FError.Recoverable := Recoverable;
end;

procedure TLdSharing.StartRecording(const Recorder: ILdSessionRecorder; FPS: Integer;
  const Selection: TLdShareOptions);
var
  Reader: ILdCapture;
  C: ILdCaptureSelection;
begin
  if FClosed or (Recorder = nil) or (FRecorder <> nil) then
    raise ELazDesk.Create('Invalid recording state');
  Require(SelectionAvailable(Selection), 'Recording display availability');
  Reader := NewPreview(FPS);
  C := Reader as ILdCaptureSelection;
  Require(C.ApplyOptions(Selection), 'Recording selection (acquire layout first)');
  FRecordSource := Reader;
  FRecorder := Recorder;
  FRecordingStatus := lsOk;
  FRecordEpoch := 0;
  FRecordNative := 0;
  FRecordSelection := 0;
end;

function TLdSharing.StopRecording: TLdStatus;
var
  R: ILdSessionRecorder;
begin
  if FRecordSource <> nil then
    FRecordSource.Close;
  FRecordSource := nil;
  R := FRecorder;
  FRecorder := nil;
  if R <> nil then
    try
      FRecordingStatus := R.Finish;
    except
      FRecordingStatus := lsFailed;
    end;
  Result := FRecordingStatus;
end;

function TLdSharing.Recording: Boolean;
begin
  Result := FRecorder <> nil;
end;

procedure TLdSharing.StartRecordingFile(const FileName: string;
  const Options: TLdRecordingOptions; FPS: Integer; const Selection: TLdShareOptions;
  const Protector: ILdProtector; const FileContext: RawByteString);
var
  Recorder: ILdSessionRecorder;
begin
  if FClosed or Recording or (FPS < 1) or (FPS > 60) then
    raise ELazDesk.Create('Invalid recording state or FPS');
  if (Options.Tracks <> []) or Options.ReuseNetworkFull then
    raise ELazDesk.Create('Independent recording has no session input or network frames');
  Require(SelectionAvailable(Selection), 'Recording display availability');
  Require(FSelection.ValidateOptions(Selection), 'Recording selection');
  Recorder := CreateSdkRecorder(FileName, Options, Protector, FileContext, FOptions.ResourceBudget);
  StartRecording(Recorder, FPS, Selection);
end;

procedure TLdSharing.StartSessionRecording(const Recorder: ILdSessionRecorder);
begin
  if (FServer = nil) or FServer.Stopped or (Recorder = nil) or SessionRecording then
    raise ELazDesk.Create('Invalid session recording state');
  FSessionRecorder := Recorder;
  FSessionRecordingStatus := lsOk;
  try
    FServer.SetRecorder(Recorder);
  except
    FServer.SetRecorder(nil);
    FSessionRecorder := nil;
    raise;
  end;
end;

procedure TLdSharing.StartSessionRecordingFile(const FileName: string;
  const Options: TLdRecordingOptions; const Protector: ILdProtector; const FileContext: RawByteString);
begin
  if (FServer = nil) or FServer.Stopped or SessionRecording then
    raise ELazDesk.Create('Invalid session recording state');
  Require(FFeed.CheckAccess, 'Session recording access');
  StartSessionRecording(CreateSdkRecorder(FileName, Options, Protector, FileContext, FOptions.ResourceBudget));
end;

function TLdSharing.StopSessionRecording: TLdStatus;
var
  R: ILdSessionRecorder;
begin
  R := FSessionRecorder;
  FSessionRecorder := nil;
  if (R <> nil) and (FServer <> nil) then
    FServer.SetRecorder(nil);
  if R <> nil then
    try
      FSessionRecordingStatus := R.Finish;
    except
      FSessionRecordingStatus := lsFailed;
    end;
  Result := FSessionRecordingStatus;
end;

function TLdSharing.SessionRecording: Boolean;
begin
  Result := FSessionRecorder <> nil;
end;

function TLdSharing.RecordingStatus: TLdStatus;
begin
  if FRecorder <> nil then
    Result := FRecorder.LastStatus
  else
    Result := FRecordingStatus;
end;

function TLdSharing.SessionRecordingStatus: TLdStatus;
begin
  if FSessionRecorder <> nil then
    Result := FSessionRecorder.LastStatus
  else
    Result := FSessionRecordingStatus;
end;

procedure TLdSharing.StepConsumers;
var
  I: Integer;
  S: TLdStatus;
  Sample: TLdCaptureSample;
  Base: QWord;
begin
  for I := 0 to High(FPreviews) do
    if FPreviews[I].Control.Enabled then
    begin
      S := AcquireSample(FPreviews[I].Source, Sample);
      if S = lsOk then
        try
          Base := 0;
          // Every skipped unchanged sample is pixel-equivalent to the last
          // successful presentation. Rebase the next real update to that
          // renderer sequence, not to an unpresented sequence.
          if (FPreviews[I].LastPresented <> 0) and
            (Sample.Damage.BaseSequence = FPreviews[I].LastObserved) and
            (Sample.Damage.Kind in [dkRegions, dkUnchanged]) then
            Base := FPreviews[I].LastPresented;
          if (Sample.Damage.Kind = dkUnchanged) and (Base <> 0) then
          begin
            FPreviews[I].LastObserved := Sample.Frame.Info.Sequence;
            S := lsAgain;
          end
          else
          begin
            S := DeliverFrame(FPreviews[I].Sink, Sample.Frame, Base, Sample.Damage.Areas);
            if S = lsOk then
            begin
              FPreviews[I].LastPresented := Sample.Frame.Info.Sequence;
              FPreviews[I].LastObserved := Sample.Frame.Info.Sequence;
            end;
          end;
        except
          S := lsFailed;
        end;
      if not (S in [lsOk, lsAgain, lsFull]) then
      begin
        ReportError(ckPreview, S, 'Preview disabled: ' + StatusText(S), True);
        ClearFrameSink(FPreviews[I].Sink);
        FPreviews[I].LastPresented := 0;
        FPreviews[I].LastObserved := 0;
        FPreviews[I].Control.SetEnabled(False);
      end;
    end;
  if FRecorder <> nil then
  begin
    S := AcquireSample(FRecordSource, Sample);
    if S = lsOk then
      try
        if (FRecordEpoch = 0) or (FRecordNative <> Sample.DesktopRevision) or
          (FRecordSelection <> Sample.ShareRevision) then
        begin
          Inc(FRecordEpoch);
          FRecordNative := Sample.DesktopRevision;
          FRecordSelection := Sample.ShareRevision;
        end;
        FRecorder.Frame(Sample.Frame, Sample.Layout, FRecordEpoch);
        S := FRecorder.LastStatus;
      except
        S := lsFailed;
      end;
    if not (S in [lsOk, lsAgain]) then
    begin
      ReportError(ckRecording, S, 'Recording stopped: ' + StatusText(S), True);
      try
        StopRecording;
      except
      end;
    end;
  end;
end;

procedure TLdSharing.RequestCapture;
begin
  if not FClosed then
  begin
    FRequested := True;
    FRequestedDisplays := nil;  // request complete catalogue when routing
  end;
end;

function TLdSharing.EnableAutomaticDisplays: TLdStatus;
var
  C: ILdDisplayCaptureSet;
  P: ILdDisplayDemandPlanner;
  IDs: TLdDisplayIDs;
  I: Integer;
  ShareID, PreviewID: QWord;
  ShareFound, PreviewFound: Boolean;
  Current: TLdLiveSharingOptions;
begin
  if FClosed then
    Exit(lsClosed);
  if FConfiguring or (FServer <> nil) then
    Exit(lsInvalid);
  if FDisplayPlanner <> nil then
    Exit(lsOk);
  if not Supports(FSource, ILdDisplayCaptureSet, C) or
    not Supports(FScheduler, ILdDisplayDemandPlanner, P) then
      Exit(lsUnsupported);
  Result := FFeed.CheckAccess;
  if Result <> lsOk then
    Exit;
  IDs := C.ActiveDisplays;
  Current := LiveOptions;
  ShareID := SelectionDisplayID(Current.Selection);
  PreviewID := 0;
  if FConfigured then
    PreviewID := SelectionDisplayID(FOptions.Preview);
  ShareFound := ShareID = 0;
  PreviewFound := PreviewID = 0;
  for I := 0 to High(IDs) do
  begin
    ShareFound := ShareFound or (IDs[I] = ShareID);
    PreviewFound := PreviewFound or (IDs[I] = PreviewID);
  end;
  if not ShareFound or not PreviewFound then
    Exit(lsInvalid);
  Result := P.SetCatalogue(IDs);
  if Result <> lsOk then
    Exit;
  FDisplaySet := C;
  FDisplayPlanner := P;
end;

function TLdSharing.RequestDisplay(ID: QWord): TLdStatus;
var
  I, N: Integer;
begin
  if FClosed then
    Exit(lsClosed);
  if FDisplayPlanner = nil then
    Exit(lsUnsupported);
  if not FDisplayPlanner.Allowed(ID) then
    Exit(lsInvalid);
  if ID = 0 then
  begin
    RequestCapture;
    Exit(lsOk);
  end;
  // An existing full-catalogue request covers every individual display.
  if FRequested and (Length(FRequestedDisplays) = 0) then
    Exit(lsOk);
  for I := 0 to High(FRequestedDisplays) do
    if FRequestedDisplays[I] = ID then
      Exit(lsOk);
  N := Length(FRequestedDisplays);
  SetLength(FRequestedDisplays, N + 1);
  FRequestedDisplays[N] := ID;
  FRequested := True;
  Result := lsOk;
end;

function TLdSharing.SelectionAvailable(const Options: TLdShareOptions): TLdStatus;
var
  S: TLdCaptureSample;
  ID: QWord;
begin
  if FDisplayPlanner = nil then
    Exit(lsOk);
  if not ValidShareOptions(Options) then
    Exit(lsInvalid);
  ID := SelectionDisplayID(Options);
  if not FDisplayPlanner.Allowed(ID) then
    Exit(lsInvalid);
  Result := FFeed.Snapshot(S);
  if Result = lsOk then
    Result := FDisplayPlanner.ValidateLayout(ID, S.Layout);
  if Result = lsAgain then
    RequestDisplay(ID);
end;

function TLdSharing.ReconcileDisplays: TLdStatus;
var
  Additional, IDs, Active: TLdDisplayIDs;
  I, N: Integer;
  Same: Boolean;
begin
  if FDisplayPlanner = nil then
    Exit(lsOk);
  Active := FDisplaySet.ActiveDisplays;
  if Length(Active) = 0 then
    Exit(lsDenied);
  for I := 0 to High(Active) do
    if (Active[I] = 0) or not FDisplayPlanner.Allowed(Active[I]) then
      Exit(lsDenied);
  Additional := nil;
  if FRequested then
  begin
    Additional := Copy(FRequestedDisplays);
    if Length(Additional) = 0 then
      SetLength(Additional, 1);  // zero = all
  end;
  // Keep the applied share surface pinned even while paused or no client is
  // ready. In particular, never reinterpret an entire desktop or pixel region
  // relative to a reduced composite when a new preview appears.
  if (FServer <> nil) or FPendingSelection then
  begin
    N := Length(Additional);
    SetLength(Additional, N + 1);
    if FPendingSelection then
      Additional[N] := SelectionDisplayID(FOptions.Selection)
    else
      Additional[N] := SelectionDisplayID(FSelection.Options);
  end;
  Result := FDisplayPlanner.Plan(Additional, IDs);
  if Result <> lsOk then
    Exit;
  // Do not close the last native context: keep the guard available while idle.
  // The ordinary demand scheduler still suppresses pixel acquisition.
  if Length(IDs) = 0 then
    Exit(lsOk);
  Same := Length(IDs) = Length(Active);
  if Same then
    for I := 0 to High(IDs) do
      if IDs[I] <> Active[I] then
      begin
        Same := False;
        Break;
      end;
  if Same then
    Exit(lsOk);
  Result := FDisplaySet.SetDisplays(IDs);
  if Result = lsOk then
    FNextCapture := 0;
end;

procedure TLdSharing.SetCaptureMaxFPS(Value: Integer);
begin
  if (Value < 1) or (Value > 60) then
    raise ELazDesk.Create('Capture FPS must be 1..60');
  if FCaptureFPS <> Value then
    FNextCapture := 0;
  FCaptureFPS := Value;
  if FConfigured then
    FOptions.CaptureMaxFPS := Value;
  FPeriod := (1000 + Value - 1) div Value;
end;

function TLdSharing.ConfigureShare(const Options: TLdShareOptions): TLdStatus;
begin
  if FConfiguring then
    Exit(lsAgain);
  if FClosed then
    Exit(lsClosed);
  Result := SelectionAvailable(Options);
  if Result <> lsOk then
    Exit;
  Result := FSelection.ApplyOptions(Options);
  if Result = lsAgain then
    RequestCapture;
  if Result = lsOk then
  begin
    FPendingSelection := False;
    FOptions.Selection := Options;
  end;
end;

function TLdSharing.ConfigureStream(const Options: TLdStreamOptions): TLdStatus;
begin
  if FConfiguring then
    Exit(lsAgain);
  if FServer = nil then
    Exit(lsClosed);
  Result := FServer.Configure(Options);
  if Result = lsOk then
  begin
    FVideoFPS := Options.FPS;
    FOptions.Stream := FServer.StreamOptions;
  end;
end;

function TLdSharing.LiveOptions: TLdLiveSharingOptions;
begin
  Result := Default(TLdLiveSharingOptions);
  Result.Selection := FOptions.Selection;
  if (FSelection <> nil) and not FPendingSelection then
    Result.Selection := FSelection.Options;
  Result.Stream := FOptions.Stream;
  Result.Stream.FPS := FVideoFPS;
  Result.CaptureMaxFPS := FCaptureFPS;
  Result.MaxPeers := FOptions.MaxPeers;
  if FServer <> nil then
  begin
    Result.Stream := FServer.StreamOptions;
    Result.MaxPeers := FServer.PeerLimit;
  end;
end;

function TLdSharing.ConfigureLive(const Value: TLdLiveSharingOptions): TLdStatus;
var
  Preparation: ILdSelectionPreparation;
  Prepared: ILdPreparedSelection;
  Proposed: TLdSharingOptions;
  ChangedSelection: Boolean;
begin
  if FClosed then
    Exit(lsClosed);
  if FConfiguring then
    Exit(lsAgain);
  if not FConfigured then
    Exit(lsUnsupported);  // explicit-source legacy mode
  Proposed := FOptions;
  Proposed.Selection := Value.Selection;
  Proposed.Stream := Value.Stream;
  if (FServer = nil) and (Proposed.Stream.Quality = 0) then
    Proposed.Stream.Quality := FOptions.Stream.Quality;
  Proposed.MaxPeers := Value.MaxPeers;
  Proposed.CaptureMaxFPS := Value.CaptureMaxFPS;
  Result := ValidateSharingOptions(Proposed);
  if Result <> lsOk then
    Exit;
  if FServer <> nil then
  begin
    if Value.MaxPeers < FServer.ClientCount then
      Exit(lsInvalid);
    Result := FServer.ValidateStreamOptions(Value.Stream);
    if Result <> lsOk then
      Exit;
  end;
  FConfiguring := True;
  try
    try
      ChangedSelection := not SameShareOptions(FSelection.Options, Value.Selection);
      if ChangedSelection or FPendingSelection then
      begin
        Result := SelectionAvailable(Value.Selection);
        if Result <> lsOk then
          Exit;
        if not Supports(FSelection, ILdSelectionPreparation, Preparation) then
          Exit(lsUnsupported);
        Result := Preparation.PrepareOptions(Value.Selection, Prepared);
        if Result = lsAgain then
          RequestCapture;
        if Result <> lsOk then
          Exit;
      end;
      if FServer <> nil then
      begin
        Result := FServer.Configure(Value.Stream);
        if Result <> lsOk then
          Exit;
        if FServer.Stopped then
          Exit(lsClosed);
      end;
      // No Step or other mutation is allowed from configuration callbacks. The
      // prepared commit performs no native I/O, so a topology race cannot split
      // the transaction. Every later sample revalidates the actual geometry.
      if Prepared <> nil then
      begin
        Result := Prepared.Commit;
        if Result <> lsOk then
        begin
          ReportError(ckCapture, Result, 'Prepared selection became stale; sharing stopped', True);
          StopSharing;
          Exit;
        end;
      end;
      if FServer <> nil then
      begin
        FServer.SetPeerLimit(Value.MaxPeers);
        if ChangedSelection then
          FServer.InvalidateVideo('Applied share selection changed');
        if FServer.Stopped then
          Exit(lsClosed);
        Proposed.Stream := FServer.StreamOptions;
      end;
      SetCaptureMaxFPS(Value.CaptureMaxFPS);
      FVideoFPS := Proposed.Stream.FPS;
      FOptions := Proposed;
      FPendingSelection := False;
      Result := lsOk;
    except
      on E: Exception do
      begin
        // Custom encoders/observers may raise after changing state. Never
        // continue publishing a partially applied configuration.
        try
          StopSharing;
        except
        end;
        Result := lsFailed;
        ReportError(ckSession, Result, 'Live configuration failed: ' + E.Message, True);
      end;
    end;
  finally
    FConfiguring := False;
  end;
end;

procedure TLdSharing.StartSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
  const Policy: ILdAuthorization; AllowUnprotected: Boolean;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard; const Cursor: ILdCursorProvider);
var
  SelectedInput: ILdInputInjector;
begin
  if FClosed or (FServer <> nil) then
    raise ELazDesk.Create('Capture closed or already sharing');
  if FPendingSelection then
    raise ELazDesk.Create('Initial selection is not validated');
  if (FDisplayPlanner <> nil) and ((Input <> nil) or (Clipboard <> nil) or (Cursor <> nil)) then
    raise ELazDesk.Create('Automatic display routing is view-only');
  Require(SelectionAvailable(FSelection.Options), 'Share display availability');
  Require(FFeed.CheckAccess, 'Sharing desktop access');
  if Input <> nil then
    SelectedInput := CreateSelectedInput(FShare, Input);
  FServer := TLdRemoteServer.Create(FShare, Encoder, Auth, Policy, FVideoFPS,
    SelectedInput, Clipboard, AllowUnprotected);
  try
    if Cursor <> nil then
      FServer.SetCursorProvider(CreateSelectedCursor(FShare, Cursor));
  except
    StopSharing;
    raise;
  end;
end;

procedure TLdSharing.StartSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard; const Cursor: ILdCursorProvider);
var
  Encoder: ILdEncoder;
begin
  if not FConfigured then
    raise ELazDesk.Create('Use the explicit encoder overload');
  if FPendingSelection then
    raise ELazDesk.Create('Acquire an authorized layout and validate the initial selection first');
  if (Input <> nil) and not FOptions.Capture.AllowInput then
    raise ELazDesk.Create('Input not enabled in capture options');
  Encoder := CreateEncoder(FOptions.Codec, FOptions.Stream.Quality);
  StartConfiguredSharing(Encoder, Auth, Policy, Input, Clipboard, Cursor);
end;

procedure TLdSharing.StartConfiguredSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
  const Policy: ILdAuthorization; const Input: ILdInputInjector; const Clipboard: ILdClipboard;
  const Cursor: ILdCursorProvider);
var
  TileSize: Integer;
begin
  if not FConfigured then
    raise ELazDesk.Create('Configured SDK source required');
  if (Encoder = nil) or (Encoder.Codec <> FOptions.Codec) then
    raise ELazDesk.Create('Encoder must match SDK codec');
  if (Input <> nil) and not FOptions.Capture.AllowInput then
    raise ELazDesk.Create('Input not enabled in capture options');
  StartSharing(Encoder, Auth, Policy, FOptions.AllowUnprotected, Input, Clipboard, Cursor);
  try
    FServer.SetPeerLimit(FOptions.MaxPeers);
    if FOptions.SharedControl then
      FServer.EnableSharedControl;
    TileSize := FOptions.TileSize;
    if TileSize = 0 then
      TileSize := 256;
    if FOptions.AsyncEncoding then
      FServer.EnableAsyncEncoding(TileSize, FOptions.ResourceBudget);
    Require(FServer.Configure(FOptions.Stream), 'Initial stream options');
    if FServer.Stopped then
      raise ELazDesk.Create('Sharing stopped during configuration');
  except
    StopSharing;
    raise;
  end;
end;

function TLdSharing.Prepare: TLdStatus;
var
  S: TLdCaptureSample;
begin
  if FClosed then
    Exit(lsClosed);
  Result := FFeed.Snapshot(S);
  if Result = lsAgain then
    RequestCapture;
  if (Result = lsOk) and FPendingSelection then
    Result := ConfigureShare(FOptions.Selection);
end;

procedure TLdSharing.StartDesktopSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization);
begin
  StartSharing(Auth, Policy, FServices.Input, FServices.Clipboard, FServices.Cursor);
end;

procedure TLdSharing.SetListener(const Listener: ILdListener);
begin
  if (FServer = nil) or (Listener = nil) then
    raise ELazDesk.Create('Missing running server/listener');
  FServer.SetListener(Listener);
end;

procedure TLdSharing.EnableAdaptive(MinFPS: Integer; MinQuality: Integer);
begin
  if FServer = nil then
    raise ELazDesk.Create('Sharing not started');
  FServer.EnableAdaptive(MinFPS, MinQuality);
end;

procedure TLdSharing.SetDiagnostic(const Handler: TLdSessionDiagnostic);
begin
  if FServer = nil then
    raise ELazDesk.Create('Sharing not started');
  FServer.OnDiagnostic := Handler;
end;

procedure TLdSharing.SetPeerEvents(const Added, Authenticated, Disconnected,
  PermissionsChanged: TLdPeerEvent);
begin
  if FServer = nil then
    raise ELazDesk.Create('Sharing not started');
  FServer.OnPeerAdded := Added;
  FServer.OnPeerAuthenticated := Authenticated;
  FServer.OnPeerDisconnected := Disconnected;
  FServer.OnPeerPermissionsChanged := PermissionsChanged;
end;

function TLdSharing.ClientCount: Integer;
begin
  if FServer = nil then
    Exit(0);
  Result := FServer.ClientCount;
end;

function TLdSharing.Peers: TLdPeerInfos;
begin
  if FServer = nil then
    Exit(nil);
  Result := FServer.Peers;
end;

function TLdSharing.GetPeerInfo(PeerID: QWord; out Info: TLdPeerInfo): Boolean;
begin
  Info := Default(TLdPeerInfo);
  Result := (FServer <> nil) and FServer.GetPeerInfo(PeerID, Info);
end;

function TLdSharing.Stats: TLdServerStats;
begin
  Result := Default(TLdServerStats);
  if FServer <> nil then
    Result := FServer.Stats;
end;

procedure TLdSharing.PauseSharing;
begin
  if FServer <> nil then
  begin
    FServer.PauseVideo;
    FPaused := True;
  end;
end;

procedure TLdSharing.ResumeSharing;
begin
  if FServer <> nil then
  begin
    FServer.ResumeVideo;
    FPaused := False;
  end;
end;

function TLdSharing.State: TLdSharingState;
begin
  if FRevoked then
    Exit(shRevoked);
  if FClosed then
    Exit(shClosed);
  if FServer = nil then
    Exit(shReady);
  if FPaused then
    Exit(shPaused);
  Result := shSharing;
end;

function TLdSharing.AccessInfo: TLdDesktopAccessInfo;
var
  Guard: ILdDesktopGuard;
begin
  if FClosed then
  begin
    Result := Default(TLdDesktopAccessInfo);
    Result.Status := lsClosed;
    Result.Revoked := FRevoked;
    Exit;
  end;
  Supports(FFeed, ILdDesktopGuard, Guard);
  Result := QueryDesktopAccess(Guard);
end;

function TLdSharing.SourceCapabilities: TLdCapabilities;
begin
  Result := [];
  if FSource <> nil then
    Result := FSource.Capabilities;
end;

function TLdSharing.SourceBackend: string;
begin
  Result := '';
  if FSource <> nil then
    Result := FSource.Backend;
end;

procedure TLdSharing.StopSharing;
begin
  FPaused := False;
  try
    FreeAndNil(FServer);
  finally
    try
      SweepConnections;
    finally
      try
        CancelAdmissions;
      finally
        try
          if StopSessionRecording <> lsOk then
            if FError.Status = lsOk then
              ReportError(ckRecording, FSessionRecordingStatus, 'Session recording incomplete', True);
        except
          on E: Exception do
          if FError.Status = lsOk then
            ReportError(ckRecording, lsFailed, 'Session recording finalization failed: ' + E.ClassName, True);
          end;
      end;
    end;
  end;
end;

procedure TLdSharing.StopCapture;
var
  I: Integer;
begin
  FClosed := True;
  if FScheduler <> nil then
    FScheduler.Close;
  FScheduler := nil;
  FDisplayPlanner := nil;
  FDisplaySet := nil;
  FRequestedDisplays := nil;
  // Clear local sinks immediately, before potentially slow recorder/network teardown.
  for I := 0 to High(FPreviews) do
    ClearFrameSink(FPreviews[I].Sink);
  try
    StopSharing;
  except
    if FError.Status = lsOk then
      ReportError(ckSession, lsFailed, 'Sharing teardown failed', False);
  end;
  try
    if StopRecording <> lsOk then
      if FError.Status = lsOk then
        ReportError(ckRecording, FRecordingStatus, 'Recording incomplete', True);
  except
    if FError.Status = lsOk then
      ReportError(ckRecording, lsFailed, 'Recording teardown failed', True);
  end;
  for I := 0 to High(FPreviews) do
    try
      FPreviews[I].Source.Close;
    except
    end;
  FPreviews := nil;
  try
    FreeAndNil(FPipeline);
  finally
    try
      if FFeed <> nil then
        FFeed.Close;
    finally
      FSelection := nil;
      FShare := nil;
      FFeed := nil;
      FPending := nil;
      FServices := Default(TLdDesktopServices);
      try
        if FOwnSource and (FSource <> nil) then
          FSource.Close;
      finally
        FSource := nil;
      end;  // legacy constructor leaves source to caller
    end;
  end;
end;

function TLdSharing.TryAddPeer(const Transport: ILdTransport; out PeerID: QWord): TLdStatus;
begin
  PeerID := 0;
  if FServer = nil then
    Exit(lsClosed);
  Result := FServer.TryAddPeer(Transport, PeerID);
end;

function TLdSharing.RemovePeer(PeerID: QWord): TLdStatus;
begin
  if FServer = nil then
    Exit(lsClosed);
  Result := FServer.RemovePeer(PeerID);
  SweepConnections;
end;

function TLdSharing.TryAddConnection(const Connection: ILdConnection; out PeerID: QWord): TLdStatus;
var
  N, I: Integer;
begin
  PeerID := 0;
  if FServer = nil then
    Exit(lsClosed);
  if (Connection = nil) or not Connection.Connected then
    Exit(lsClosed);
  for I := 0 to High(FConnections) do
    if FConnections[I].Value = Connection then
      Exit(lsInvalid);
  N := Length(FConnections);
  SetLength(FConnections, N + 1);
  try
    Result := TryAddPeer(Connection.Transport, PeerID);
    if Result = lsOk then
    begin
      FConnections[N].ID := PeerID;
      FConnections[N].Value := Connection;
    end;
  finally
    if PeerID = 0 then
      SetLength(FConnections, N);
  end;
end;

procedure TLdSharing.SweepConnections;
var
  I, J: Integer;
  Info: TLdPeerInfo;
  Keep: Boolean;
begin
  for I := High(FConnections) downto 0 do
  begin
    Keep := False;
    if FServer <> nil then
    begin
      Keep := FServer.GetPeerInfo(FConnections[I].ID, Info);
      if Keep and not FConnections[I].Value.Connected then
      begin
        FServer.RemovePeer(FConnections[I].ID);
        Keep := False;
      end;
    end;
    if not Keep then
    begin
      try
        FConnections[I].Value.Close;
      except
      end;
      for J := I to High(FConnections) - 1 do
        FConnections[J] := FConnections[J + 1];
      SetLength(FConnections, Length(FConnections) - 1);
    end;
  end;
end;

function TLdSharing.AdmissionIndex(ID: QWord): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FAdmissions) do
    if FAdmissions[I].Info.ID = ID then
      Exit(I);
  Result := -1;
end;

function TLdSharing.QueueConnection(const Attempt: ILdConnectionAttempt; out ID: QWord): TLdStatus;
var
  I, N: Integer;
begin
  ID := 0;
  if FClosed or (FServer = nil) or FServer.Stopped then
    Exit(lsClosed);
  if Attempt = nil then
    Exit(lsInvalid);
  for I := 0 to High(FAdmissions) do
    if FAdmissions[I].Attempt = Attempt then
      Exit(lsInvalid);
  if (Length(FAdmissions) >= LDMaxPeers) or (FNextAdmission = High(QWord)) then
    Exit(lsFull);
  N := Length(FAdmissions);
  SetLength(FAdmissions, N + 1);
  Inc(FNextAdmission);
  ID := FNextAdmission;
  FAdmissions[N].Info.ID := ID;
  FAdmissions[N].Info.Status := lsAgain;
  FAdmissions[N].Attempt := Attempt;
  Result := lsOk;
end;

function TLdSharing.GetAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
var
  I: Integer;
begin
  Info := Default(TLdAdmissionInfo);
  I := AdmissionIndex(ID);
  Result := I >= 0;
  if Result then
    Info := FAdmissions[I].Info;
end;

function TLdSharing.TakeAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
var
  I, J: Integer;
begin
  Info := Default(TLdAdmissionInfo);
  I := AdmissionIndex(ID);
  if I < 0 then
    Exit(False);
  if FAdmissions[I].Info.Status = lsAgain then
    Exit(False);
  Info := FAdmissions[I].Info;
  for J := I to High(FAdmissions) - 1 do
    FAdmissions[J] := FAdmissions[J + 1];
  SetLength(FAdmissions, Length(FAdmissions) - 1);
  Result := True;
end;

function TLdSharing.CancelAdmission(ID: QWord): TLdStatus;
var
  I: Integer;
  A: ILdConnectionAttempt;
begin
  I := AdmissionIndex(ID);
  if I < 0 then
    Exit(lsInvalid);
  if FAdmissions[I].Info.Status <> lsAgain then
    Exit(lsInvalid);
  A := FAdmissions[I].Attempt;
  FAdmissions[I].Attempt := nil;
  FAdmissions[I].Info.Status := lsClosed;
  FAdmissions[I].Info.Diagnostic := 'Admission cancelled';
  try
    if A <> nil then
      A.Cancel;
  except
  end;
  Result := lsOk;
end;

procedure TLdSharing.CancelAdmissions;
var
  I: Integer;
begin
  for I := 0 to High(FAdmissions) do
    if FAdmissions[I].Info.Status = lsAgain then
      CancelAdmission(FAdmissions[I].Info.ID)
    else if FAdmissions[I].Info.Status = lsOk then
    begin
      // Peer IDs belong to one server lifetime. Do not retain successful
      // admissions across a restart where an ID could be assigned again.
      FAdmissions[I].Info.Status := lsClosed;
      FAdmissions[I].Info.PeerID := 0;
      FAdmissions[I].Info.Diagnostic := 'Sharing stopped before admission was collected';
    end;
end;

function TLdSharing.OwnsConnection(const Value: ILdConnection): Boolean;
var
  I: Integer;
begin
  if Value <> nil then
    for I := 0 to High(FConnections) do
      if FConnections[I].Value = Value then
        Exit(True);
  Result := False;
end;

procedure TLdSharing.StepAdmissions;
var
  I: Integer;
  S: TLdStatus;
  C: ILdConnection;
  A: ILdConnectionAttempt;
  ID: QWord;
begin
  for I := 0 to High(FAdmissions) do
    if FAdmissions[I].Info.Status = lsAgain then
    begin
      C := nil;
      ID := 0;
      A := FAdmissions[I].Attempt;
      try
        S := A.TakeConnection(C);
        if S = lsAgain then
          Continue;
        if S = lsOk then
          if C = nil then
            S := lsInvalid
          else
            S := TryAddConnection(C, ID);
        if S <> lsOk then
          FAdmissions[I].Info.Diagnostic := A.LastError;
      except
        on E: Exception do
        begin
          S := lsFailed;
          FAdmissions[I].Info.Diagnostic := E.ClassName;
        end;
      end;
      FAdmissions[I].Attempt := nil;
      FAdmissions[I].Info.Status := S;
      FAdmissions[I].Info.PeerID := ID;
      if S <> lsOk then
      begin
        if FAdmissions[I].Info.Diagnostic = '' then
          FAdmissions[I].Info.Diagnostic := StatusText(S);
        try
          A.Cancel;
        except
        end;
        try
          if (C <> nil) and not OwnsConnection(C) then
            C.Close;
        except
        end;
      end;
      A := nil;
      C := nil;
    end;
end;

function TLdSharing.Step: TLdStatus;
var
  NowMs: QWord;
  S: TLdStatus;
  Want, Pending: Boolean;
  GuardDetails: ILdDesktopGuardDiagnostics;
  Msg: string;
begin
  if FConfiguring then
    Exit(lsAgain);
  if FClosed then
    Exit(lsClosed);
  Result := FFeed.CheckAccess;
  if Result <> lsOk then
  begin
    Msg := StatusText(Result);
    if Supports(FFeed, ILdDesktopGuardDiagnostics, GuardDetails) then
      if GuardDetails.GuardDiagnostic <> '' then
        Msg := GuardDetails.GuardDiagnostic;
    GuardDetails := nil;
    ReportError(ckCapture, Result, Msg, False);
    FRevoked := Result = lsDenied;
    StopCapture;
    Exit;
  end;
  S := ReconcileDisplays;
  if S <> lsOk then
  begin
    ReportError(ckCapture, S, 'Display routing: ' + StatusText(S), S in [lsAgain, lsFull]);
    // Do not publish from an incomplete or unauthorized plan. Temporary open
    // failures may be retried by the next Step; fatal failures close capture.
    if not (S in [lsAgain, lsFull]) then
    begin
      FRevoked := S = lsDenied;
      StopCapture;
    end;
    Exit(S);
  end;
  if FServer <> nil then
    StepAdmissions;
  NowMs := GetTickCount64;
  Result := lsAgain;
  Want := FRequested or FScheduler.Due(NowMs);
  if FServer <> nil then
    Want := Want or FServer.NeedsCapture(NowMs);
  Pending := (FPending <> nil) and FPending.Pending;
  if (Want or Pending) and (NowMs >= FNextCapture) then
  begin
    Result := FPipeline.Step;
    if Result = lsOk then
    begin
      Inc(FAcquisitions);
      FRequested := False;
      FRequestedDisplays := nil;
      FScheduler.Captured(NowMs);
      if FPendingSelection then
      begin
        S := ConfigureShare(FOptions.Selection);
        if S <> lsOk then
          ReportError(ckCapture, S, 'Initial selection not available', True);
      end;
    end;
    FNextCapture := NowMs + QWord(FPeriod);
    if (Result = lsAgain) and (FPending <> nil) and FPending.Pending then
      FNextCapture := NowMs + 2;
    if not (Result in [lsOk, lsAgain, lsFull]) then
    begin
      ReportError(ckCapture, Result, StatusText(Result), False);
      FRevoked := Result = lsDenied;
      StopCapture;
      Exit;
    end;
  end;
  if FServer <> nil then
  begin
    S := FServer.Step;
    if FServer.Stopped or not (S in [lsOk, lsAgain, lsFull]) then
    begin
      ReportError(ckSession, S, StatusText(S), True);
      StopSharing;
      // A server failure does not invalidate an otherwise authorized preview.
      if FFeed.CheckAccess <> lsOk then
      begin
        FRevoked := True;
        StopCapture;
      end;
      Exit(S);
    end;
    if S = lsOk then
      Result := lsOk;
  end;
  SweepConnections;
  if FSessionRecorder <> nil then
  begin
    S := FSessionRecorder.LastStatus;
    if S <> lsOk then
    begin
      ReportError(ckRecording, S, 'Session recording stopped: ' + StatusText(S), True);
      try
        StopSessionRecording;
      except
      end;
    end;
  end;
  if (Length(FPreviews) = 0) and (FRecorder = nil) then
    Exit;
  StepConsumers;
  // A branch might observe a revocation during its final access check.
  S := FFeed.CheckAccess;
  if S <> lsOk then
  begin
    ReportError(ckCapture, S, StatusText(S), False);
    FRevoked := S = lsDenied;
    StopCapture;
    Exit(S);
  end;
end;

end.
