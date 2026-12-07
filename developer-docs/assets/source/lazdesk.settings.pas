unit lazdesk.settings;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.selection,
  lazdesk.session.types,
  lazdesk.desktop,
  lazdesk.transport,
  lazdesk.recording,
  lazdesk.recording.session,
  lazdesk.security;

type
  /// Predefined economy, balanced and fluid resource/cadence presets.
  TLdPerformanceProfile = (ppEconomy, ppBalanced, ppFluid);

  /// Initial SDK source, selection, stream, worker and resource configuration.
  TLdSharingOptions = record
    Capture: TLdCaptureOptions;
    Selection, Preview: TLdShareOptions;
    Stream: TLdStreamOptions;
    Codec: TLdCodec;
    CaptureMaxFPS, PreviewMaxFPS, MaxPeers: Integer;
    TileSize: Integer;  // zero uses the default 256; otherwise 64..1024
    AsyncEncoding, SharedControl, AllowUnverified, AllowUnprotected: Boolean;
    // Optional shared budget for retained feed buffers; also pass the same
    // interface to OpenDirect, recording queues and explicit surface storage.
    ResourceBudget: ILdQueueBudget;
  end;

  /// Only these fields may be changed as one live owner-thread transaction.
  // Source, codec, worker mode, trust and native permissions require reopening.
  TLdLiveSharingOptions = record
    Selection: TLdShareOptions;
    Stream: TLdStreamOptions;
    CaptureMaxFPS, MaxPeers: Integer;
  end;

  /// Result of opening and optionally testing a capture backend.
  TLdCaptureProbe = record
    Status: TLdStatus;
    Backend, Diagnostic: string;
    Capabilities: TLdCapabilities;
    GuardPresent, FrameTested: Boolean;
    FrameStatus: TLdStatus;
    Access: TLdDesktopAccessInfo;
  end;

  /// Result of probing a codec using a synthetic encode/decode round trip.
  TLdCodecProbe = record
    Status: TLdStatus;
    Diagnostic: string;
    Codec: TLdCodec;
    EncodedBytes: Integer;
  end;

  /// Initial viewer codec, requested permissions, transport and presentation options.
  TLdViewerOptions = record
    Codec: TLdCodec;
    Requested: TLdPermissions;
    StartControl, AllowUnprotected, AsyncDecoding: Boolean;
    PresentMaxFPS: Integer;  // zero = present during Poll; positive = deferred
  end;

  /// Viewer connection lifecycle, including transport establishment and authentication.
  TLdViewerState = (vsDisconnected, vsConnecting, vsAuthenticating, vsConnected);

  /// Result of an admission attempt and the peer ID assigned on success.
  TLdAdmissionInfo = record
    ID, PeerID: QWord;
    Status: TLdStatus;  // lsAgain pending; lsOk admitted, NOT authenticated
    Diagnostic: string;
  end;

  /// Recording codec, quality, tracks, differential/async mode and queue bounds.
  TLdRecordingOptions = record
    Codec: TLdCodec;
    Quality: Integer;
    Tracks: TLdRecordTracks;  // opt in; may contain sensitive input
    Differential, Async, ReuseNetworkFull: Boolean;
    MaxJobs: Integer;
    MaxBytes: Int64;
  end;

  /// High-level lifecycle of an authorized capture/sharing context.
  TLdSharingState = (shReady, shSharing, shPaused, shRevoked, shClosed);

  /// Inventory of registered capture backends and codecs, not runtime availability.
  TLdRuntimeCapabilities = record
    RegisteredCaptures: TLdCaptureBackendNames;
    RegisteredCodecs: set of TLdCodec;
  end;

  /// SDK component associated with a diagnostic.
  TLdComponentKind = (ckNone, ckCapture, ckPreview, ckSession, ckTransport, ckRecording, ckClipboard);

  /// Structured operation error with component, status, recoverability and diagnostic text.
  TLdErrorInfo = record
    Component: TLdComponentKind;
    Status: TLdStatus;
    Recoverable: Boolean;
    PeerID: QWord;
    Message: string;
  end;

/// Return the currently registered capture names and codec identifiers.
function RegisteredRuntimeCapabilities: TLdRuntimeCapabilities;
/// Explicit active probes. Capture may request OS consent and cannot run while
// another process-exclusive backend is open. No pixels are returned.
function ProbeCapture(const Options: TLdCaptureOptions; TestFrame: Boolean = False): TLdCaptureProbe;
/// Attempt a small encode/decode round trip with the requested codec and quality.
function ProbeCodec(Codec: TLdCodec; Quality: Integer = 80): TLdCodecProbe;
/// Construct SDK sharing settings for the requested resource profile.
function DefaultSharingOptions(Profile: TLdPerformanceProfile = ppBalanced): TLdSharingOptions;
/// Construct default viewer settings.
function DefaultViewerOptions: TLdViewerOptions;
/// Validate initial sharing option ranges and supported combinations.
function ValidateSharingOptions(const Value: TLdSharingOptions): TLdStatus;
/// Validate viewer codec, permissions and presentation cadence.
function ValidateViewerOptions(const Value: TLdViewerOptions): TLdStatus;
/// Construct default recording settings with optional tracks disabled.
function DefaultRecordingOptions: TLdRecordingOptions;
/// Validate recording settings and asynchronous queue bounds.
function ValidateRecordingOptions(const Value: TLdRecordingOptions): TLdStatus;
/// FileName must be a new host-controlled path. A failure can leave an
// incomplete file. The caller must not publish that file as a valid recording.
function CreateSdkRecorder(const FileName: string; const Options: TLdRecordingOptions;
  const Protector: ILdProtector = nil; const FileContext: RawByteString = '';
  const Budget: ILdQueueBudget = nil): ILdSessionRecorder;

implementation

uses
  SysUtils,
  lazdesk.codec;

function RegisteredRuntimeCapabilities: TLdRuntimeCapabilities;
var
  C: TLdCodec;
begin
  Result := Default(TLdRuntimeCapabilities);
  Result.RegisteredCaptures := RegisteredCaptureBackends;
  for C := Low(TLdCodec) to High(TLdCodec) do
    if CodecAvailable(C) then
      Include(Result.RegisteredCodecs, C);
end;

function ProbeCapture(const Options: TLdCaptureOptions; TestFrame: Boolean): TLdCaptureProbe;
var
  Source: ILdCapture;
  Guard: ILdDesktopGuard;
  Sample: TLdCaptureSample;
begin
  Result := Default(TLdCaptureProbe);
  Result.Status := lsFailed;
  Result.Backend := Options.Backend;
  try
    try
      Source := CreateCapture(Options);
      Result.Backend := Source.Backend;
      Result.Capabilities := Source.Capabilities;
      Result.GuardPresent := Supports(Source, ILdDesktopGuard, Guard);
      Result.Access := QueryDesktopAccess(Guard);
      Result.Status := Result.Access.Status;
      Result.Diagnostic := Result.Access.Diagnostic;
      if not Result.GuardPresent then
        Result.Diagnostic := 'No native guard (synthetic or host-owned source)';
      if TestFrame and (Result.Status = lsOk) then
      begin
        Result.FrameTested := True;
        Result.FrameStatus := AcquireSample(Source, Sample);
        Result.Status := Result.FrameStatus;
        if Result.Status <> lsOk then
          Result.Diagnostic := 'First sample: ' + StatusText(Result.Status);
        Sample := Default(TLdCaptureSample);
      end;
    finally
      Guard := nil;
      if Source <> nil then
        Source.Close;
      Source := nil;
    end;
  except
    on E: Exception do
    begin
      Result.Status := lsFailed;
      Result.Diagnostic := E.ClassName + ': ' + E.Message;
    end;
  end;
end;

function ProbeCodec(Codec: TLdCodec; Quality: Integer): TLdCodecProbe;
var
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  F, Decoded: TLdFrame;
  E: TLdEncoded;
begin
  Result := Default(TLdCodecProbe);
  Result.Codec := Codec;
  Result.Status := lsUnsupported;
  if not CodecAvailable(Codec) then
  begin
    Result.Diagnostic := 'Codec not registered';
    Exit;
  end;
  try
    Encoder := CreateEncoder(Codec, Quality);
    Decoder := CreateDecoder(Codec);
    F := NewFrame(64, 64, pfRGB24, 1, 1);
    Result.Status := Encoder.Encode(F, E);
    if Result.Status = lsOk then
    begin
      Result.EncodedBytes := Length(E.Data);
      Result.Status := Decoder.Decode(E, Decoded);
      if (Result.Status = lsOk) and (not ValidFrame(Decoded) or
        (Decoded.Info.Width <> F.Info.Width) or (Decoded.Info.Height <> F.Info.Height)) then
        Result.Status := lsInvalid;
    end;
    Result.Diagnostic := StatusText(Result.Status);
  except
    on X: Exception do
    begin
      Result.Status := lsFailed;
      Result.Diagnostic := X.ClassName + ': ' + X.Message;
    end;
  end;
end;

function DefaultSharingOptions(Profile: TLdPerformanceProfile): TLdSharingOptions;
begin
  Result := Default(TLdSharingOptions);
  Result.Capture := DefaultCaptureOptions;
  Result.Codec := lcJpeg;
  Result.AsyncEncoding := True;
  Result.Stream.EnableDamage := True;
  Result.Stream.EnableTileCache := True;
  Result.MaxPeers := 8;
  Result.TileSize := 256;
  case Profile of
    ppEconomy:
    begin
      Result.Stream.FPS := 5;
      Result.Stream.Quality := 65;
      Result.Selection.MaxWidth := 1280;
      Result.Selection.MaxHeight := 720;
      Result.PreviewMaxFPS := 3;
    end;
    ppBalanced:
    begin
      Result.Stream.FPS := 15;
      Result.Stream.Quality := 80;
      Result.Selection.MaxWidth := 1920;
      Result.Selection.MaxHeight := 1080;
      Result.PreviewMaxFPS := 10;
    end;
    ppFluid:
    begin
      Result.Stream.FPS := 30;
      Result.Stream.Quality := 85;
      Result.Selection.MaxWidth := 2560;
      Result.Selection.MaxHeight := 1440;
      Result.PreviewMaxFPS := 15;
    end;
  end;
  Result.Preview.MaxWidth := 640;
  Result.Preview.MaxHeight := 360;
  Result.CaptureMaxFPS := Result.Stream.FPS;
  Result.Capture.FPS := Result.CaptureMaxFPS;
end;

function DefaultViewerOptions: TLdViewerOptions;
begin
  Result := Default(TLdViewerOptions);
  Result.Codec := lcJpeg;
  Result.Requested := [lpView];
  Result.AsyncDecoding := True;
  Result.PresentMaxFPS := 30;
end;

function ValidateSharingOptions(const Value: TLdSharingOptions): TLdStatus;
begin
  if not ValidShareOptions(Value.Selection) or not ValidShareOptions(Value.Preview) or
    (Value.Capture.Backend = '') or (Value.Capture.FPS < 1) or (Value.Capture.FPS > 60) or
    (Value.CaptureMaxFPS < 1) or (Value.CaptureMaxFPS > 60) or
    (Value.PreviewMaxFPS < 1) or (Value.PreviewMaxFPS > 60) or
    (Value.Stream.FPS < 1) or (Value.Stream.FPS > 60) or
    (Value.MaxPeers < 1) or (Value.MaxPeers > LDMaxPeers) or
    (Value.Stream.Quality < 0) or (Value.Stream.Quality > 100) or
    (Value.Selection.MaxWidth < 0) or (Value.Selection.MaxWidth > LDMaxSide) or
    (Value.Selection.MaxHeight < 0) or (Value.Selection.MaxHeight > LDMaxSide) or
    (Value.Preview.MaxWidth < 0) or (Value.Preview.MaxWidth > LDMaxSide) or
    (Value.Preview.MaxHeight < 0) or (Value.Preview.MaxHeight > LDMaxSide) then
      Exit(lsInvalid);
  if (Value.TileSize <> 0) and ((Value.TileSize < 64) or (Value.TileSize > 1024)) then
    Exit(lsInvalid);
  if Value.Stream.EnableTileCache and (not Value.AsyncEncoding or not Value.Stream.EnableDamage) then
    Exit(lsInvalid);
  if (Value.Codec = lcH264) and (Value.AsyncEncoding or Value.Stream.EnableDamage) then
    Exit(lsUnsupported);
  if (Value.Codec in [lcRaw, lcRle, lcH264]) and (Value.Stream.Quality <> 0) then
    Exit(lsUnsupported);
  if Value.SharedControl and not Value.Capture.AllowInput then
    Exit(lsInvalid);
  Result := lsOk;
end;

function ValidateViewerOptions(const Value: TLdViewerOptions): TLdStatus;
begin
  if not (lpView in Value.Requested) or (Value.PresentMaxFPS < 0) or
    (Value.PresentMaxFPS > 60) then
      Exit(lsInvalid);
  if (Value.Codec = lcH264) and Value.AsyncDecoding then
    Exit(lsUnsupported);
  Result := lsOk;
end;

function DefaultRecordingOptions: TLdRecordingOptions;
begin
  Result := Default(TLdRecordingOptions);
  Result.Codec := lcJpeg;
  Result.Quality := 80;
  Result.Differential := True;
  Result.Async := True;
  Result.MaxJobs := 256;
  Result.MaxBytes := 128 * 1024 * 1024;
end;

function ValidateRecordingOptions(const Value: TLdRecordingOptions): TLdStatus;
begin
  if Value.Codec = lcH264 then
    Exit(lsUnsupported);
  if (Value.Quality < 0) or (Value.Quality > 100) or
    ((Value.Codec in [lcRaw, lcRle]) and (Value.Quality <> 0)) then
      Exit(lsInvalid);
  if Value.Async and ((Value.MaxJobs < 1) or (Value.MaxJobs > 4096) or
    ((Value.MaxBytes < 1) or (Value.MaxBytes > Int64(1024) * 1024 * 1024))) then Exit(lsInvalid);
  Result := lsOk;
end;

function CreateSdkRecorder(const FileName: string; const Options: TLdRecordingOptions;
  const Protector: ILdProtector; const FileContext: RawByteString;
  const Budget: ILdQueueBudget): ILdSessionRecorder;
var
  Writer: ILdSessionRecordingWriter;
  Encoder: ILdEncoder;
begin
  Require(ValidateRecordingOptions(Options), 'Recording options');
  if (FileName = '') or FileExists(FileName) or DirectoryExists(FileName) then
    raise ELazDesk.Create('Recording requires a new file');
  Encoder := CreateEncoder(Options.Codec, Options.Quality);
  Writer := CreateSessionRecordingWriter(FileName, Options.Tracks, Protector, FileContext);
  if Options.Async then
    Result := CreateAsyncSessionRecorder(Writer, Encoder, Options.Tracks,
      Options.Differential, Options.MaxJobs, Options.MaxBytes, Options.ReuseNetworkFull, Budget)
  else
    Result := CreateSessionRecorder(Writer, Encoder, Options.Tracks,
    Options.Differential, Options.ReuseNetworkFull);
end;

end.
