unit kvm_capture_mac;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  ctypes, Dynlibs, kvm_frame, kvm_monitors, lazdesk.core, lazdesk.desktop
  {$IFDEF KVM_STANDALONE}, kvm_sck_static{$ENDIF};

type
  {$IFDEF KVM_STANDALONE}
  TKvmMacCancel = TKvmSckCancel;
  {$ELSE}
  TKvmMacCancel = function(Context: Pointer): cint; cdecl;
  {$ENDIF}
  TKvmMacCapture = class
  private
    Lib: TLibHandle;
  Handle: Pointer;
  SavedW, SavedH, SavedSourceW, SavedSourceH, SavedFPS: Integer;
  SavedDisplay: Cardinal;
  CaptureFPS: Integer;
  FRegion: TLdRect;
  FShowCursor: Boolean;
  FDamageCount: Integer;
  DamageCountNative: function(Hnd: Pointer; Seq: QWord): CInt; cdecl;
  Revocation: ILdDesktopRevocation;
  OpenStream: function(Display: Cardinal; W, H, FPS: CInt; out Hnd: Pointer; Error: PAnsiChar;
    Capacity: CInt; Cancel: TKvmMacCancel; Context: Pointer; X,Y,RW,RH,ShowCursor: cint): CInt; cdecl;
  ReadStream: function(Hnd: Pointer; RGB: Pointer; Capacity: csize_t; W, H: CInt; Error: PAnsiChar;
    ErrorCapacity: CInt; Seen: QWord; out Seq, TimeNs: QWord): CInt; cdecl;
  UpdateRate: function(Hnd: Pointer; FPS: CInt): CInt; cdecl;
  Cached: TRgbFrame;
  SeenSequence: QWord;
  CloseStream: procedure(Hnd: Pointer); cdecl;
  Available: function(Hnd: Pointer): CInt; cdecl;
  ProbeSession: function(Identity: PAnsiChar; Capacity: CInt): CInt; cdecl;
  public
    constructor Create(const Signal: ILdDesktopRevocation);
    function Cancelled: Boolean;
    destructor Destroy; override;
    function MacSessionState(out Identity: string): Integer;
    function CaptureSample(const M: TKvmMonitor; MaxW, MaxH: Integer; out Frame: TRgbFrame;
      out Seq, TimeNs: QWord; out Changed: Boolean): TLdStatus;
    function CheckMacCapture(out Reason: string): Boolean;
    procedure CloseCapture;
    procedure SetMacCaptureFPS(FPS: Integer);
    function MacCaptureState: Integer;
    function PermissionGranted: Boolean;
    property LastDamageCount: Integer read FDamageCount;
    procedure ConfigureSource(const Region: TLdRect; ShowCursor: Boolean);
  end;

implementation

uses
  SysUtils,
  kvm_quartz_api;

{$IFNDEF KVM_STANDALONE}
var
  SckLibrary: TLibHandle;
  SckLibraryLock: TRTLCriticalSection;
{$ENDIF}

function TKvmMacCapture.MacSessionState(out Identity: string): Integer;
var
  B: array[0..255] of AnsiChar;
begin
  Identity := '';
  Result := 0;
  if not Assigned(ProbeSession) then
    Exit;
  FillChar(B, SizeOf(B), 0);
  Result := ProbeSession(@B[0], SizeOf(B));
  Identity := string(PAnsiChar(@B[0]));
end;

function TKvmMacCapture.Cancelled: Boolean;
var Reason: string;
begin
  Result := (Revocation <> nil) and Revocation.Revoked(Reason);
end;

function SckCancelled(Context: Pointer): cint; cdecl;
begin
  Result := Ord((Context <> nil) and TKvmMacCapture(Context).Cancelled);
end;

constructor TKvmMacCapture.Create(const Signal: ILdDesktopRevocation);
begin
  inherited Create;
  Revocation := Signal;
  CaptureFPS := 15;
  FShowCursor := True; FDamageCount:=-1;
end;

procedure TKvmMacCapture.ConfigureSource(const Region: TLdRect; ShowCursor: Boolean);
begin
  CloseCapture;
  FRegion := Region;
  FShowCursor := ShowCursor;
end;

function TKvmMacCapture.PermissionGranted: Boolean;
begin
  Result := CGPreflightScreenCaptureAccess;
end;

function TKvmMacCapture.MacCaptureState: Integer;
begin
  Result := 1;
  if Assigned(Available) then
    Result := Available(Handle);
end;

procedure TKvmMacCapture.SetMacCaptureFPS(FPS: Integer);
begin
  if (FPS < 1) or (FPS > 60) then Exit;
  if (Handle <> nil) and (SavedFPS <> FPS) then
  begin
    if Assigned(UpdateRate) and (UpdateRate(Handle,FPS) = 0) then SavedFPS := FPS
    else CloseCapture;
  end;
  CaptureFPS := FPS;
end;

function TKvmMacCapture.CheckMacCapture(out Reason: string): Boolean;
begin
  Reason := '';
  Result := CGPreflightScreenCaptureAccess;
  if not Result then
  begin
    // Permission prompts must be initiated by the local UI, not a capture worker.
    Reason := 'Allow Screen Recording for LazDeskServer, then restart.';
    Exit;
  end;
  {$IFDEF KVM_STANDALONE}
  OpenStream := @KvmSckOpenConfigured;
  DamageCountNative:=@KvmSckDamageCount;
  ReadStream := @KvmSckReadSample;
  UpdateRate := @KvmSckRate;
  CloseStream := @KvmSckClose;
  Available := @KvmSckAvailable;
  ProbeSession := @KvmSckSession;
  Result := True;
  {$ELSE}
  if Lib = NilHandle then
  begin
    // Load only beside the executable, never from the current directory.
    EnterCriticalSection(SckLibraryLock);
    try
      if SckLibrary = NilHandle then
        SckLibrary := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'liblazdesk_sck.dylib');
      Lib := SckLibrary;
    finally
      LeaveCriticalSection(SckLibraryLock);
    end;
    if Lib <> NilHandle then
    begin
      Pointer(OpenStream) := GetProcedureAddress(Lib, 'kvm_sck_open_configured');
      Pointer(DamageCountNative):=GetProcedureAddress(Lib,'kvm_sck_damage_count');
      Pointer(ReadStream) := GetProcedureAddress(Lib, 'kvm_sck_read_sample');
      Pointer(UpdateRate) := GetProcedureAddress(Lib, 'kvm_sck_rate');
      Pointer(CloseStream) := GetProcedureAddress(Lib, 'kvm_sck_close');
      Pointer(Available) := GetProcedureAddress(Lib, 'kvm_sck_available');
      Pointer(ProbeSession) := GetProcedureAddress(Lib, 'kvm_sck_session');
    end;
  end;
  Result := (Lib <> NilHandle) and Assigned(OpenStream) and Assigned(ReadStream) and
    Assigned(CloseStream) and Assigned(Available) and Assigned(ProbeSession) and Assigned(UpdateRate);
  if not Result then
    Reason :=
      'Run native/macos/build.sh (macOS 12.3+, Xcode), then place liblazdesk_sck.dylib next to the server.';
  {$ENDIF}
end;

procedure TKvmMacCapture.CloseCapture;
begin
  if (Handle <> nil) and Assigned(CloseStream) then
    CloseStream(Handle);
  Handle := nil;
  FDamageCount:=-1;
  Cached := Default(TRgbFrame);
  SeenSequence := 0;
end;

function TKvmMacCapture.CaptureSample(const M: TKvmMonitor; MaxW, MaxH: Integer; out Frame: TRgbFrame;
  out Seq, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  W, H, Status, SW, SH: Integer;
  Err: array[0..511] of AnsiChar;
begin
  Frame := Default(TRgbFrame);
  Seq := 0; TimeNs := 0; Changed := False;
  Result := lsAgain;
  SW := M.PixelW; SH := M.PixelH;
  if FRegion.W>0 then
  begin
    if not ValidRect(FRegion,M.Bounds.W,M.Bounds.H) then Exit(lsInvalid);
    SW := Int64(M.PixelW)*FRegion.W div M.Bounds.W;
    SH := Int64(M.PixelH)*FRegion.H div M.Bounds.H;
  end;
  if not ScaledSize(SW,SH,MaxW,MaxH,W,H) then Exit(lsInvalid);
  if (Handle <> nil) and ((W <> SavedW) or (H <> SavedH) or (CaptureFPS <> SavedFPS) or
    (M.NativeID <> SavedDisplay) or (M.PixelW <> SavedSourceW) or (M.PixelH <> SavedSourceH)) then
    CloseCapture;
  FillChar(Err, SizeOf(Err), 0);
  if Handle = nil then
  begin
    if not Assigned(OpenStream) then
      Exit;
    if OpenStream(M.NativeID, W, H, CaptureFPS, Handle, @Err[0], SizeOf(Err), @SckCancelled, Self,FRegion.X,FRegion.Y,FRegion.W,FRegion.H,Ord(FShowCursor)) <> 0 then
    begin
      if Cancelled then Exit(lsDenied);
      Exit(lsFailed);
    end;
    SavedW := W;
    SavedH := H;
    SavedDisplay := M.NativeID;
    SavedSourceW := M.PixelW;
    SavedSourceH := M.PixelH;
    SavedFPS := CaptureFPS;
  end;
  Status := ReadStream(Handle,nil,0,W,H,@Err[0],SizeOf(Err),SeenSequence,Seq,TimeNs);
  if Status = 2 then
  begin
    if (Cached.Width <> W) or (Cached.Height <> H) then Exit(lsAgain);
    Frame := Cached;
    Exit(lsOk);
  end;
  if Status = -3 then
  begin
    if not AllocateFrame(Frame,W,H) then Exit(lsInvalid);
    Status := ReadStream(Handle,Pointer(Frame.RGB),Length(Frame.RGB),W,H,
      @Err[0],SizeOf(Err),0,Seq,TimeNs);
  end;
  if Status = -2 then
  begin
    FDamageCount:=-1;
    Cached := Default(TRgbFrame);
    SeenSequence := 0;
    Exit(lsSuspended);
  end;
  if Status < 0 then
  begin
    CloseCapture;
    Exit(lsFailed);
  end;
  if Status <> 1 then Exit(lsAgain);
  Changed := True;
  SeenSequence := Seq;
  FDamageCount:=-1;
  if Assigned(DamageCountNative) then FDamageCount:=DamageCountNative(Handle,Seq);
  Cached := Frame;
  Result := lsOk;
end;

destructor TKvmMacCapture.Destroy;
begin
  CloseCapture;
  // The shared bridge is process-lifetime: asynchronous OS completion
  // handlers must never execute code from an unloaded module.
  inherited Destroy;
end;

{$IFNDEF KVM_STANDALONE}
initialization
  InitCriticalSection(SckLibraryLock);
finalization
  DoneCriticalSection(SckLibraryLock);
{$ENDIF}
end.
