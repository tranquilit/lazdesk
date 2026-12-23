unit kvm_capture_x11;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  ctypes, Dynlibs, kvm_frame, kvm_monitors, kvm_x11_api;

type
  TKvmX11Capture = class
  private
    Image: PXImage;
    Shared: TXShmInfo;
    Attached, Marked: Boolean;
    ImageW, ImageH: Integer;
    ScaleMap: TKvmScaleMap;
    Embedded, SeparateCursor, FFastScaling: Boolean;
    Damage, Parts: CULong;
    DamageEvent: CInt;
    Cached: TRgbFrame;
    CachedX, CachedY: Integer;
    LastFull, RandREpochSeen: QWord;
    Changed: Boolean;
    procedure DropDamage(D: Pointer);
    function HasDamage(D: Pointer; Screen: Integer): Boolean;
    procedure DropImage(D: Pointer);
    function NewImage(D: Pointer; Screen, W, H, X, Y: Integer): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function CaptureRegionRgb(const M: TKvmMonitor; MaxW, MaxH: Integer; var Frame: TRgbFrame): Boolean;
    procedure CloseCapture;
    function CursorEmbedded: Boolean;
    function LastChanged: Boolean;
    function TopologyChanged: Boolean;
    procedure SetSeparateCursor(Enabled: Boolean);
    property FastScaling: Boolean read FFastScaling write FFastScaling;
  end;

function CheckX11Display(out Reason: string): Boolean;

implementation

uses
  SysUtils,
  kvm_x11_session,
  kvm_cursor_x11;

const
  ZPixmap = 2;
  IPC_CREAT = 512;
  IPC_RMID = 0;
  OWNER_RW = 384;

var
  // Xlib error handlers are process-wide; only used under the X11 lock.
  TrapError: Boolean;
  ExtensionsChecked: Boolean;
  DamageLib, FixesLib, RandRLib: TLibHandle;
  RandRChecked: Boolean;
  RandRDisplay: Pointer;
  RandRSession, RandREpoch: QWord;
  RandRBase: CInt;
  RandRQuery: function(D: Pointer; out EventBase, ErrorBase: CInt): CInt; cdecl;
  RandRSelect: procedure(D: Pointer; Window: CULong; Mask: CInt); cdecl;
  DamageQuery: function(D: Pointer; out EventBase, ErrorBase: CInt): CInt; cdecl;
  DamageVersion, FixesVersion: function(D: Pointer; var Major, Minor: CInt): CInt; cdecl;
  DamageCreate: function(D: Pointer; Drawable: CULong; Level: CInt): CULong; cdecl;
  DamageDestroy: procedure(D: Pointer; Id: CULong); cdecl;
  DamageSubtract: procedure(D: Pointer; Id, Repair, Parts: CULong); cdecl;
  RegionCreate: function(D, Rects: Pointer; Count: CInt): CULong; cdecl;
  RegionDestroy: procedure(D: Pointer; Region: CULong); cdecl;
  RegionFetch: function(D: Pointer; Region: CULong; out Count: CInt): Pointer; cdecl;

function XCheckTypedEvent(D: Pointer; EventType: CInt; Event: Pointer): CInt; cdecl;
  external 'libX11.so.6';

procedure InitDamage;
begin
  if ExtensionsChecked then Exit;
  ExtensionsChecked := True;
  DamageLib := X11ExtensionLibrary('libXdamage.so.1');
  FixesLib := X11ExtensionLibrary('libXfixes.so.3');
  if (DamageLib = NilHandle) or (FixesLib = NilHandle) then Exit;
  Pointer(DamageQuery) := GetProcedureAddress(DamageLib,'XDamageQueryExtension');
  Pointer(DamageVersion) := GetProcedureAddress(DamageLib,'XDamageQueryVersion');
  Pointer(FixesVersion) := GetProcedureAddress(FixesLib,'XFixesQueryVersion');
  Pointer(DamageCreate) := GetProcedureAddress(DamageLib,'XDamageCreate');
  Pointer(DamageDestroy) := GetProcedureAddress(DamageLib,'XDamageDestroy');
  Pointer(DamageSubtract) := GetProcedureAddress(DamageLib,'XDamageSubtract');
  Pointer(RegionCreate) := GetProcedureAddress(FixesLib,'XFixesCreateRegion');
  Pointer(RegionDestroy) := GetProcedureAddress(FixesLib,'XFixesDestroyRegion');
  Pointer(RegionFetch) := GetProcedureAddress(FixesLib,'XFixesFetchRegion');
end;

constructor TKvmX11Capture.Create;
begin
  inherited Create;
  Shared.shmid := -1;
end;

destructor TKvmX11Capture.Destroy;
begin
  CloseCapture;
  inherited Destroy;
end;

procedure TKvmX11Capture.SetSeparateCursor(Enabled: Boolean);
begin
  SeparateCursor := Enabled;
  Embedded := False;
end;

function TKvmX11Capture.CursorEmbedded: Boolean;
begin
  Result := Embedded;
end;

function CaptureError(D, E: Pointer): CInt; cdecl;
begin
  TrapError := True;
  Result := 0;
end;

function TKvmX11Capture.TopologyChanged: Boolean;
var
  D: Pointer;
  E, I: CInt;
  Gen: QWord;
  Event: array[0..23] of CLong;
  OldHandler: TXErrorHandler;
begin
  Result := False;
  D := LockX11;
  try
    if D = nil then Exit;
    if not RandRChecked then
    begin
      RandRChecked := True;
      RandRLib := X11ExtensionLibrary('libXrandr.so.2');
      if RandRLib <> NilHandle then
      begin
        Pointer(RandRQuery) := GetProcedureAddress(RandRLib,'XRRQueryExtension');
        Pointer(RandRSelect) := GetProcedureAddress(RandRLib,'XRRSelectInput');
      end;
    end;
    if not Assigned(RandRQuery) or not Assigned(RandRSelect) then Exit;
    Gen := X11SessionGeneration;
    if (RandRDisplay <> D) or (RandRSession <> Gen) then
    begin
      if RandRQuery(D,RandRBase,E) = 0 then Exit;
      TrapError := False;
      OldHandler := XSetErrorHandler(@CaptureError);
      try
        RandRSelect(D,XRootWindow(D,XDefaultScreen(D)),1 or 2 or 4 or 8);
        XSync(D,0);
      finally
        XSetErrorHandler(OldHandler);
      end;
      if TrapError then Exit;
      RandRDisplay := D;
      RandRSession := Gen;
      Inc(RandREpoch);
    end;
    for I := 1 to 64 do
    begin
      if XCheckTypedEvent(D,RandRBase,@Event[0]) <> 0 then Inc(RandREpoch)
      else if XCheckTypedEvent(D,RandRBase+1,@Event[0]) <> 0 then Inc(RandREpoch)
      else Break;
    end;
    Result := RandREpochSeen <> RandREpoch;
    RandREpochSeen := RandREpoch;
  finally
    UnlockX11;
  end;
end;

function TKvmX11Capture.LastChanged: Boolean;
begin
  Result := Changed;
end;

procedure TKvmX11Capture.DropDamage(D: Pointer);
var OldHandler: TXErrorHandler;
begin
  Cached := Default(TRgbFrame);
  LastFull := 0;
  if (Damage = 0) and (Parts = 0) then Exit;
  OldHandler := XSetErrorHandler(@CaptureError);
  try
    if Damage <> 0 then DamageDestroy(D,Damage);
    if Parts <> 0 then RegionDestroy(D,Parts);
    XSync(D,0);
  finally
    XSetErrorHandler(OldHandler);
  end;
  Damage := 0;
  Parts := 0;
end;

// XDamage is a hint, not an authorization decision or proof of unchanged
// compositor output. Periodic full reads remain mandatory.
function TKvmX11Capture.HasDamage(D: Pointer; Screen: Integer): Boolean;
var
  Err, N, I, Major, Minor: CInt;
  OldHandler: TXErrorHandler;
  Rects: Pointer;
  Event: array[0..23] of CLong;
begin
  Result := True;
  InitDamage;
  if not Assigned(DamageQuery) or not Assigned(DamageVersion) or not Assigned(FixesVersion) or
     not Assigned(DamageCreate) or
     not Assigned(DamageDestroy) or not Assigned(DamageSubtract) or
     not Assigned(RegionCreate) or not Assigned(RegionDestroy) or not Assigned(RegionFetch) then Exit;
  TrapError := False;
  OldHandler := XSetErrorHandler(@CaptureError);
  try
    if Damage = 0 then
    begin
      if DamageQuery(D,DamageEvent,Err) = 0 then Exit;
      Major := 1; Minor := 1;
      if DamageVersion(D,Major,Minor) = 0 then Exit;
      Major := 5; Minor := 0;
      if (FixesVersion(D,Major,Minor) = 0) or (Major < 2) then Exit;
      Damage := DamageCreate(D,XRootWindow(D,Screen),3); // NonEmpty
      Parts := RegionCreate(D,nil,0);
      XSync(D,0);
      if TrapError or (Damage = 0) or (Parts = 0) then Exit;
    end;
    DamageSubtract(D,Damage,0,Parts);
    N := -1;
    Rects := RegionFetch(D,Parts,N);
    if Rects <> nil then XFree(Rects);
    for I := 1 to 64 do
      if XCheckTypedEvent(D,DamageEvent,@Event[0]) = 0 then Break;
    XSync(D,0);
    if not TrapError and (N = 0) then Result := False;
  finally
    XSetErrorHandler(OldHandler);
  end;
end;

procedure TKvmX11Capture.DropImage(D: Pointer);
begin
  if Attached then
  begin
    XShmDetach(D, Shared);
    XSync(D, 0);
  end;
  if Image <> nil then
  begin
    // XDestroyImage must NOT free an shmat() address with libc free().
    if Shared.shmaddr <> nil then
      Image^.data := nil;
    XDestroyImage(Image);
    Image := nil;
  end;
  if Shared.shmaddr <> nil then
    shmdt(Shared.shmaddr);
  if (Shared.shmid >= 0) and not Marked then
    shmctl(Shared.shmid, IPC_RMID, nil);
  FillChar(Shared, SizeOf(Shared), 0);
  Shared.shmid := -1;
  Attached := False;
  Marked := False;
  ImageW := 0;
  ImageH := 0;
end;

procedure TKvmX11Capture.CloseCapture;
var
  D: Pointer;
begin
  if (Image = nil) and (Damage = 0) and (Parts = 0) then Exit;
  D := LockX11;
  try
    if D <> nil then
    begin
      DropDamage(D);
      DropImage(D);
    end;
  finally
    UnlockX11;
  end;
end;

function CheckX11Display(out Reason: string): Boolean;
var
  D: Pointer;
begin
  Reason := '';
  if LowerCase(GetEnvironmentVariable('XDG_SESSION_TYPE')) = 'wayland' then
  begin
    Reason := 'Wayland capture is unavailable: use an Xorg/X11 session.';
    Exit(False);
  end;
  if GetEnvironmentVariable('DISPLAY') = '' then
  begin
    Reason := 'DISPLAY is unset: run from the X11 graphical session.';
    Exit(False);
  end;
  D := LockX11;
  try
    Result := D <> nil;
    if not Result then
      Reason := 'XOpenDisplay failed: DISPLAY/XAUTHORITY.';
  finally
    UnlockX11;
  end;
end;

function TKvmX11Capture.NewImage(D: Pointer; Screen, W, H, X, Y: Integer): Boolean;
var
  OldHandler: TXErrorHandler;
  Size: QWord;
begin
  Result := False;
  DropImage(D);
  if (W < 1) or (H < 1) or (QWord(W) * QWord(H) * 4 > 64 * 1024 * 1024) then
    Exit;
  if XShmQueryExtension(D) <> 0 then
  begin
    Image := XShmCreateImage(D, XDefaultVisual(D, Screen), XDefaultDepth(D, Screen), ZPixmap, nil,
      Shared, W, H);
    if Image <> nil then
    begin
      Size := QWord(Image^.bytes_per_line) * QWord(H);
      if (Image^.bytes_per_line > 0) and (Size <= 64 * 1024 * 1024) then
        Shared.shmid := shmget(0, Size, IPC_CREAT or OWNER_RW);
      if Shared.shmid >= 0 then
      begin
        Shared.shmaddr := shmat(Shared.shmid, nil, 0);
        if Shared.shmaddr = Pointer(PtrInt(-1)) then
          Shared.shmaddr := nil;
        if Shared.shmaddr <> nil then
        begin
          Image^.data := Shared.shmaddr;
          Shared.readOnly := 0;
          // Trap asynchronous BadAccess (remote X server / container IPC).
          // All Xlib use in this console server holds the same global lock.
          XSync(D, 0);
          TrapError := False;
          OldHandler := XSetErrorHandler(@CaptureError);
          try
            Attached := XShmAttach(D, Shared) <> 0;
            XSync(D, 0);
            Attached := Attached and not TrapError;
          finally
            XSetErrorHandler(OldHandler);
          end;
          if Attached then
            Marked := shmctl(Shared.shmid, IPC_RMID, nil) = 0;
        end;
      end;
    end;
  end;
  if not Attached then
  begin
    DropImage(D);
    XSync(D, 0);
    TrapError := False;
    OldHandler := XSetErrorHandler(@CaptureError);
    try
      Image := XGetImage(D, XRootWindow(D, Screen), X, Y, W, H, not CULong(0), ZPixmap);
      XSync(D, 0);
    finally
      XSetErrorHandler(OldHandler);
    end;
    if TrapError then
    begin
      DropImage(D);
      Exit;
    end;
  end;
  Result := Image <> nil;
  if Result then
  begin
    ImageW := W;
    ImageH := H;
  end;
end;

function ExtractChannel(Pixel, Mask: CULong): Byte;
var
  Shift: Integer;
  MaxComponent: CULong;
begin
  Result := 0;
  if Mask = 0 then
    Exit;
  Shift := 0;
  while ((Mask shr Shift) and 1) = 0 do
    Inc(Shift);
  MaxComponent := Mask shr Shift;
  Result := Byte((QWord((Pixel and Mask) shr Shift) * 255 + (MaxComponent div 2)) div MaxComponent);
end;

function ReadPixel(Img: PXImage; X, Y: Integer): CULong;
var
  N, I: Integer;
  P: PByte;
begin
  Result := 0;
  N := Img^.bits_per_pixel div 8;
  if not (Img^.bits_per_pixel in [16, 24, 32]) then
    Exit(XGetPixel(Img, X, Y));
  P := PByte(PtrUInt(Img^.data) + PtrUInt(Y) * PtrUInt(Img^.bytes_per_line) +
    PtrUInt(X) * PtrUInt(N));
  if Img^.byte_order = 0 then
    for I := 0 to N - 1 do
      Result := Result or (CULong(P[I]) shl (I * 8))
    else
      for I := 0 to N - 1 do
        Result := (Result shl 8) or P[I];
end;

function TKvmX11Capture.CaptureRegionRgb(const M: TKvmMonitor; MaxW, MaxH: Integer; var Frame: TRgbFrame): Boolean;
var
  D: Pointer;
  Screen, W, H, X, Y, SX, SY, At, SX1,SY1,C: Integer;
  FX,FY,WX,WY,U,V:QWord;
  P00,P01,P10,P11:PByte;
  Pixel: CULong;
  P, SrcLine, DstLine: PByte;
  Fast: Boolean;
  OldHandler: TXErrorHandler;
begin
  Result := False;
  if not ScaledSize(M.Bounds.W, M.Bounds.H, MaxW, MaxH, W, H) then
    Exit;
  D := LockX11;
  try
    if D = nil then
      Exit;
    Screen := XDefaultScreen(D);
    if SeparateCursor and not HasDamage(D,Screen) and
       (LastFull <> 0) and (GetTickCount64-LastFull < 200) and
       (Cached.Width = W) and (Cached.Height = H) and (CachedX = M.Bounds.X) and
       (CachedY = M.Bounds.Y) and (ImageW = M.Bounds.W) and (ImageH = M.Bounds.H) then
    begin
      Frame := Cached;
      Changed := False;
      Exit(True);
    end;
    if (Image = nil) or (ImageW <> M.Bounds.W) or (ImageH <> M.Bounds.H) then
      if not NewImage(D, Screen, M.Bounds.W, M.Bounds.H, M.Bounds.X, M.Bounds.Y) then
        Exit;
    // A pre-capture XSync adds an avoidable X11 roundtrip.
    // The post-capture sync below is kept for error detection.
    TrapError := False;
    OldHandler := XSetErrorHandler(@CaptureError);
    try
      if Attached then
        Result := XShmGetImage(D, XRootWindow(D, Screen), Image, M.Bounds.X, M.Bounds.Y,
          not CULong(0)) <> 0
      else
        Result := XGetSubImage(D, XRootWindow(D, Screen), M.Bounds.X, M.Bounds.Y, M.Bounds.W,
          M.Bounds.H, not CULong(0), ZPixmap, Image, 0, 0) <> nil;
      XSync(D, 0);
      Result := Result and not TrapError;
    finally
      XSetErrorHandler(OldHandler);
    end;
    if not Result then
    begin
      DropDamage(D);
      DropImage(D);
      Exit;
    end;
    Result := False;
    if (Image^.data = nil) or (Image^.bytes_per_line <= 0) then
      Exit;
    if not AllocateFrame(Frame, W, H) then
      Exit;
    Fast := (Image^.bits_per_pixel = 32) and (Image^.byte_order = 0) and
      (Image^.red_mask = $ff0000) and (Image^.green_mask = $00ff00) and
      (Image^.blue_mask = $0000ff);
    // Most desktop sessions capture at native resolution. Avoid millions
    // of 64-bit scaling divisions on this common BGRA/X11 path.
    if Fast and (W = M.Bounds.W) and (H = M.Bounds.H) and (Image^.bytes_per_line >= W * 4) then
    begin
      for Y := 0 to H - 1 do
      begin
        SrcLine := PByte(PtrUInt(Image^.data) + PtrUInt(Y) * PtrUInt(Image^.bytes_per_line));
        DstLine := PByte(@Frame.RGB[Y * W * 3 + 1]);
        for X := 0 to W - 1 do
        begin
          DstLine[0] := SrcLine[2];
          DstLine[1] := SrcLine[1];
          DstLine[2] := SrcLine[0];
          Inc(SrcLine, 4);
          Inc(DstLine, 3);
        end;
      end;
    end
    else if Fast and not FFastScaling and (Image^.bytes_per_line>=M.Bounds.W*4) then
    begin
      // Centre-aligned fixed-point bilinear filter over the mapped XImage.
      for Y:=0 to H-1 do
      begin
        FY:=QWord(2*Y+1)*M.Bounds.H*32768 div H;
        if FY>32768 then Dec(FY,32768) else FY:=0;
        if FY>QWord(M.Bounds.H-1)*65536 then FY:=QWord(M.Bounds.H-1)*65536;
        SY:=FY shr 16; SY1:=SY; if SY1<M.Bounds.H-1 then Inc(SY1); WY:=FY and 65535;
        for X:=0 to W-1 do
        begin
          FX:=QWord(2*X+1)*M.Bounds.W*32768 div W;
          if FX>32768 then Dec(FX,32768) else FX:=0;
          if FX>QWord(M.Bounds.W-1)*65536 then FX:=QWord(M.Bounds.W-1)*65536;
          SX:=FX shr 16; SX1:=SX; if SX1<M.Bounds.W-1 then Inc(SX1); WX:=FX and 65535;
          P00:=PByte(Image^.data)+PtrUInt(SY)*Image^.bytes_per_line+SX*4;
          P10:=PByte(Image^.data)+PtrUInt(SY)*Image^.bytes_per_line+SX1*4;
          P01:=PByte(Image^.data)+PtrUInt(SY1)*Image^.bytes_per_line+SX*4;
          P11:=PByte(Image^.data)+PtrUInt(SY1)*Image^.bytes_per_line+SX1*4;
          At:=(Y*W+X)*3+1;
          for C:=0 to 2 do
          begin
            U:=P00[2-C]*(65536-WX)+P10[2-C]*WX;
            V:=P01[2-C]*(65536-WX)+P11[2-C]*WX;
            Frame.RGB[At+C]:=AnsiChar((U*(65536-WY)+V*WY+$80000000) shr 32);
          end;
        end;
      end;
    end
    else
    begin
      if not PrepareScaleMap(M.Bounds.W, M.Bounds.H, W, H, ScaleMap) then
        Exit;
      for Y := 0 to H - 1 do
      begin
        SY := ScaleMap.Y[Y];
        for X := 0 to W - 1 do
        begin
          SX := ScaleMap.X[X];
          At := (Y * W + X) * 3 + 1;
          if Fast then
          begin
            P := PByte(PtrUInt(Image^.data) + PtrUInt(SY) * PtrUInt(Image^.bytes_per_line) +
              PtrUInt(SX) * 4);
            Frame.RGB[At] := AnsiChar(P[2]);
            Frame.RGB[At + 1] := AnsiChar(P[1]);
            Frame.RGB[At + 2] := AnsiChar(P[0]);
          end
          else
          begin
            Pixel := ReadPixel(Image, SX, SY);
            Frame.RGB[At] := AnsiChar(ExtractChannel(Pixel, Image^.red_mask));
            Frame.RGB[At + 1] := AnsiChar(ExtractChannel(Pixel, Image^.green_mask));
            Frame.RGB[At + 2] := AnsiChar(ExtractChannel(Pixel, Image^.blue_mask));
          end;
        end;
      end;
    end;
    Embedded := False;
    if not SeparateCursor then
      Embedded := DrawX11Cursor(D, M, Frame);
    Changed := (Cached.Width <> W) or (Cached.Height <> H) or
      (CachedX <> M.Bounds.X) or (CachedY <> M.Bounds.Y) or (Cached.RGB <> Frame.RGB);
    if not Changed then Frame := Cached;
    Cached := Frame;
    CachedX := M.Bounds.X;
    CachedY := M.Bounds.Y;
    LastFull := GetTickCount64;
    Result := True;
  finally
    UnlockX11;
  end;
end;

end.
