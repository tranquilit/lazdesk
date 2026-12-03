unit lazdesk.capture;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core;

type
  ILdCapture = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A11}']
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

  // Optional request-driven capture: lsAgain while a worker owns a request.
  // An owner scheduler may poll earlier instead of waiting a full frame period.
  ILdCapturePending = interface
    ['{678C1861-9CEE-40DC-8291-91671C59D6C2}']
    function Pending: Boolean;
  end;

  ILdDisplayProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A12}']
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  // Describes ONLY the authorized source associated with the given frame.
  // Called on the source owner thread immediately after a successful Next.
  ILdCaptureLayout = interface
    ['{37CE156E-4F8E-4F08-A928-00C6F0A44981}']
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  TLdCaptureOptions = record
    Backend: string;
    Monitor, FPS: Integer;
    AllowInput, SeparateCursor: Boolean;
    // Explicit Linux-only override of the logind session check. Defaults to
    // False. Native permissions, connection lifetime and topology checks remain.
    DisableSessionGuard: Boolean;
  end;
  TLdCaptureFactory = function(const Options: TLdCaptureOptions): ILdCapture;

function DefaultCaptureOptions: TLdCaptureOptions;
// Registration is a startup-only operation. No global capture instance.
procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
function CreateSyntheticCapture(W, H: Integer): ILdCapture;

implementation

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
