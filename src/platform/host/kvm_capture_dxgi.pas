unit kvm_capture_dxgi;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  Dynlibs,
  ctypes,
  kvm_frame,
  kvm_monitors,
  lazdesk.core,
  lazdesk.capture;

const
  /// Results of the DXGI bridge, kept in TKvmDxgiCapture.LastStatus.
  DXGI_NEW_FRAME = 1;
  DXGI_SAME_FRAME = 2;
  DXGI_NO_FRAME = 0;
  DXGI_FAILED = -1;
  /// Access lost or desktop switched: the context must be opened again.
  DXGI_LOST = -2;
  /// This output cannot be duplicated at all.
  DXGI_UNAVAILABLE = -3;
  DXGI_DENIED = -4;

type
  /// Owner of a DXGI bridge context, cached pixels and capture diagnostics.
  // Every method belongs to the capture thread, destruction included.
  TKvmDxgiCapture = class
  private
    Lib: TLibHandle;
    Handle: Pointer;
    // Monitor for which Handle was opened.
    Opened: TKvmMonitor;
    RetryAfter: QWord;
    FRegion: TLdRect;
    FFastScaling: Boolean;
    FCached: TRgbFrame;
    FDamage: TLdFrameDamage;
    FNativeTimeNs, FContextGeneration: QWord;
    FProtectedMasked, FChanged, FFallbackAllowed: Boolean;
    FLastStatus: Integer;
    FLastError: string;
    // Bridge entry points: all of them are bound once CheckDxgi succeeded.
    NativeOpen: function(Monitor: PtrUInt; out H: Pointer; Error: PAnsiChar;
      Cap: CInt): CInt; cdecl;
    NativeClose: procedure(H: Pointer); cdecl;
    NativeScaling: function(H: Pointer; Fast: CInt): CInt; cdecl;
    NativeRegion: function(Hnd: Pointer; X, Y, W, H: Cardinal): CInt; cdecl;
    // The returned pixels belong to the bridge until its next call.
    NativeRead: function(H: Pointer; out RGB: Pointer; out Bytes: csize_t; W, Y: CInt;
      Error: PAnsiChar; ErrorCap: CInt): CInt; cdecl;
    NativeDamage: function(H: Pointer; Rects: Pointer; Capacity: CInt): CInt; cdecl;
    NativeMetadata: function(H: Pointer; out TimeNs: QWord; out Masked: CInt): CInt; cdecl;
    NativeCursorEmbedded: function(H: Pointer): CInt; cdecl;
    NativeStats: function(H, OutData: Pointer; Cap: CInt): CInt; cdecl;
    function OutputSize(const M: TKvmMonitor; MaxW, MaxH: Integer; out W, H: Integer): Boolean;
    function OpenContext(const M: TKvmMonitor): Boolean;
    function ReadFrame(W, H: Integer; var Frame: TRgbFrame): Integer;
    procedure ReadDamage(W, H: Integer);
    procedure ReadMetadata;
  public
    /// Close the DXGI context and release its dynamic library when owned.
    destructor Destroy; override;
    /// Load the bridge, then check its ABI and its exports.
    function CheckDxgi(out Reason: string): Boolean;
    /// Restrict the capture to a region of the monitor; an empty one means all.
    procedure SetRegion(const Region: TLdRect);
    property FastScaling: Boolean read FFastScaling write FFastScaling;
    /// Counters of each captured output, empty when none is open.
    function SourceStats: TLdCaptureSourceMetricsArray;
    /// Capture the selected monitor into a packed frame within the requested size limits.
    function CaptureDxgi(const M: TKvmMonitor; MaxW, MaxH: Integer; var Frame: TRgbFrame): Boolean;
    /// Report whether the active bridge captures the cursor in its pixels.
    function DxgiCursorEmbedded: Boolean;
    /// Close the current native capture and discard cached frame/damage state.
    procedure CloseDxgi;
    /// Changes between the last two returned frames.
    property LastDamage: TLdFrameDamage read FDamage;
    /// False when the last returned frame is the previous one.
    property Changed: Boolean read FChanged;
    /// Result of the last call: distinguishes "no new frame" from a failure.
    property LastStatus: Integer read FLastStatus;
    property LastError: string read FLastError;
    /// The output could not be opened for a lasting reason: GDI may replace DXGI.
    property FallbackAllowed: Boolean read FFallbackAllowed;
    property NativeTimeNs: QWord read FNativeTimeNs;
    /// Increases each time a native context is opened.
    property ContextGeneration: QWord read FContextGeneration;
    property ProtectedMasked: Boolean read FProtectedMasked;
  end;

implementation

uses
  {$IFDEF KVM_STATIC_DXGI}
  kvm_dxgi_static,
  {$ENDIF}
  SysUtils;

const
  DxgiAbi = 5;
  RetryDelayMs = 1000;

type
  TBridgeError = array[0..511] of AnsiChar;

{$IF defined(KVM_STATIC_DXGI)}
function TKvmDxgiCapture.CheckDxgi(out Reason: string): Boolean;
begin
  Reason := '';
  Result := KvmDxgiReady;
  if not Result then
  begin
    Reason := 'Cannot resolve DXGI or D3D11 in System32';
    Exit;
  end;
  Result := KvmDxgiAbi = DxgiAbi;
  if not Result then
  begin
    Reason := 'Incompatible built-in DXGI ABI';
    Exit;
  end;
  NativeOpen := @KvmDxgiOpen;
  NativeClose := @KvmDxgiClose;
  NativeScaling := @KvmDxgiScaling;
  NativeRegion := @KvmDxgiRegion;
  NativeRead := @KvmDxgiReadCached;
  NativeDamage := @KvmDxgiLastDamage;
  NativeMetadata := @KvmDxgiMetadata;
  NativeCursorEmbedded := @KvmDxgiCursorEmbedded;
  NativeStats := @KvmDxgiStats;
end;
{$ELSEIF defined(KVM_STANDALONE)}
function TKvmDxgiCapture.CheckDxgi(out Reason: string): Boolean;
begin
  Reason := 'DXGI is not included in this standalone profile. ' +
    'Rebuild with --with-dxgi or use --backend gdi.';
  Result := False;
end;
{$ELSE}
function TKvmDxgiCapture.CheckDxgi(out Reason: string): Boolean;
var
  Abi: function: CInt; cdecl;
  Missing: string;

  function Symbol(const Name: string): Pointer;
  begin
    Result := GetProcedureAddress(Lib, Name);
    if (Result = nil) and (Missing = '') then
      Missing := Name;
  end;

begin
  Reason := '';
  Result := False;
  Missing := '';
  if Lib = NilHandle then
    Lib := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'lazdesk_dxgi.dll');
  if Lib = NilHandle then
  begin
    Reason := 'Cannot load lazdesk_dxgi.dll beside executable: ' + GetLoadErrorStr;
    Exit;
  end;
  Pointer(Abi) := Symbol('kvm_dxgi_abi');
  if not Assigned(Abi) then
  begin
    Reason := 'DXGI bridge has no ABI version';
    Exit;
  end;
  if Abi() <> DxgiAbi then
  begin
    Reason := 'Incompatible DXGI bridge (rebuild lazdesk_dxgi.dll)';
    Exit;
  end;
  Pointer(NativeOpen) := Symbol('kvm_dxgi_open');
  Pointer(NativeClose) := Symbol('kvm_dxgi_close');
  Pointer(NativeScaling) := Symbol('kvm_dxgi_scaling');
  Pointer(NativeRegion) := Symbol('kvm_dxgi_region');
  Pointer(NativeRead) := Symbol('kvm_dxgi_read_cached');
  Pointer(NativeDamage) := Symbol('kvm_dxgi_last_damage');
  Pointer(NativeMetadata) := Symbol('kvm_dxgi_metadata');
  Pointer(NativeCursorEmbedded) := Symbol('kvm_dxgi_cursor_embedded');
  Pointer(NativeStats) := Symbol('kvm_dxgi_stats');
  Result := Missing = '';
  if not Result then
    Reason := 'Incomplete DXGI bridge: missing ' + Missing;
end;
{$ENDIF}

function TKvmDxgiCapture.SourceStats: TLdCaptureSourceMetricsArray;
var
  N: Integer;
begin
  Result := nil;
  if Handle = nil then
    Exit;
  SetLength(Result, LDMaxDisplays);
  N := NativeStats(Handle, @Result[0], Length(Result));
  if (N < 1) or (N > Length(Result)) then
    N := 0;
  SetLength(Result, N);
end;

function TKvmDxgiCapture.DxgiCursorEmbedded: Boolean;
begin
  Result := (Handle <> nil) and (NativeCursorEmbedded(Handle) <> 0);
end;

procedure TKvmDxgiCapture.SetRegion(const Region: TLdRect);
begin
  if Handle <> nil then
    CloseDxgi;
  FRegion := Region;
end;

procedure TKvmDxgiCapture.CloseDxgi;
begin
  if Handle <> nil then
    NativeClose(Handle);
  Handle := nil;
  RetryAfter := 0;
  FCached := Default(TRgbFrame);
  FDamage := Default(TLdFrameDamage);
end;

function TKvmDxgiCapture.OutputSize(const M: TKvmMonitor; MaxW, MaxH: Integer;
  out W, H: Integer): Boolean;
begin
  if FRegion.W = 0 then
    Exit(ScaledSize(M.PixelW, M.PixelH, MaxW, MaxH, W, H));
  // The virtual desktop (identity zero) spans several contexts: no region.
  Result := (M.NativeID <> 0) and ValidRect(FRegion, M.PixelW, M.PixelH) and
    ScaledSize(FRegion.W, FRegion.H, MaxW, MaxH, W, H);
end;

// Open and configure a context for M; on failure FLastStatus tells why.
function TKvmDxgiCapture.OpenContext(const M: TKvmMonitor): Boolean;
var
  Err: TBridgeError;
begin
  FillChar(Err, SizeOf(Err), 0);
  FLastStatus := NativeOpen(PtrUInt(M.NativeID), Handle, @Err[0], SizeOf(Err));
  if FLastStatus <> 0 then
  begin
    FFallbackAllowed := FLastStatus = DXGI_UNAVAILABLE;
    FLastError := string(PAnsiChar(@Err[0]));
    RetryAfter := GetTickCount64 + RetryDelayMs;
    Exit(False);
  end;
  Result := (NativeScaling(Handle, Ord(FFastScaling)) = 0) and ((FRegion.W = 0) or
    (NativeRegion(Handle, FRegion.X, FRegion.Y, FRegion.W, FRegion.H) = 0));
  if not Result then
  begin
    CloseDxgi;
    FLastStatus := DXGI_FAILED;
    Exit;
  end;
  Inc(FContextGeneration);
  Opened := M;
end;

// Changed areas reported for the new frame, relative to the previous one.
procedure TKvmDxgiCapture.ReadDamage(W, H: Integer);
var
  Areas: array[0..LDMaxPatches - 1] of TLdRect;
  N, I: Integer;
begin
  N := NativeDamage(Handle, @Areas[0], Length(Areas));
  if (N < 1) or (N > Length(Areas)) then
    Exit;
  for I := 0 to N - 1 do
    if not ValidRect(Areas[I], W, H) then
      Exit;
  FDamage.Kind := dkRegions;
  SetLength(FDamage.Areas, N);
  for I := 0 to N - 1 do
    FDamage.Areas[I] := Areas[I];
end;

procedure TKvmDxgiCapture.ReadMetadata;
var
  Masked: CInt;
begin
  FNativeTimeNs := 0;
  Masked := 0;
  if NativeMetadata(Handle, FNativeTimeNs, Masked) = 0 then
    FProtectedMasked := Masked <> 0;
end;

// Copy the bridge's current pixels, or return the cached frame when unchanged.
function TKvmDxgiCapture.ReadFrame(W, H: Integer; var Frame: TRgbFrame): Integer;
var
  Err: TBridgeError;
  Pixels: Pointer;
  Bytes: csize_t;
  HadBase: Boolean;
begin
  FillChar(Err, SizeOf(Err), 0);
  HadBase := (FCached.Width = W) and (FCached.Height = H) and (FCached.RGB <> '');
  Result := NativeRead(Handle, Pixels, Bytes, W, H, @Err[0], SizeOf(Err));
  if (Result < 0) and (Err[0] <> #0) then
    FLastError := string(PAnsiChar(@Err[0]));
  if (Result <> DXGI_NEW_FRAME) and (Result <> DXGI_SAME_FRAME) then
  begin
    FCached := Default(TRgbFrame);
    Exit;
  end;
  if (Pixels = nil) or (Bytes <> csize_t(W) * H * 3) then
    Exit(DXGI_FAILED);
  FChanged := (Result = DXGI_NEW_FRAME) or not HadBase;
  if FChanged then
  begin
    // A fresh allocation, not UniqueString of the previous image.
    Frame := Default(TRgbFrame);
    if not AllocateFrame(Frame, W, H) then
      Exit(DXGI_FAILED);
    Move(Pixels^, Frame.RGB[1], Bytes);
    FCached := Frame;
  end
  else
    Frame := FCached;
  if not HadBase then
    Exit;
  if FChanged then
    ReadDamage(W, H)
  else
    FDamage.Kind := dkUnchanged;
end;

function TKvmDxgiCapture.CaptureDxgi(const M: TKvmMonitor; MaxW, MaxH: Integer;
  var Frame: TRgbFrame): Boolean;
var
  W, H: Integer;
begin
  Result := False;
  FChanged := True;
  FFallbackAllowed := False;
  FDamage := Default(TLdFrameDamage);
  if not Assigned(NativeOpen) or (GetTickCount64 < RetryAfter) then
    Exit;
  if not OutputSize(M, MaxW, MaxH, W, H) then
  begin
    FLastStatus := DXGI_FAILED;
    Exit;
  end;
  if (Handle <> nil) and ((M.NativeID <> Opened.NativeID) or (M.Bounds.X <> Opened.Bounds.X) or
    (M.Bounds.Y <> Opened.Bounds.Y) or (M.PixelW <> Opened.PixelW) or
    (M.PixelH <> Opened.PixelH)) then
    CloseDxgi;
  if (Handle = nil) and not OpenContext(M) then
    Exit;
  FLastStatus := ReadFrame(W, H, Frame);
  if FLastStatus < 0 then
  begin
    CloseDxgi;
    RetryAfter := GetTickCount64 + RetryDelayMs;
    Exit;
  end;
  Result := FLastStatus <> DXGI_NO_FRAME;
  if Result then
    ReadMetadata;
end;

destructor TKvmDxgiCapture.Destroy;
begin
  CloseDxgi;
  if Lib <> NilHandle then
    UnloadLibrary(Lib);
  inherited Destroy;
end;

end.
