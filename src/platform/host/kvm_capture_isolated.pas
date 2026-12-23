unit kvm_capture_isolated;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop.worker;

/// Private anonymous-pipe channel to a trusted local executable. View-only.
function CreateIsolatedCapture(const O: TLdCaptureOptions): ILdCapture;
/// Main loop of that executable; returns when the owner closes the pipe.
procedure RunIsolatedHelper(Factory: TLdDesktopServicesFactory);

implementation

uses
  {$IFDEF UNIX}
  BaseUnix,
  {$ENDIF}
  Classes,
  SysUtils,
  Math,
  Process,
  lazdesk.desktop,
  lazdesk.cursor;

// The channel carries one request at a time. The owner sends a TCommand and
// the helper answers with a TReply, followed for a successful OpSample by the
// displays, sources, damage areas, cursor and pixels it announces.

const
  IPCMagic = $4C444301;
  IPCSwitch = '--capture-ipc-v1';
  MaxBackend = 32;

  OpGuard = 1;
  OpSample = 2;
  OpRate = 3;
  OpSize = 4;

  // TReply.Flags
  FlagNewImage = 1;
  FlagMasked = 2;
  FlagCursorSampled = 4;
  FlagCursorKnown = 8;
  FlagCursorVisible = 16;
  FlagCursorPosition = 32;
  FlagDamageKnown = 64;

  InputCapabilities = [capKeyboard, capMouse, capClipboard];

  PipePollMs = 2;
  ExitPollMs = 5;
  ExitGraceMs = 150;
  KillGraceMs = 500;

type
  TCommand = packed record
    Magic: Cardinal;
    Op, A, B: LongInt;
  end;

  TReply = packed record
    Magic: Cardinal;
    Status: LongInt;
    Revision: QWord;
    Caps: TLdCapabilities;
    NameSize: Cardinal;
    Info: TLdFrameInfo;
    Bounds: TLdRect;
    Displays, Areas, PixelBytes, CursorBytes, Sources: Cardinal;
    SourceGeneration, NativeSequence, NativeTimeNs, PublishedAtMs: QWord;
    DamageBase: QWord;
    DamageKind, NativeDamageCount: LongInt;
    Flags: Byte;
    X, Y, W, H, HotX, HotY: Word;
    CursorRevision: Cardinal;
  end;

  TDisplayHeader = packed record
    Id: QWord;
    Bounds: TLdRect;
    W, H: LongInt;
    NameSize: Cardinal;
  end;

  // Owner side. A failure or a missed deadline ends the helper process.
  TIsolatedCapture = class(TInterfacedObject, ILdCapture, ILdCaptureSample, ILdDesktopGuard,
    ILdDesktopRevision, ILdDesktopGuardDiagnostics, ILdCaptureActivity, ILdCaptureSize,
    ILdCursorProvider)
  private
    FProcess: TProcess;
    FOptions: TLdCaptureOptions;
    FBackend, FDiagnostic: string;
    FCaps: TLdCapabilities;
    FRevision: QWord;
    FCursor: TLdCursor;
    FDeadline: QWord;
    function Cancelled: Boolean;
    function Fault(const Reason: string): TLdStatus;
    function Receive(var Buf; Count: SizeInt): Boolean;
    function ReceiveText(out Text: string; Size: Cardinal; Limit: Integer): Boolean;
    function ReceiveReply(out R: TReply): TLdStatus;
    function ReceiveLayout(const R: TReply; out Layout: TLdDisplayLayout): Boolean;
    function ReceiveSample(const R: TReply; out S: TLdCaptureSample): Boolean;
    function Command(Op, A, B: LongInt; out R: TReply): TLdStatus;
    procedure StartHelper;
    procedure WaitExit(TimeoutMs: Cardinal);
  public
    constructor Create(const Options: TLdCaptureOptions);
    destructor Destroy; override;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function GuardDiagnostic: string;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function SetActivity(FPS: Integer): TLdStatus;
    function SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
    procedure Close;
  end;

  // Helper side: owns the native services on the main thread of its process.
  TCaptureHelper = class
  private
    FInput, FOutput: THandleStream;
    FOptions: TLdCaptureOptions;
    FServices: TLdDesktopServices;
    FSource: TLdCaptureFeatures;
    function Allowed(Status: TLdStatus): Boolean;
    function Execute(const C: TCommand; out S: TLdCaptureSample): TLdStatus;
    function Sample(out S: TLdCaptureSample): TLdStatus;
    function Header(Status: TLdStatus): TReply;
    procedure SendStartup(Status: TLdStatus);
    procedure SendSample(const S: TLdCaptureSample);
  public
    constructor Create(Factory: TLdDesktopServicesFactory);
    destructor Destroy; override;
    procedure Run;
  end;

// The options cross the process boundary as positional arguments: WriteOptions
// and ReadOptions must list the same fields in the same order.
procedure WriteOptions(const O: TLdCaptureOptions; Args: TStrings);
begin
  Args.Add(IPCSwitch);
  Args.Add(O.Backend);
  Args.Add(IntToStr(O.Monitor));
  Args.Add(UIntToStr(O.ExpectedNativeID));
  Args.Add(IntToStr(O.FPS));
  Args.Add(IntToStr(O.MaxWidth));
  Args.Add(IntToStr(O.MaxHeight));
  Args.Add(IntToStr(O.Region.X));
  Args.Add(IntToStr(O.Region.Y));
  Args.Add(IntToStr(O.Region.W));
  Args.Add(IntToStr(O.Region.H));
  Args.Add(IntToStr(Ord(O.CursorMode)));
  Args.Add(IntToStr(Ord(O.SeparateCursor)));
  Args.Add(IntToStr(Ord(O.PortalMultiple)));
  Args.Add(IntToStr(Ord(O.AllowUnverifiedGuard)));
  Args.Add(IntToStr(Ord(O.DisableSessionGuard)));
  Args.Add(IntToStr(Ord(O.FastScaling)));
end;

function ReadOptions: TLdCaptureOptions;
var
  Index: Integer;

  function Text: string;
  begin
    Inc(Index);
    Result := ParamStr(Index);
  end;

  function Number(Low, High: Int64): Int64;
  begin
    if not TryStrToInt64(Text, Result) or (Result < Low) or (Result > High) then
      raise ELazDesk.Create('Invalid helper argument');
  end;

  function Flag: Boolean;
  begin
    Result := Number(0, 1) = 1;
  end;

begin
  Index := 0;
  if (ParamCount <> 17) or (Text <> IPCSwitch) then
    raise ELazDesk.Create('Private capture helper invocation required');
  Result := DefaultCaptureOptions;
  Result.Backend := Text;
  Result.Monitor := Number(0, LDMaxDisplays);
  if not TryStrToQWord(Text, Result.ExpectedNativeID) then
    raise ELazDesk.Create('Invalid display identity');
  Result.FPS := Number(1, 60);
  Result.MaxWidth := Number(0, LDMaxSide);
  Result.MaxHeight := Number(0, LDMaxSide);
  Result.Region.X := Number(0, LDMaxSide);
  Result.Region.Y := Number(0, LDMaxSide);
  Result.Region.W := Number(0, LDMaxSide);
  Result.Region.H := Number(0, LDMaxSide);
  Result.CursorMode := TLdNativeCursorMode(Number(0, Ord(High(TLdNativeCursorMode))));
  Result.SeparateCursor := Flag;
  Result.PortalMultiple := Flag;
  Result.AllowUnverifiedGuard := Flag;
  Result.DisableSessionGuard := Flag;
  Result.FastScaling := Flag;
  if not ValidCaptureOptions(Result) then
    raise ELazDesk.Create('Invalid capture helper configuration');
end;

{ TIsolatedCapture }

constructor TIsolatedCapture.Create(const Options: TLdCaptureOptions);
var
  R: TReply;
  Status: TLdStatus;
begin
  inherited Create;
  FOptions := Options;
  if not ValidCaptureOptions(FOptions) or FOptions.AllowInput then
    raise ELazDesk.Create('Invalid isolated capture configuration');
  if FOptions.StartupTimeoutMs = 0 then
    FOptions.StartupTimeoutMs := DefaultCaptureOptions.StartupTimeoutMs;
  if FOptions.OperationTimeoutMs = 0 then
    FOptions.OperationTimeoutMs := DefaultCaptureOptions.OperationTimeoutMs;
  if Cancelled then
    raise ELazDesk.Create('Capture revoked before helper startup');
  StartHelper;
  try
    FDeadline := GetTickCount64 + FOptions.StartupTimeoutMs;
    Status := ReceiveReply(R);
    if not (Status in [lsOk, lsUnsupported]) or (FProcess = nil) or not (capCapture in FCaps) then
      raise ELazDesk.Create('Capture helper did not authorize source');
    if not ReceiveText(FBackend, R.NameSize, MaxBackend) then
      raise ELazDesk.Create('Invalid helper startup reply');
  except
    Close;
    raise;
  end;
end;

destructor TIsolatedCapture.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TIsolatedCapture.StartHelper;
var
  Exe: string;
  {$IFDEF UNIX}
  Mask: TSigSet;
  {$ENDIF}
begin
  Exe := ExtractFilePath(ExpandFileName(ParamStr(0))) + 'LazDeskCaptureHelper';
  {$IFDEF WINDOWS}
  Exe := Exe + '.exe';
  {$ENDIF}
  if not FileExists(Exe) then
    raise ELazDesk.Create('Trusted LazDeskCaptureHelper not installed beside application');
  {$IFDEF UNIX}
  // A peer may die between Running and write; block SIGPIPE on THIS owner
  // thread for its lifetime, so EPIPE is an error rather than process death.
  fpSigEmptySet(Mask);
  fpSigAddSet(Mask, SIGPIPE);
  if fpSigProcMask(SIG_BLOCK, @Mask, nil) <> 0 then
    raise ELazDesk.Create('Cannot protect helper pipe');
  {$ENDIF}
  FProcess := TProcess.Create(nil);
  try
    FProcess.Executable := Exe;
    FProcess.Options := [poUsePipes, poNoConsole];
    WriteOptions(FOptions, FProcess.Parameters);
    FProcess.Execute;
  except
    FreeAndNil(FProcess);
    raise;
  end;
end;

procedure TIsolatedCapture.WaitExit(TimeoutMs: Cardinal);
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + TimeoutMs;
  while FProcess.Running and (GetTickCount64 < Limit) do
    Sleep(ExitPollMs);
end;

procedure TIsolatedCapture.Close;
begin
  FCaps := [];
  FCursor := Default(TLdCursor);
  if FProcess = nil then
    Exit;
  try
    // Close stdin to allow ordinary cleanup. A stuck OS call must not keep
    // the host waiting; terminate only this dedicated capture process.
    if FProcess.Input <> nil then
      FProcess.CloseInput;
    WaitExit(ExitGraceMs);
    if FProcess.Running then
    begin
      {$IFDEF UNIX}
      fpKill(FProcess.ProcessID, SIGKILL);
      {$ELSE}
      FProcess.Terminate(1);
      {$ENDIF}
      WaitExit(KillGraceMs);
    end;
  finally
    FreeAndNil(FProcess);
  end;
end;

function TIsolatedCapture.Cancelled: Boolean;
var
  Reason: string;
begin
  Result := (FOptions.Revocation <> nil) and FOptions.Revocation.Revoked(Reason);
end;

// The channel cannot be resynchronized: any error closes it for good.
function TIsolatedCapture.Fault(const Reason: string): TLdStatus;
begin
  FDiagnostic := Reason;
  if Cancelled then
    Result := lsDenied
  else
    Result := lsFailed;
  Close;
end;

function TIsolatedCapture.Receive(var Buf; Count: SizeInt): Boolean;
var
  N, Want: LongInt;
  Done: SizeInt;
  Discard: array[0..1023] of Byte;
begin
  Result := False;
  if (Count < 0) or (FProcess = nil) then
    Exit;
  Done := 0;
  while Done < Count do
  begin
    if Cancelled or (GetTickCount64 >= FDeadline) then
      Exit;
    // Keep diagnostics from blocking the child; never mix them with frame bytes.
    N := Min(Int64(FProcess.Stderr.NumBytesAvailable), Int64(SizeOf(Discard)));
    if N > 0 then
      FProcess.Stderr.Read(Discard, N);
    Want := Min(Int64(FProcess.Output.NumBytesAvailable), Int64(Count - Done));
    if Want > 0 then
    begin
      N := FProcess.Output.Read((PByte(@Buf) + Done)^, Want);
      if N <= 0 then
        Exit;
      Inc(Done, N);
    end
    else
    begin
      if not FProcess.Running then
        Exit;
      Sleep(PipePollMs);
    end;
  end;
  Result := not Cancelled;
end;

function TIsolatedCapture.ReceiveText(out Text: string; Size: Cardinal; Limit: Integer): Boolean;
begin
  Text := '';
  if (Size < 1) or (Size > Cardinal(Limit)) then
    Exit(False);
  SetLength(Text, Size);
  Result := Receive(Text[1], Size);
end;

function TIsolatedCapture.ReceiveReply(out R: TReply): TLdStatus;
begin
  R := Default(TReply);
  if not Receive(R, SizeOf(R)) then
    Exit(Fault('Capture helper deadline, revocation or pipe closed'));
  if (R.Magic <> IPCMagic) or (R.Status < Ord(Low(TLdStatus))) or
    (R.Status > Ord(High(TLdStatus))) or (R.NameSize > MaxBackend) or
    (R.Caps * InputCapabilities <> []) or (R.Revision < FRevision) then
    Exit(Fault('Invalid capture helper response'));
  FCaps := R.Caps;
  FRevision := R.Revision;
  Result := TLdStatus(R.Status);
  if Result in [lsDenied, lsClosed] then
    Close;
end;

function TIsolatedCapture.Command(Op, A, B: LongInt; out R: TReply): TLdStatus;
var
  C: TCommand;
begin
  R := Default(TReply);
  if FProcess = nil then
    Exit(lsClosed);
  if Cancelled then
    Exit(Fault('Desktop access revoked'));
  FDeadline := GetTickCount64 + FOptions.OperationTimeoutMs;
  C.Magic := IPCMagic;
  C.Op := Op;
  C.A := A;
  C.B := B;
  // Only one tiny request in flight (smaller than the pipe capacity).
  try
    if not FProcess.Running then
      Exit(Fault('Capture helper exited'));
    FProcess.Input.WriteBuffer(C, SizeOf(C));
    Result := ReceiveReply(R);
    if (FProcess <> nil) and (R.NameSize <> 0) then
      Exit(Fault('Unexpected helper payload'));
  except
    Result := Fault('Capture helper pipe error');
  end;
end;

function TIsolatedCapture.ReceiveLayout(const R: TReply; out Layout: TLdDisplayLayout): Boolean;
var
  I: Integer;
  D: TDisplayHeader;
begin
  Layout := SurfaceLayout(R.Info.Width, R.Info.Height);
  Layout.Bounds := R.Bounds;
  SetLength(Layout.Items, R.Displays);
  for I := 0 to High(Layout.Items) do
  begin
    if not Receive(D, SizeOf(D)) or
      not ReceiveText(Layout.Items[I].Name, D.NameSize, LDMaxDisplayName) then
      Exit(False);
    Layout.Items[I].Id := D.Id;
    Layout.Items[I].Bounds := D.Bounds;
    Layout.Items[I].PixelWidth := D.W;
    Layout.Items[I].PixelHeight := D.H;
  end;
  Result := ValidDisplayLayout(Layout);
end;

// Every size is bounded before the matching allocation.
function TIsolatedCapture.ReceiveSample(const R: TReply; out S: TLdCaptureSample): Boolean;
begin
  S := Default(TLdCaptureSample);
  Result := False;
  if (R.Info.Width < 1) or (R.Info.Width > LDMaxSide) or (R.Info.Height < 1) or
    (R.Info.Height > LDMaxSide) or (Int64(R.Info.Width) * R.Info.Height > LDMaxPixels) or
    not (R.Info.Format in [pfRGB24, pfBGR24, pfBGRX32, pfBGRA32]) or
    (R.Info.Stride <> R.Info.Width * BytesPerPixel(R.Info.Format)) or
    (R.PixelBytes <> QWord(R.Info.Stride) * R.Info.Height) or
    (R.Displays > LDMaxDisplays) or (R.Sources > LDMaxDisplays) or (R.Areas > LDMaxPatches) or
    (R.CursorBytes > LDMaxCursorSide * LDMaxCursorSide * 4) or
    (R.DamageKind < Ord(Low(TLdDamageKind))) or (R.DamageKind > Ord(High(TLdDamageKind))) then
    Exit;
  S.Frame.Info := R.Info;
  if not ReceiveLayout(R, S.Layout) then
    Exit;
  SetLength(S.Sources, R.Sources);
  if (R.Sources > 0) and
    not Receive(S.Sources[0], R.Sources * SizeOf(TLdCaptureSourceMetrics)) then
    Exit;
  S.NativeDamageKnown := (R.Flags and FlagDamageKnown) <> 0;
  S.NativeDamageCount := R.NativeDamageCount;
  S.Damage.Kind := TLdDamageKind(R.DamageKind);
  S.Damage.BaseSequence := R.DamageBase;
  SetLength(S.Damage.Areas, R.Areas);
  if (R.Areas > 0) and not Receive(S.Damage.Areas[0], R.Areas * SizeOf(TLdRect)) then
    Exit;
  if not ValidDamage(S.Damage, S.Frame.Info) then
    Exit;
  S.DesktopRevision := R.Revision;
  S.SourceGeneration := R.SourceGeneration;
  S.NativeSequence := R.NativeSequence;
  S.NativeTimeNs := R.NativeTimeNs;
  S.PublishedAtMs := R.PublishedAtMs;
  S.NewNativeImage := (R.Flags and FlagNewImage) <> 0;
  S.ProtectedMasked := (R.Flags and FlagMasked) <> 0;
  S.CursorSampled := (R.Flags and FlagCursorSampled) <> 0;
  S.Cursor.VisibilityKnown := (R.Flags and FlagCursorKnown) <> 0;
  S.Cursor.Visible := (R.Flags and FlagCursorVisible) <> 0;
  S.Cursor.PositionKnown := (R.Flags and FlagCursorPosition) <> 0;
  S.Cursor.X := R.X;
  S.Cursor.Y := R.Y;
  S.Cursor.Width := R.W;
  S.Cursor.Height := R.H;
  S.Cursor.HotX := R.HotX;
  S.Cursor.HotY := R.HotY;
  S.Cursor.ShapeRevision := R.CursorRevision;
  SetLength(S.Cursor.PremultipliedBGRA, R.CursorBytes);
  if (R.CursorBytes > 0) and not Receive(S.Cursor.PremultipliedBGRA[1], R.CursorBytes) then
    Exit;
  if not ValidCursor(S.Cursor) then
    Exit;
  SetLength(S.Frame.Pixels, R.PixelBytes);
  if not Receive(S.Frame.Pixels[1], R.PixelBytes) then
    Exit;
  Result := ValidCaptureSample(S) and not Cancelled;
end;

function TIsolatedCapture.NextSample(out Sample: TLdCaptureSample): TLdStatus;
var
  R: TReply;
begin
  Sample := Default(TLdCaptureSample);
  FCursor := Default(TLdCursor);
  Result := Command(OpSample, 0, 0, R);
  if Result <> lsOk then
    Exit;
  try
    if not ReceiveSample(R, Sample) then
      Result := Fault('Invalid or incomplete helper sample');
  except
    Result := Fault('Capture IPC error');
  end;
  if Result = lsOk then
    FCursor := Sample.Cursor
  else
    Sample := Default(TLdCaptureSample);
end;

function TIsolatedCapture.Next(out Frame: TLdFrame): TLdStatus;
var
  Sample: TLdCaptureSample;
begin
  Result := NextSample(Sample);
  Frame := Sample.Frame;
end;

function TIsolatedCapture.CheckAccess: TLdStatus;
var
  R: TReply;
begin
  Result := Command(OpGuard, 0, 0, R);
end;

function TIsolatedCapture.SetActivity(FPS: Integer): TLdStatus;
var
  R: TReply;
begin
  FCursor := Default(TLdCursor);
  Result := Command(OpRate, FPS, 0, R);
end;

function TIsolatedCapture.SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
var
  R: TReply;
begin
  FCursor := Default(TLdCursor);
  Result := Command(OpSize, MaxWidth, MaxHeight, R);
end;

function TIsolatedCapture.ReadCursor(out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  Result := CheckAccess;
  if Result = lsOk then
    Cursor := FCursor;
end;

function TIsolatedCapture.Backend: string;
begin
  Result := FBackend;
end;

function TIsolatedCapture.Capabilities: TLdCapabilities;
begin
  Result := FCaps;
end;

function TIsolatedCapture.Revision: QWord;
begin
  Result := FRevision;
end;

function TIsolatedCapture.GuardDiagnostic: string;
begin
  Result := FDiagnostic;
end;

{ TCaptureHelper }

constructor TCaptureHelper.Create(Factory: TLdDesktopServicesFactory);
begin
  inherited Create;
  if not Assigned(Factory) then
    raise ELazDesk.Create('Private capture helper invocation required');
  FOptions := ReadOptions;
  FInput := THandleStream.Create(TTextRec(Input).Handle);
  FOutput := THandleStream.Create(TTextRec(Output).Handle);
  Factory(FOptions, False, FServices);
  FSource := QueryCaptureFeatures(FServices.Capture);
  if (FSource.Guard = nil) or (FSource.Revision = nil) then
    raise ELazDesk.Create('Missing native guard');
end;

destructor TCaptureHelper.Destroy;
begin
  FSource := Default(TLdCaptureFeatures);
  FServices.Cursor := nil;
  if FServices.Capture <> nil then
    FServices.Capture.Close;
  FServices := Default(TLdDesktopServices);
  FOutput.Free;
  FInput.Free;
  inherited Destroy;
end;

function TCaptureHelper.Allowed(Status: TLdStatus): Boolean;
begin
  Result := (Status = lsOk) or ((Status = lsUnsupported) and FOptions.AllowUnverifiedGuard);
end;

function TCaptureHelper.Header(Status: TLdStatus): TReply;
begin
  Result := Default(TReply);
  Result.Magic := IPCMagic;
  Result.Status := Ord(Status);
  Result.Caps := FServices.Capture.Capabilities - InputCapabilities;
  Result.Revision := FSource.Revision.Revision;
end;

procedure TCaptureHelper.SendStartup(Status: TLdStatus);
var
  R: TReply;
  Name: string;
begin
  R := Header(Status);
  Name := FServices.Capture.Backend;
  R.NameSize := Length(Name);
  if (R.NameSize < 1) or (R.NameSize > MaxBackend) then
    raise ELazDesk.Create('Invalid backend');
  FOutput.WriteBuffer(R, SizeOf(R));
  FOutput.WriteBuffer(Name[1], R.NameSize);
end;

procedure TCaptureHelper.SendSample(const S: TLdCaptureSample);
var
  R: TReply;
  D: TDisplayHeader;
  I: Integer;

  procedure Flag(Value: Boolean; Bit: Byte);
  begin
    if Value then
      R.Flags := R.Flags or Bit;
  end;

begin
  R := Header(lsOk);
  R.Info := S.Frame.Info;
  R.Bounds := S.Layout.Bounds;
  R.Displays := Length(S.Layout.Items);
  R.Sources := Length(S.Sources);
  R.Areas := Length(S.Damage.Areas);
  R.PixelBytes := Length(S.Frame.Pixels);
  R.CursorBytes := Length(S.Cursor.PremultipliedBGRA);
  R.DamageKind := Ord(S.Damage.Kind);
  R.DamageBase := S.Damage.BaseSequence;
  R.NativeDamageCount := S.NativeDamageCount;
  R.SourceGeneration := S.SourceGeneration;
  R.NativeSequence := S.NativeSequence;
  R.NativeTimeNs := S.NativeTimeNs;
  R.PublishedAtMs := S.PublishedAtMs;
  Flag(S.NewNativeImage, FlagNewImage);
  Flag(S.ProtectedMasked, FlagMasked);
  Flag(S.CursorSampled, FlagCursorSampled);
  Flag(S.Cursor.VisibilityKnown, FlagCursorKnown);
  Flag(S.Cursor.Visible, FlagCursorVisible);
  Flag(S.Cursor.PositionKnown, FlagCursorPosition);
  Flag(S.NativeDamageKnown, FlagDamageKnown);
  R.X := S.Cursor.X;
  R.Y := S.Cursor.Y;
  R.W := S.Cursor.Width;
  R.H := S.Cursor.Height;
  R.HotX := S.Cursor.HotX;
  R.HotY := S.Cursor.HotY;
  R.CursorRevision := S.Cursor.ShapeRevision;
  FOutput.WriteBuffer(R, SizeOf(R));
  for I := 0 to High(S.Layout.Items) do
  begin
    D.Id := S.Layout.Items[I].Id;
    D.Bounds := S.Layout.Items[I].Bounds;
    D.W := S.Layout.Items[I].PixelWidth;
    D.H := S.Layout.Items[I].PixelHeight;
    D.NameSize := Length(S.Layout.Items[I].Name);
    FOutput.WriteBuffer(D, SizeOf(D));
    FOutput.WriteBuffer(S.Layout.Items[I].Name[1], D.NameSize);
  end;
  if R.Sources > 0 then
    FOutput.WriteBuffer(S.Sources[0], R.Sources * SizeOf(TLdCaptureSourceMetrics));
  if R.Areas > 0 then
    FOutput.WriteBuffer(S.Damage.Areas[0], R.Areas * SizeOf(TLdRect));
  if R.CursorBytes > 0 then
    FOutput.WriteBuffer(S.Cursor.PremultipliedBGRA[1], R.CursorBytes);
  FOutput.WriteBuffer(S.Frame.Pixels[1], R.PixelBytes);
end;

function TCaptureHelper.Sample(out S: TLdCaptureSample): TLdStatus;
begin
  Result := AcquireSample(FSource, S, FOptions.AllowUnverifiedGuard);
  if (Result <> lsOk) or not FOptions.SeparateCursor or S.CursorSampled or
    (FServices.Cursor = nil) or (capCursorEmbedded in FServices.Capture.Capabilities) then
    Exit;
  S.CursorSampled := True;
  if FServices.Cursor.ReadCursor(S.Cursor) <> lsOk then
    S.Cursor := Default(TLdCursor);
  // The cursor was read after the decision taken by AcquireSample.
  if not DesktopAccessAllowed(FSource.Guard, FOptions.AllowUnverifiedGuard) or
    (FSource.Revision.Revision <> S.DesktopRevision) then
    Result := lsAgain;
end;

function TCaptureHelper.Execute(const C: TCommand; out S: TLdCaptureSample): TLdStatus;
begin
  S := Default(TLdCaptureSample);
  Result := FSource.Guard.CheckAccess;
  if not Allowed(Result) then
    Exit;
  case C.Op of
    OpGuard: ;
    OpSample:
      Result := Sample(S);
    OpRate:
      if FSource.Activity <> nil then
        Result := FSource.Activity.SetActivity(C.A)
      else
        Result := lsUnsupported;
    OpSize:
      if FSource.Size <> nil then
        Result := FSource.Size.SetCaptureSize(C.A, C.B)
      else
        Result := lsUnsupported;
  end;
end;

procedure TCaptureHelper.Run;
var
  C: TCommand;
  R: TReply;
  S: TLdCaptureSample;
  Status: TLdStatus;
begin
  Status := FSource.Guard.CheckAccess;
  SendStartup(Status);
  if not Allowed(Status) then
    Exit;
  repeat
    try
      FInput.ReadBuffer(C, SizeOf(C));
    except
      on EReadError do
        Exit;  // the owner closed the channel
    end;
    if (C.Magic <> IPCMagic) or (C.Op < OpGuard) or (C.Op > OpSize) then
      Exit;
    Status := Execute(C, S);
    if (C.Op = OpSample) and (Status = lsOk) then
      SendSample(S)
    else
    begin
      R := Header(Status);
      FOutput.WriteBuffer(R, SizeOf(R));
    end;
  until Status in [lsDenied, lsClosed];
end;

function CreateIsolatedCapture(const O: TLdCaptureOptions): ILdCapture;
begin
  Result := TIsolatedCapture.Create(O);
end;

procedure RunIsolatedHelper(Factory: TLdDesktopServicesFactory);
var
  Helper: TCaptureHelper;
begin
  Helper := TCaptureHelper.Create(Factory);
  try
    Helper.Run;
  finally
    Helper.Free;
  end;
end;

end.
