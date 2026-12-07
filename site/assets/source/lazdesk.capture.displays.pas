unit lazdesk.capture.displays;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop;

type
  /// Collection of physical display identifiers used to open capture sources.
  TLdDisplayIDs = array of QWord;

  /// Factory supplies a fresh, exclusively owned, read-only capture per ID.
  // Sources must describe precisely one display and operate on the owner thread.
  ILdDisplayCaptureFactory = interface
    ['{4564BD68-B8AE-4E10-A714-3994FF681600}']
    /// Open a capture for exactly the requested physical display identifier.
    function OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
  end;

  /// Owner-thread interface for changing and querying the active physical sources.
  ILdDisplayCaptureSet = interface
    ['{4564BD68-B8AE-4E10-A714-3994FF681601}']
    /// Nonempty, unique nonzero IDs. Unchanged sources are reused. Failure
    // to open a new source does not replace the current authorized set.
    function SetDisplays(const IDs: TLdDisplayIDs): TLdStatus;
    /// Return the currently selected physical display identifiers.
    function ActiveDisplays: TLdDisplayIDs;
  end;
  // For synchronous, independently openable sources. One physical display is
  // passed through without a pixel copy. Multiple displays use a RGB24 logical
  // desktop grid (one pixel per logical unit); holes are black, overlap refused.
  // No automatic fallback, input or clipboard. A denied child revokes the set.
  // AllowHostSources is exclusively for trusted custom/synthetic sources.
/// Create a single capture abstraction over independently opened display sources.
function CreateDisplayCaptureSet(const Factory: ILdDisplayCaptureFactory;
  const IDs: TLdDisplayIDs; AllowHostSources: Boolean = False): ILdCapture;

implementation

uses
  SysUtils,
  lazdesk.processing;

type
  TLdDisplayEntry = record
    ID, Revision, ShareRevision: QWord;
    Source: ILdCapture;
    Guard: ILdDesktopGuard;
    NativeRevision: ILdDesktopRevision;
    SelectionRevision: ILdShareRevision;
  end;
  TLdDisplayEntries = array of TLdDisplayEntry;
  TLdChildBaseline = record
    Info: TLdFrameInfo;
    DesktopRevision, ShareRevision: QWord;
  end;
  TLdChildBaselines = array of TLdChildBaseline;
  TLdDisplaySet = class(TInterfacedObject, ILdCapture, ILdCaptureSample,
    ILdCaptureLayout, ILdDisplayCaptureSet, ILdDesktopGuard, ILdDesktopRevision,
    ILdDesktopGuardDiagnostics)
  private
    FFactory: ILdDisplayCaptureFactory;
    FEntries: TLdDisplayEntries;
    FAllowHostSources, FClosed, FRevoked: Boolean;
    FRevision, FSequence: QWord;
    FDiagnostic: string;
    FLastInfo: TLdFrameInfo;
    FLastLayout: TLdDisplayLayout;
    FLastChildren: TLdChildBaselines;
    function RebaseDamage(const Samples: array of TLdCaptureSample;
      const L: TLdDisplayLayout; const Info: TLdFrameInfo): TLdFrameDamage;
    procedure Invalidate;
    procedure Revoke(const Why: string);
  public
    constructor Create(const Factory: ILdDisplayCaptureFactory; AllowHostSources: Boolean);
    destructor Destroy; override;
    function SetDisplays(const IDs: TLdDisplayIDs): TLdStatus;
    function ActiveDisplays: TLdDisplayIDs;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function GuardDiagnostic: string;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

procedure CloseEntry(var E: TLdDisplayEntry);
begin
  try
    if E.Source <> nil then
      E.Source.Close;
  except
    // Release every other entry even if a custom source fails to close.
  end;
  E := Default(TLdDisplayEntry);
end;

function CheckEntry(var E: TLdDisplayEntry; AllowHost: Boolean; out Changed: Boolean): TLdStatus;
var
  R, S: QWord;
begin
  Changed := False;
  if E.Source = nil then
    Exit(lsClosed);
  if E.Guard = nil then
  begin
    if not AllowHost then
      Exit(lsDenied);
  end
  else if not DesktopAccessAllowed(E.Guard, False) then
    Exit(lsDenied);
  if not (capCapture in E.Source.Capabilities) then
    Exit(lsClosed);
  R := 0;
  S := 0;
  if E.NativeRevision <> nil then
    R := E.NativeRevision.Revision;
  if E.SelectionRevision <> nil then
    S := E.SelectionRevision.ShareRevision;
  Changed := (R <> E.Revision) or (S <> E.ShareRevision);
  E.Revision := R;
  E.ShareRevision := S;
  Result := lsOk;
end;

constructor TLdDisplaySet.Create(const Factory: ILdDisplayCaptureFactory; AllowHostSources: Boolean);
begin
  inherited Create;
  if Factory = nil then
    raise ELazDesk.Create('Missing display factory');
  FFactory := Factory;
  FAllowHostSources := AllowHostSources;
  FRevision := 1;
end;

destructor TLdDisplaySet.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TLdDisplaySet.Invalidate;
begin
  FLastInfo := Default(TLdFrameInfo);
  FLastLayout := Default(TLdDisplayLayout);
  FLastChildren := nil;
  if FRevision = High(QWord) then
    FRevoked := True
  else
    Inc(FRevision);
end;

procedure TLdDisplaySet.Revoke(const Why: string);
begin
  FRevoked := True;
  FDiagnostic := Why;
  Invalidate;
end;

function TLdDisplaySet.CheckAccess: TLdStatus;
var
  I: Integer;
  Changed, AnyChange: Boolean;
begin
  if FClosed then
    Exit(lsClosed);
  if FRevoked then
    Exit(lsDenied);
  if Length(FEntries) = 0 then
    Exit(lsAgain);
  AnyChange := False;
  try
    for I := 0 to High(FEntries) do
    begin
      if CheckEntry(FEntries[I], FAllowHostSources, Changed) <> lsOk then
      begin
        Revoke('Display access lost: ' + UIntToStr(FEntries[I].ID));
        Exit(lsDenied);
      end;
      AnyChange := AnyChange or Changed;
    end;
  except
    on E: Exception do
    begin
      Revoke(E.ClassName + ': ' + E.Message);
      Exit(lsDenied);
    end;
  end;
  if AnyChange then
    Invalidate;
  if FRevoked then
    Exit(lsDenied);
  Result := lsOk;
end;

function TLdDisplaySet.SetDisplays(const IDs: TLdDisplayIDs): TLdStatus;
var
  Work: TLdDisplayEntries;
  Reused, Owned: array of Boolean;
  I, J, Found: Integer;
  Same, Changed: Boolean;
  Candidate: ILdCapture;
begin
  if FClosed then
    Exit(lsClosed);
  if FRevoked then
    Exit(lsDenied);
  if (Length(IDs) < 1) or (Length(IDs) > LDMaxDisplays) then
    Exit(lsInvalid);
  Same := Length(IDs) = Length(FEntries);
  for I := 0 to High(IDs) do
  begin
    if IDs[I] = 0 then
      Exit(lsInvalid);
    for J := 0 to I - 1 do
      if IDs[I] = IDs[J] then
        Exit(lsInvalid);
    if Same and (IDs[I] <> FEntries[I].ID) then
      Same := False;
  end;
  if Length(FEntries) <> 0 then
  begin
    Result := CheckAccess;
    if Result <> lsOk then
      Exit;
  end;
  if Same then
    Exit(lsOk);
  SetLength(Work, Length(IDs));
  SetLength(Owned, Length(IDs));
  SetLength(Reused, Length(FEntries));
  try
    try
      for I := 0 to High(IDs) do
      begin
        Found := -1;
        for J := 0 to High(FEntries) do
          if FEntries[J].ID = IDs[I] then
          begin
            Found := J;
            Break;
          end;
        if Found >= 0 then
        begin
          Work[I] := FEntries[Found];
          Reused[Found] := True;
        end
        else
        begin
          Candidate := nil;
          Result := FFactory.OpenDisplay(IDs[I], Candidate);
          // A malformed factory must never cause us to close an existing source.
          if Candidate <> nil then
          begin
            for J := 0 to High(FEntries) do
              if Candidate = FEntries[J].Source then
                Exit(lsInvalid);
            for J := 0 to I - 1 do
              if Candidate = Work[J].Source then
                Exit(lsInvalid);
            Work[I].Source := Candidate;
            Owned[I] := True;
          end;
          if Result <> lsOk then
            Exit;
          if Candidate = nil then
            Exit(lsInvalid);
          Work[I].ID := IDs[I];
          Supports(Candidate, ILdDesktopGuard, Work[I].Guard);
          Supports(Candidate, ILdDesktopRevision, Work[I].NativeRevision);
          Supports(Candidate, ILdShareRevision, Work[I].SelectionRevision);
        end;
        Result := CheckEntry(Work[I], FAllowHostSources, Changed);
        if Result <> lsOk then
          Exit;
      end;
      // Opening another source can take time. Revalidate the retained set
      // before replacing it, including a display that is about to be removed.
      if Length(FEntries) <> 0 then
      begin
        Result := CheckAccess;
        if Result <> lsOk then
          Exit;
      end;
      for I := 0 to High(Work) do
      begin
        Result := CheckEntry(Work[I], FAllowHostSources, Changed);
        if Result <> lsOk then
          Exit;
      end;
      for I := 0 to High(FEntries) do
        if not Reused[I] then
          CloseEntry(FEntries[I]);
      FEntries := Work;
      for I := 0 to High(Owned) do
        Owned[I] := False;
      Invalidate;
      Result := CheckAccess;
    except
      on E: Exception do
      begin
        FDiagnostic := E.ClassName + ': ' + E.Message;
        Result := lsFailed;
      end;
    end;
  finally
    for I := 0 to High(Owned) do
      if Owned[I] then
        CloseEntry(Work[I]);
  end;
end;

function TLdDisplaySet.ActiveDisplays: TLdDisplayIDs;
var
  I: Integer;
begin
  Result := nil;
  if FClosed or FRevoked then
    Exit;
  SetLength(Result, Length(FEntries));
  for I := 0 to High(FEntries) do
    Result[I] := FEntries[I].ID;
end;

function SameRect(const A, B: TLdRect): Boolean;
begin
  Result := (A.X = B.X) and (A.Y = B.Y) and (A.W = B.W) and (A.H = B.H);
end;

function SameLayout(const A, B: TLdDisplayLayout): Boolean;
var
  I: Integer;
begin
  if (A.Width <> B.Width) or (A.Height <> B.Height) or
    not SameRect(A.Bounds, B.Bounds) or (Length(A.Items) <> Length(B.Items)) then
      Exit(False);
  for I := 0 to High(A.Items) do
    if (A.Items[I].Id <> B.Items[I].Id) or (A.Items[I].Name <> B.Items[I].Name) or
      not SameRect(A.Items[I].Bounds, B.Items[I].Bounds) or
      (A.Items[I].PixelWidth <> B.Items[I].PixelWidth) or
      (A.Items[I].PixelHeight <> B.Items[I].PixelHeight) then
        Exit(False);
  Result := True;
end;

function SamePixelGeometry(const A, B: TLdFrameInfo): Boolean;
begin
  Result := (A.Width = B.Width) and (A.Height = B.Height) and
    (A.Stride = B.Stride) and (A.Format = B.Format);
end;

function TLdDisplaySet.RebaseDamage(const Samples: array of TLdCaptureSample;
  const L: TLdDisplayLayout; const Info: TLdFrameInfo): TLdFrameDamage;
var
  I, J, N, W, H: Integer;
  A, R, T: TLdRect;
  D: TLdFrameDamage;
  Base: TLdChildBaseline;
  Damage: TLdFrameDamage;
  function AddArea(const Area: TLdRect): Boolean;
  begin
    Result := N < LDMaxPatches;
    if not Result then
      Exit;
    Result := ValidRect(Area, Info.Width, Info.Height);
    if not Result then
      Exit;
    SetLength(Damage.Areas, N + 1);
    Damage.Areas[N] := Area;
    Inc(N);
  end;
  function FullDamage: TLdFrameDamage;
  begin
    Result := Default(TLdFrameDamage);
    Result.Kind := dkFull;
  end;
begin
  Result := Default(TLdFrameDamage);
  if (FLastInfo.Sequence = 0) or not SameLayout(L, FLastLayout) or
    not SamePixelGeometry(Info, FLastInfo) or
    (Length(FLastChildren) <> Length(Samples)) then
      Exit;
  N := 0;
  Damage := Default(TLdFrameDamage);
  Damage.Kind := dkUnchanged;
  Damage.BaseSequence := FLastInfo.Sequence;
  for I := 0 to High(Samples) do
  begin
    if not DisplayArea(L, I, A) then
      Exit(FullDamage);
    D := Samples[I].Damage;
    Base := FLastChildren[I];
    // Never use a hint relative to an unpublished child acquisition. A failed
    // group acquisition may have advanced only some of the physical sources.
    if not SamePixelGeometry(Samples[I].Frame.Info, Base.Info) or
      (Samples[I].DesktopRevision <> Base.DesktopRevision) or
      (Samples[I].ShareRevision <> Base.ShareRevision) or
      not ValidDamage(D, Samples[I].Frame.Info) or
      not (D.Kind in [dkRegions, dkUnchanged]) or
      (D.BaseSequence <> Base.Info.Sequence) then
    begin
      if not AddArea(A) then
        Exit(FullDamage);
      Continue;
    end;
    W := Samples[I].Frame.Info.Width;
    H := Samples[I].Frame.Info.Height;
    for J := 0 to High(D.Areas) do
    begin
      R := D.Areas[J];
      // Destination pixels sample floor(x * source_width / target_width).
      // Ceil on BOTH edges gives exactly the affected output interval.
      T.X := A.X + (Int64(R.X) * A.W + W - 1) div W;
      T.Y := A.Y + (Int64(R.Y) * A.H + H - 1) div H;
      T.W := A.X + (Int64(R.X + R.W) * A.W + W - 1) div W - T.X;
      T.H := A.Y + (Int64(R.Y + R.H) * A.H + H - 1) div H - T.Y;
      if (T.W > 0) and (T.H > 0) then
        if not AddArea(T) then
          Exit(FullDamage);
    end;
  end;
  if N <> 0 then
    Damage.Kind := dkRegions;
  Result := Damage;
end;

function TLdDisplaySet.NextSample(out Sample: TLdCaptureSample): TLdStatus;
var
  Samples: array of TLdCaptureSample;
  L: TLdDisplayLayout;
  F: TLdFrame;
  R, A, Overlap: TLdRect;
  Before: QWord;
  Left, Top, Right, Bottom: Int64;
  I, J: Integer;
begin
  Sample := Default(TLdCaptureSample);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  Before := FRevision;
  SetLength(Samples, Length(FEntries));
  L := Default(TLdDisplayLayout);
  SetLength(L.Items, Length(FEntries));
  Left := High(Integer);
  Top := High(Integer);
  Right := Low(Integer);
  Bottom := Low(Integer);
  for I := 0 to High(FEntries) do
  begin
    Result := AcquireSample(FEntries[I].Source, Samples[I]);
    if Result <> lsOk then
    begin
      // Do not publish an incomplete composite or reuse a previous desktop.
      if Result in [lsDenied, lsClosed] then
        Revoke('Display acquisition denied');
      Exit;
    end;
    if (Length(Samples[I].Layout.Items) <> 1) or
      (Samples[I].Layout.Items[0].Id <> FEntries[I].ID) or
      not DisplayArea(Samples[I].Layout, 0, A) or (A.X <> 0) or (A.Y <> 0) or
      (A.W <> Samples[I].Frame.Info.Width) or (A.H <> Samples[I].Frame.Info.Height) then
    begin
      Revoke('Capture did not describe the requested display');
      Exit(lsDenied);
    end;
    L.Items[I] := Samples[I].Layout.Items[0];
    R := L.Items[I].Bounds;
    for J := 0 to I - 1 do
      if IntersectArea(R, L.Items[J].Bounds, Overlap) then
        Exit(lsUnsupported);
    if R.X < Left then
      Left := R.X;
    if R.Y < Top then
      Top := R.Y;
    if Int64(R.X) + R.W > Right then
      Right := Int64(R.X) + R.W;
    if Int64(R.Y) + R.H > Bottom then
      Bottom := Int64(R.Y) + R.H;
  end;
  if Length(Samples) = 1 then
  begin
    F := Samples[0].Frame;
    L := Samples[0].Layout;
  end
  else
  begin
    // The logical grid preserves signed placement across different DPI.
    // Cap the union before allocating (including gaps between monitors).
    if (Right - Left > LDMaxSide) or (Bottom - Top > LDMaxSide) or
      ((Right - Left) * (Bottom - Top) > LDMaxPixels) then
        Exit(lsFull);
    L.Bounds.X := Left;
    L.Bounds.Y := Top;
    L.Bounds.W := Right - Left;
    L.Bounds.H := Bottom - Top;
    L.Width := L.Bounds.W;
    L.Height := L.Bounds.H;
    if not ValidDisplayLayout(L) then
      Exit(lsInvalid);
    F := NewFrame(L.Width, L.Height, pfRGB24, 0, 0);
    for I := 0 to High(Samples) do
    begin
      if not DisplayArea(L, I, A) then
        Exit(lsInvalid);
      R := Default(TLdRect);
      R.W := Samples[I].Frame.Info.Width;
      R.H := Samples[I].Frame.Info.Height;
      Result := TransformFrameInto(Samples[I].Frame, R, F, A);
      if Result <> lsOk then
        Exit;
    end;
  end;
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if Before <> FRevision then
    Exit(lsAgain);
  if FSequence = High(QWord) then
  begin
    Revoke('Capture sequence exhausted');
    Exit(lsClosed);
  end;
  Inc(FSequence);
  F.Info.Sequence := FSequence;
  F.Info.TimeMs := GetTickCount64;
  Sample.Frame := F;
  Sample.Layout := L;
  Sample.DesktopRevision := FRevision;
  Sample.SourceGeneration := FSequence;
  Sample.Damage := RebaseDamage(Samples, L, F.Info);
  // Retain metadata only, and only for a successfully published group.
  SetLength(FLastChildren, Length(Samples));
  for I := 0 to High(Samples) do
  begin
    FLastChildren[I].Info := Samples[I].Frame.Info;
    FLastChildren[I].DesktopRevision := Samples[I].DesktopRevision;
    FLastChildren[I].ShareRevision := Samples[I].ShareRevision;
  end;
  FLastInfo := F.Info;
  FLastLayout := L;
  FLastLayout.Items := Copy(L.Items);
  Result := lsOk;
end;

function TLdDisplaySet.Next(out Frame: TLdFrame): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Frame := Default(TLdFrame);
  Result := NextSample(S);
  if Result = lsOk then
    Frame := S.Frame;
end;

function TLdDisplaySet.DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := Default(TLdDisplayLayout);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (Info.Sequence = 0) or (Info.Sequence <> FLastInfo.Sequence) or
    (Info.Width <> FLastInfo.Width) or (Info.Height <> FLastInfo.Height) or
    (Info.Format <> FLastInfo.Format) or (Info.Stride <> FLastInfo.Stride) or
    (Info.TimeMs <> FLastInfo.TimeMs) then
      Exit(lsAgain);
  Layout := FLastLayout;
  Layout.Items := Copy(FLastLayout.Items);
end;

function TLdDisplaySet.Revision: QWord;
begin
  Result := FRevision;
end;

function TLdDisplaySet.GuardDiagnostic: string;
begin
  Result := FDiagnostic;
end;

function TLdDisplaySet.Backend: string;
begin
  Result := 'display-set';
end;

function TLdDisplaySet.Capabilities: TLdCapabilities;
begin
  Result := [];
  if not FClosed and not FRevoked then
    Result := [capCapture, capMonitorSelection];
end;

procedure TLdDisplaySet.Close;
var
  I: Integer;
begin
  if FClosed then
    Exit;
  FClosed := True;
  Invalidate;
  for I := 0 to High(FEntries) do
    CloseEntry(FEntries[I]);
  FEntries := nil;
  FFactory := nil;
end;

function CreateDisplayCaptureSet(const Factory: ILdDisplayCaptureFactory;
  const IDs: TLdDisplayIDs; AllowHostSources: Boolean): ILdCapture;
var
  Obj: TLdDisplaySet;
  Keep: ILdCapture;
begin
  Obj := TLdDisplaySet.Create(Factory, AllowHostSources);
  Keep := Obj;
  Require(Obj.SetDisplays(IDs), 'Open display set');
  Result := Keep;
end;

end.
