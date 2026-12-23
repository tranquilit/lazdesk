unit kvm_capture_mac;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  ctypes,
  Dynlibs,
  kvm_frame,
  kvm_monitors,
  lazdesk.core,
  lazdesk.desktop
  {$IFDEF KVM_STANDALONE},
  kvm_sck_static
  {$ENDIF};

type
  {$IFDEF KVM_STANDALONE}
  TKvmMacCancel = TKvmSckCancel;
  {$ELSE}
  TKvmMacCancel = function(Context: Pointer): CInt; cdecl;
  {$ENDIF}

  /// Owner of one ScreenCaptureKit stream and of its last image.
  TKvmMacCapture = class
  private
    Handle: Pointer;
    Revocation: ILdDesktopRevocation;
    FRegion: TLdRect;
    FShowCursor: Boolean;
    CaptureFPS: Integer;
    // Configuration of the open stream.
    Opened: TKvmMonitor;
    OpenedW, OpenedH, OpenedFPS: Integer;
    Cached: TRgbFrame;
    SeenSequence: QWord;
    FDamageCount: Integer;
    // Bridge entry points: all of them are bound once CheckMacCapture succeeded.
    NativeOpen: function(Display: Cardinal; W, H, FPS: CInt; out Hnd: Pointer; Error: PAnsiChar;
      Capacity: CInt; Cancel: TKvmMacCancel; Context: Pointer; X, Y, RW, RH,
      ShowCursor: CInt): CInt; cdecl;
    NativeClose: procedure(Hnd: Pointer); cdecl;
    NativeRead: function(Hnd: Pointer; RGB: Pointer; Capacity: csize_t; W, H: CInt;
      Error: PAnsiChar; ErrorCapacity: CInt; Seen: QWord; out Seq, TimeNs: QWord): CInt; cdecl;
    NativeDamage: function(Hnd: Pointer; Seq: QWord): CInt; cdecl;
    NativeRate: function(Hnd: Pointer; FPS: CInt): CInt; cdecl;
    NativeAvailable: function(Hnd: Pointer): CInt; cdecl;
    NativeSession: function(Identity: PAnsiChar; Capacity: CInt): CInt; cdecl;
    function BindBridge(out Reason: string): Boolean;
    function OutputSize(const M: TKvmMonitor; MaxW, MaxH: Integer; out W, H: Integer): Boolean;
    function OpenStream(const M: TKvmMonitor; W, H: Integer): Boolean;
    procedure DropImage;
  public
    constructor Create(const Signal: ILdDesktopRevocation);
    destructor Destroy; override;
    function Cancelled: Boolean;
    function PermissionGranted: Boolean;
    /// Check the permission, then load the bridge and bind its exports.
    function CheckMacCapture(out Reason: string): Boolean;
    /// Raw session state of the bridge and identity of the console user.
    function MacSessionState(out Identity: string): Integer;
    /// Raw state of the stream; 1 (available) while none is open.
    function MacCaptureState: Integer;
    procedure ConfigureSource(const Region: TLdRect; ShowCursor: Boolean);
    procedure SetMacCaptureFPS(FPS: Integer);
    function CaptureSample(const M: TKvmMonitor; MaxW, MaxH: Integer; out Frame: TRgbFrame;
      out Seq, TimeNs: QWord; out Changed: Boolean): TLdStatus;
    procedure CloseCapture;
    /// Dirty rectangles reported with the last image, -1 when unknown.
    property LastDamageCount: Integer read FDamageCount;
  end;

implementation

uses
  SysUtils,
  kvm_quartz_api;

const
  // Results of kvm_sck_read_sample.
  SckFrame = 1;
  SckSameFrame = 2;  // the frame already seen by the caller is still current
  SckSuspended = -2;
  SckTooSmall = -3;  // a new frame is waiting for a large enough buffer

type
  TBridgeError = array[0..511] of AnsiChar;

{$IFNDEF KVM_STANDALONE}
var
  // The bridge stays loaded for the life of the process: asynchronous system
  // completion handlers must never execute code from an unloaded module.
  SckLibrary: TLibHandle;
  SckLibraryLock: TRTLCriticalSection;
{$ENDIF}

function SckCancelled(Context: Pointer): CInt; cdecl;
begin
  Result := Ord((Context <> nil) and TKvmMacCapture(Context).Cancelled);
end;

constructor TKvmMacCapture.Create(const Signal: ILdDesktopRevocation);
begin
  inherited Create;
  Revocation := Signal;
  CaptureFPS := 15;
  FShowCursor := True;
  FDamageCount := -1;
end;

destructor TKvmMacCapture.Destroy;
begin
  CloseCapture;
  inherited Destroy;
end;

function TKvmMacCapture.Cancelled: Boolean;
var
  Reason: string;
begin
  Result := (Revocation <> nil) and Revocation.Revoked(Reason);
end;

function TKvmMacCapture.PermissionGranted: Boolean;
begin
  Result := CGPreflightScreenCaptureAccess;
end;

{$IFDEF KVM_STANDALONE}
function TKvmMacCapture.BindBridge(out Reason: string): Boolean;
begin
  Reason := '';
  NativeOpen := @KvmSckOpenConfigured;
  NativeClose := @KvmSckClose;
  NativeRead := @KvmSckReadSample;
  NativeDamage := @KvmSckDamageCount;
  NativeRate := @KvmSckRate;
  NativeAvailable := @KvmSckAvailable;
  NativeSession := @KvmSckSession;
  Result := True;
end;
{$ELSE}
function TKvmMacCapture.BindBridge(out Reason: string): Boolean;
var
  Lib: TLibHandle;
  Missing: string;

  function Symbol(const Name: string): Pointer;
  begin
    Result := GetProcedureAddress(Lib, Name);
    if (Result = nil) and (Missing = '') then
      Missing := Name;
  end;

begin
  Reason := '';
  Missing := '';
  EnterCriticalSection(SckLibraryLock);
  try
    // Load only beside the executable, never from the current directory.
    if SckLibrary = NilHandle then
      SckLibrary := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) +
        'liblazdesk_sck.dylib');
    Lib := SckLibrary;
  finally
    LeaveCriticalSection(SckLibraryLock);
  end;
  if Lib = NilHandle then
  begin
    Reason := 'Run native/macos/build.sh (macOS 12.3+, Xcode), then place ' +
      'liblazdesk_sck.dylib next to the server.';
    Exit(False);
  end;
  Pointer(NativeOpen) := Symbol('kvm_sck_open_configured');
  Pointer(NativeClose) := Symbol('kvm_sck_close');
  Pointer(NativeRead) := Symbol('kvm_sck_read_sample');
  Pointer(NativeDamage) := Symbol('kvm_sck_damage_count');
  Pointer(NativeRate) := Symbol('kvm_sck_rate');
  Pointer(NativeAvailable) := Symbol('kvm_sck_available');
  Pointer(NativeSession) := Symbol('kvm_sck_session');
  Result := Missing = '';
  if not Result then
    Reason := 'Incomplete ScreenCaptureKit bridge: missing ' + Missing;
end;
{$ENDIF}

function TKvmMacCapture.CheckMacCapture(out Reason: string): Boolean;
begin
  if not PermissionGranted then
  begin
    // Permission prompts must be initiated by the local UI, not a capture worker.
    Reason := 'Allow Screen Recording for LazDeskServer, then restart.';
    Exit(False);
  end;
  Result := BindBridge(Reason);
end;

function TKvmMacCapture.MacSessionState(out Identity: string): Integer;
var
  B: array[0..255] of AnsiChar;
begin
  Identity := '';
  Result := 0;
  if not Assigned(NativeSession) then
    Exit;  // control without capture: the bridge is not loaded
  FillChar(B, SizeOf(B), 0);
  Result := NativeSession(@B[0], SizeOf(B));
  Identity := string(PAnsiChar(@B[0]));
end;

function TKvmMacCapture.MacCaptureState: Integer;
begin
  Result := 1;
  if Handle <> nil then
    Result := NativeAvailable(Handle);
end;

procedure TKvmMacCapture.ConfigureSource(const Region: TLdRect; ShowCursor: Boolean);
begin
  CloseCapture;
  FRegion := Region;
  FShowCursor := ShowCursor;
end;

procedure TKvmMacCapture.SetMacCaptureFPS(FPS: Integer);
begin
  if (FPS < 1) or (FPS > 60) then
    Exit;
  if (Handle <> nil) and (OpenedFPS <> FPS) then
  begin
    if NativeRate(Handle, FPS) = 0 then
      OpenedFPS := FPS
    else
      CloseCapture;
  end;
  CaptureFPS := FPS;
end;

procedure TKvmMacCapture.DropImage;
begin
  FDamageCount := -1;
  Cached := Default(TRgbFrame);
  SeenSequence := 0;
end;

procedure TKvmMacCapture.CloseCapture;
begin
  if Handle <> nil then
    NativeClose(Handle);
  Handle := nil;
  DropImage;
end;

// The region is in points, the output in pixels of the display.
function TKvmMacCapture.OutputSize(const M: TKvmMonitor; MaxW, MaxH: Integer;
  out W, H: Integer): Boolean;
var
  SourceW, SourceH: Integer;
begin
  SourceW := M.PixelW;
  SourceH := M.PixelH;
  if FRegion.W > 0 then
  begin
    if not ValidRect(FRegion, M.Bounds.W, M.Bounds.H) then
      Exit(False);
    SourceW := Int64(M.PixelW) * FRegion.W div M.Bounds.W;
    SourceH := Int64(M.PixelH) * FRegion.H div M.Bounds.H;
  end;
  Result := ScaledSize(SourceW, SourceH, MaxW, MaxH, W, H);
end;

function TKvmMacCapture.OpenStream(const M: TKvmMonitor; W, H: Integer): Boolean;
var
  Err: TBridgeError;
begin
  FillChar(Err, SizeOf(Err), 0);
  Result := NativeOpen(M.NativeID, W, H, CaptureFPS, Handle, @Err[0], SizeOf(Err), @SckCancelled,
    Self, FRegion.X, FRegion.Y, FRegion.W, FRegion.H, Ord(FShowCursor)) = 0;
  if not Result then
    Exit;
  Opened := M;
  OpenedW := W;
  OpenedH := H;
  OpenedFPS := CaptureFPS;
end;

function TKvmMacCapture.CaptureSample(const M: TKvmMonitor; MaxW, MaxH: Integer;
  out Frame: TRgbFrame; out Seq, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  W, H, Status: Integer;
  Err: TBridgeError;
begin
  Frame := Default(TRgbFrame);
  Seq := 0;
  TimeNs := 0;
  Changed := False;
  if not OutputSize(M, MaxW, MaxH, W, H) then
    Exit(lsInvalid);
  if not Assigned(NativeOpen) then
    Exit(lsAgain);
  if (Handle <> nil) and ((W <> OpenedW) or (H <> OpenedH) or (CaptureFPS <> OpenedFPS) or
    (M.NativeID <> Opened.NativeID) or (M.PixelW <> Opened.PixelW) or
    (M.PixelH <> Opened.PixelH)) then
    CloseCapture;
  if (Handle = nil) and not OpenStream(M, W, H) then
  begin
    if Cancelled then
      Exit(lsDenied);
    Exit(lsFailed);
  end;
  // The first call only asks whether an unseen frame is waiting.
  Status := NativeRead(Handle, nil, 0, W, H, @Err[0], SizeOf(Err), SeenSequence, Seq, TimeNs);
  if Status = SckSameFrame then
  begin
    if (Cached.Width <> W) or (Cached.Height <> H) then
      Exit(lsAgain);
    Frame := Cached;
    Exit(lsOk);
  end;
  if Status = SckTooSmall then
  begin
    if not AllocateFrame(Frame, W, H) then
      Exit(lsInvalid);
    Status := NativeRead(Handle, Pointer(Frame.RGB), Length(Frame.RGB), W, H, @Err[0],
      SizeOf(Err), 0, Seq, TimeNs);
  end;
  if Status = SckSuspended then
  begin
    DropImage;
    Exit(lsSuspended);
  end;
  if Status < 0 then
  begin
    CloseCapture;
    Exit(lsFailed);
  end;
  if Status <> SckFrame then
    Exit(lsAgain);
  Changed := True;
  SeenSequence := Seq;
  FDamageCount := NativeDamage(Handle, Seq);
  Cached := Frame;
  Result := lsOk;
end;

{$IFNDEF KVM_STANDALONE}
initialization
  InitCriticalSection(SckLibraryLock);

finalization
  DoneCriticalSection(SckLibraryLock);
{$ENDIF}

end.
