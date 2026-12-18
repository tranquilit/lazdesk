unit lazdesk.capture;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.cursor,
  lazdesk.desktop;

type
  /// Portable capture interface providing frames and backend information.
  ILdCapture = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A11}']
    /// Acquire the next frame, returning a status rather than assuming a frame is available.
    function Next(out Frame: TLdFrame): TLdStatus;
    /// Return the capture backend identifier.
    function Backend: string;
    /// Return the capture backend's advertised features.
    function Capabilities: TLdCapabilities;
    /// Stop acquisition and release capture resources.
    procedure Close;
  end;

  /// An immutable frame and its authorized geometry from one acquisition.
  TLdCaptureSample = record
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    DesktopRevision, ShareRevision: QWord;
    SourceGeneration: QWord;
    Damage: TLdFrameDamage;
    /// Optional cursor sampled on the capture thread, avoiding a synchronous RPC.
    CursorSampled: Boolean;
    Cursor: TLdCursor;
  end;

  /// Application-selected surface revision, independent of OS authorization.
  ILdShareRevision = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22706}']
    /// Return the current application-selected surface revision.
    function ShareRevision: QWord;
  end;

  /// Optional sample-aware capture contract carrying geometry, revisions and damage.
  ILdCaptureSample = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22701}']
    /// Acquire a frame together with its associated layout and revision metadata.
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
  end;

  /// Optional last-acquisition metadata, owner thread, valid only for Info.
  ILdCaptureDamage = interface
    ['{9DF42AB8-7A31-4DBB-9B9B-45F1742A2A11}']
    /// Return damage metadata for the exact supplied frame information, if available.
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
  end;

  /// Optional request-driven capture: lsAgain while a worker owns a request.
  // An owner scheduler may poll earlier instead of waiting a full frame period.
  ILdCapturePending = interface
    ['{678C1861-9CEE-40DC-8291-91671C59D6C2}']
    /// Report whether a request remains outstanding in the capture implementation.
    function Pending: Boolean;
  end;

  /// Demand-driven continuous acquisition. The native worker owns cadence
  // and a one-sample mailbox; zero stops and discards unpublished samples.
  ILdCaptureDrive = interface
    ['{6F6C8CE7-0A08-4FA5-9478-AA13B0D3901C}']
    procedure SetCaptureRate(FPS: Integer);
  end;

  /// Optional service for enumerating displays exposed by a capture backend.
  ILdDisplayProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A12}']
    /// Return the display descriptors available from the source.
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  /// Describes ONLY the authorized source associated with the given frame.
  // Called on the source owner thread immediately after a successful Next.
  ILdCaptureLayout = interface
    ['{37CE156E-4F8E-4F08-A928-00C6F0A44981}']
    /// Describe the authorized pixel surface corresponding to the specified acquisition.
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Backend, monitor index, capture rate and native interaction/security options.
  TLdCaptureOptions = record
    Backend: string;
    Monitor, FPS: Integer;
    AllowInput, SeparateCursor: Boolean;
    // Explicit Linux-only override of the logind session check. Defaults to
    // False. Native permissions, connection lifetime and topology checks remain.
    DisableSessionGuard: Boolean;
  end;

  /// Startup registry callback used to instantiate a capture backend.
  TLdCaptureFactory = function(const Options: TLdCaptureOptions): ILdCapture;

type
  TLdAccessGate = function: Boolean of object;

/// Acquire a validated sample with access and revision checks before and after capture.
function AcquireSample(const Source: ILdCapture; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean = False; Gate: TLdAccessGate = nil): TLdStatus;
/// Check frame, layout, sequence and matching pixel dimensions.
function ValidCaptureSample(const Sample: TLdCaptureSample): Boolean;
/// Return the default capture backend and conservative interaction settings.
function DefaultCaptureOptions: TLdCaptureOptions;
/// Registration is a startup-only operation. No global capture instance.
procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
type
  /// List of registered capture factory names.
  TLdCaptureBackendNames = array of string;
/// Startup registry, not a promise that runtime libraries/permissions exist.
function RegisteredCaptureBackends: TLdCaptureBackendNames;
/// Instantiate the registered backend selected in Options.
function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
/// Create a deterministic in-memory test capture of the requested dimensions.
function CreateSyntheticCapture(W, H: Integer): ILdCapture;

implementation

function ValidCaptureSample(const Sample: TLdCaptureSample): Boolean;
begin
  Result := ValidFrame(Sample.Frame) and (Sample.Frame.Info.Sequence <> 0) and
    ValidDisplayLayout(Sample.Layout) and
    (Sample.Layout.Width = Sample.Frame.Info.Width) and
    (Sample.Layout.Height = Sample.Frame.Info.Height);
end;

function AcquireSample(const Source: ILdCapture; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean; Gate: TLdAccessGate): TLdStatus;
var
  G: ILdDesktopGuard;
  R: ILdDesktopRevision;
  L: ILdCaptureLayout;
  D: ILdCaptureDamage;
  P: ILdCaptureSample;
  SR: ILdShareRevision;
  Before, ShareBefore: QWord;
  Value: TLdCaptureSample;
  function Allowed: Boolean;
  begin
    if Assigned(Gate) then Exit(Gate());
    Result := DesktopAccessAllowed(G, AllowUnverified);
  end;
begin
  Sample := Default(TLdCaptureSample);
  Value := Default(TLdCaptureSample);
  if Source = nil then
    Exit(lsInvalid);
  Supports(Source, ILdDesktopGuard, G);
  Supports(Source, ILdDesktopRevision, R);
  Supports(Source, ILdShareRevision, SR);
  if not Allowed then
    Exit(lsDenied);
  Before := 0;
  if R <> nil then
    Before := R.Revision;
  ShareBefore := 0;
  if SR <> nil then
    ShareBefore := SR.ShareRevision;
  if Supports(Source, ILdCaptureSample, P) then
    Result := P.NextSample(Value)
  else
  begin
    Result := Source.Next(Value.Frame);
    if Result = lsOk then
    begin
      if Supports(Source, ILdCaptureDamage, D) then
        if D.DescribeDamage(Value.Frame.Info, Value.Damage) <> lsOk then
          Value.Damage := Default(TLdFrameDamage);
      Value.DesktopRevision := Before;
      Value.ShareRevision := ShareBefore;
      if Supports(Source, ILdCaptureLayout, L) then
        Result := L.DescribeLayout(Value.Frame.Info, Value.Layout)
      else
        Result := lsUnsupported;
      if Result = lsUnsupported then
      begin
        Value.Layout := SurfaceLayout(Value.Frame.Info.Width, Value.Frame.Info.Height);
        Result := lsOk;
      end;
    end;
  end;
  // Check again even when acquisition failed: no stale sample escapes.
  if not Allowed then
    Exit(lsDenied);
  if (R <> nil) and (R.Revision <> Before) then
    Exit(lsAgain);
  if (SR <> nil) and (SR.ShareRevision <> ShareBefore) then
    Exit(lsAgain);
  if Result <> lsOk then
    Exit;
  if (SR <> nil) and (Value.ShareRevision <> ShareBefore) then
    Exit(lsAgain);
  if (R <> nil) and (Value.DesktopRevision <> Before) then
    Exit(lsAgain);
  if not ValidCaptureSample(Value) then
    Exit(lsInvalid);
  if Value.SourceGeneration = 0 then
    Value.SourceGeneration := Value.Frame.Info.Sequence;
  if not ValidDamage(Value.Damage, Value.Frame.Info) then
    Value.Damage := Default(TLdFrameDamage);
  Value.Damage.Areas := Copy(Value.Damage.Areas);
  Value.Layout.Items := Copy(Value.Layout.Items);
  Sample := Value;
end;

type
  TLdFactoryEntry = record
    Name: string;
    Factory: TLdCaptureFactory;
  end;

  TLdSynthetic = class(TInterfacedObject, ILdCapture, ILdCaptureLayout)
  private
    FW, FH: Integer;
    FSeq: QWord;
    FClosed, FDual: Boolean;
  public
    constructor Create(W, H: Integer; Dual: Boolean = False);
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

var
  Factories: array of TLdFactoryEntry;

function DefaultCaptureOptions: TLdCaptureOptions;
begin
  Result := Default(TLdCaptureOptions);
  Result.Backend := 'auto';
  Result.FPS := 15;
end;

procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
var
  I: Integer;
begin
  if (Name = '') or not Assigned(Factory) then
    raise ELazDesk.Create('Invalid factory');
  for I := 0 to High(Factories) do
    if SameText(Name, Factories[I].Name) then
      raise ELazDesk.Create('Duplicate capture: ' + Name);
  I := Length(Factories);
  SetLength(Factories, I + 1);
  Factories[I].Name := Name;
  Factories[I].Factory := Factory;
end;

function RegisteredCaptureBackends: TLdCaptureBackendNames;
var
  I: Integer;
begin
  SetLength(Result, Length(Factories));
  for I := 0 to High(Factories) do
    Result[I] := Factories[I].Name;
end;

function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
var
  I: Integer;
begin
  for I := 0 to High(Factories) do
    if SameText(Options.Backend, Factories[I].Name) then
      Exit(Factories[I].Factory(Options));
  raise ELazDesk.Create('Capture backend not registered: ' + Options.Backend);
end;

constructor TLdSynthetic.Create(W, H: Integer; Dual: Boolean);
var
  F: TLdFrame;
begin
  inherited Create;
  F := NewFrame(W, H, pfRGB24, 0, 0);
  FW := W;
  FH := H;
  FDual := Dual;
end;

function TLdSynthetic.Next(out Frame: TLdFrame): TLdStatus;
var
  X, Y: Integer;
  P: PByte;
begin
  Frame := Default(TLdFrame);
  if FClosed then
    Exit(lsClosed);
  Inc(FSeq);
  Frame := NewFrame(FW, FH, pfRGB24, FSeq, GetTickCount64);
  P := Pointer(Frame.Pixels);
  for Y := 0 to FH - 1 do
    for X := 0 to FW - 1 do
    begin
      P[0] := Byte((X + FSeq) and 255);
      P[1] := Byte(Y and 255);
      P[2] := Byte((X xor Y) and 255);
      Inc(P, 3);
    end;
  Result := lsOk;
end;

function TLdSynthetic.Backend: string;
begin
  if FDual then
    Result := 'synthetic-dual'
  else
    Result := 'synthetic';
end;

function TLdSynthetic.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  I: Integer;
begin
  Layout := SurfaceLayout(Info.Width, Info.Height);
  if FClosed then
    Exit(lsClosed);
  if (Info.Width <> FW) or (Info.Height <> FH) then
    Exit(lsInvalid);
  if FDual then
  begin
    Layout.Bounds.X := -(FW div 2);
    SetLength(Layout.Items, 2);
    for I := 0 to 1 do
    begin
      Layout.Items[I].Id := I + 1;
      Layout.Items[I].Name := 'Synthetic display ' + IntToStr(I + 1);
      Layout.Items[I].Bounds.X := Layout.Bounds.X + I * (FW div 2);
      Layout.Items[I].Bounds.W := FW div 2;
      Layout.Items[I].Bounds.H := FH;
      Layout.Items[I].PixelWidth := FW div 2;
      Layout.Items[I].PixelHeight := FH;
    end;
  end;
  Result := lsOk;
end;

function TLdSynthetic.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capMultiInstance];
end;

procedure TLdSynthetic.Close;
begin
  FClosed := True;
end;

function CreateSyntheticCapture(W, H: Integer): ILdCapture;
begin
  Result := TLdSynthetic.Create(W, H);
end;

function SyntheticFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  Result := CreateSyntheticCapture(640, 360);
end;

function SyntheticDualFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  if Options.Monitor <> 0 then
    raise ELazDesk.Create('Synthetic dual source uses monitor=0');
  Result := TLdSynthetic.Create(1280, 360, True);
end;

initialization
  RegisterCapture('synthetic', @SyntheticFactory);
  RegisterCapture('synthetic-dual', @SyntheticDualFactory);
end.
