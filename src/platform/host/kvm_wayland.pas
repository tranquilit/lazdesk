unit kvm_wayland;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  ctypes,
  Dynlibs,
  kvm_frame,
  lazdesk.core,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.capture
  {$IFDEF KVM_STATIC_PORTAL},
  kvm_portal_static
  {$ENDIF};

const
  /// Most outputs accepted from one consent dialog (same limit in the bridge).
  KVM_PORTAL_STREAMS = 4;

type
  {$IFNDEF KVM_STATIC_PORTAL}
  TKvmPortalCancel = function(Context: Pointer): CInt; cdecl;
  {$ENDIF}

  /// Last image delivered by one PipeWire stream.
  TKvmPortalStream = record
    Frame: TRgbFrame;
    Seen, Geometry, TimeNs: QWord;
    MaxW, MaxH: Integer;
    Cursor: TLdCursor;
    DamageCount: Integer;
    /// Sequence already merged in the montage of several streams.
    Merged: QWord;
  end;
  PKvmPortalStream = ^TKvmPortalStream;

  /// Owner of one portal session: consent, PipeWire streams and input.
  // Every method belongs to the capture thread.
  TKvmWaylandCapture = class
  private
    Lib: TLibHandle;
    Handle: Pointer;
    Active: Boolean;
    StartupRevocation: ILdDesktopRevocation;
    Streams: array[0..KVM_PORTAL_STREAMS - 1] of TKvmPortalStream;
    Montage: TRgbFrame;
    MontageSequence, MontageGeometry: QWord;
    FLayout: TLdDisplayLayout;
    FCursorMode: Integer;
    FCursor: TLdCursor;
    FDamageCount: Integer;
    // Bridge entry points: all of them are bound once Handle is not nil.
    NativeOpen: function(Control, FPS: CInt; out H: Pointer; Err: PAnsiChar; Cap: CInt;
      Cancel: TKvmPortalCancel; Context: Pointer; Multiple, CursorMode, RX, RY, RW, RH,
      FastScaling: CInt): CInt; cdecl;
    NativeClose: procedure(H: Pointer); cdecl;
    NativeAlive: function(H: Pointer): CInt; cdecl;
    NativeActive: procedure(H: Pointer; Enabled: CInt); cdecl;
    NativeRate: procedure(H: Pointer; FPS: CInt); cdecl;
    NativeGeometry: function(H: Pointer): QWord; cdecl;
    NativeCount: function(H: Pointer): CInt; cdecl;
    NativeAt: function(H: Pointer; Index: CInt): Pointer; cdecl;
    NativeRead: function(H, Dst: Pointer; Cap: csize_t; MaxW, MaxH: CInt; out W, Y: CInt;
      Err: PAnsiChar; ErrCap: CInt; Seen: QWord; out Seq, Geometry, TimeNs: QWord): CInt; cdecl;
    NativeCursor: function(H: Pointer; Seq: QWord; W, Ht: CInt; out NX, NY, CW, CH, HX, HY: Word;
      out Rev: Cardinal; Pixels: Pointer; Cap: csize_t): CInt; cdecl;
    NativeDamage: function(H: Pointer; Seq: QWord): CInt; cdecl;
    NativeStats: function(H, OutData: Pointer; Cap: CInt): CInt; cdecl;
    NativeMouse: function(H: Pointer; Action, Button: CInt; X, Y: Word): CInt; cdecl;
    NativeKey: function(H: Pointer; Sym: CUInt; Down: CInt): CInt; cdecl;
    NativeWheelAxis: function(H: Pointer; Steps, Axis: CInt): CInt; cdecl;
    function BindBridge(out Reason: string): Boolean;
    function ReadCursor(Stream: Pointer; Seq: QWord; W, H: Integer): TLdCursor;
    function ReadStream(Index, MaxW, MaxH: Integer; out Frame: TRgbFrame;
      out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
    function ReadMontage(Count, MaxW, MaxH: Integer; Geometry: QWord; out Frame: TRgbFrame;
      out Seq: QWord; out Changed: Boolean): TLdStatus;
    procedure ClearCache;
  public
    destructor Destroy; override;
    function OpenWayland(Control: Boolean; FPS: Integer; out Reason: string;
      const Revocation: ILdDesktopRevocation; Multiple: Boolean; CursorMode: Integer;
      const Region: TLdRect; FastScaling: Boolean): Boolean;
    property Layout: TLdDisplayLayout read FLayout;
    property LastCursor: TLdCursor read FCursor;
    property LastDamageCount: Integer read FDamageCount;
    function SourceStats: TLdCaptureSourceMetricsArray;
    function CaptureWaylandSample(MaxW, MaxH: Integer; out Frame: TRgbFrame;
      out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
    function WaylandGeometry: QWord;
    procedure SetWaylandRate(FPS: Integer);
    function WaylandAlive: Boolean;
    procedure PauseWayland;
    procedure CloseWayland;
    procedure WaylandMouse(Action, Button: Byte; X, Y: Word);
    procedure WaylandKey(Pressed: Boolean; VKey: Word);
    procedure WaylandText(CodePoint: Cardinal);
    procedure WaylandWheel(Notches: SmallInt; Horizontal: Boolean = False);
    function Cancelled: Boolean;
  end;

implementation

uses
  SysUtils,
  Math,
  kvm_keysym,
  kvm_wire;

const
  PortalAbi = 3;
  // Results of kvm_portal_read_sample.
  PortalFrame = 1;
  PortalSameFrame = 2;  // the frame already seen by the caller is still current
  PortalEmpty = 0;
  PortalTooSmall = -2;  // W and H hold the size to allocate
  PortalPaused = -3;
  PortalClosed = -4;
  // Cursor metadata mode of the ScreenCast portal.
  PortalCursorMetadata = 4;
  ISOLevel3Shift = $fe03;
  // Attempts to follow a producer that changes size between probe and copy.
  ReadAttempts = 4;

type
  TBridgeError = array[0..511] of AnsiChar;

function StartupCancelled(Context: Pointer): CInt; cdecl;
begin
  Result := Ord((Context <> nil) and TKvmWaylandCapture(Context).Cancelled);
end;

// Result of a read that returned no pixels.
function EmptyStatus(Native: CInt): TLdStatus;
begin
  case Native of
    PortalEmpty: Result := lsAgain;
    PortalPaused: Result := lsSuspended;
    PortalClosed: Result := lsDenied;
  else
    Result := lsFailed;
  end;
end;

function TKvmWaylandCapture.Cancelled: Boolean;
var
  Reason: string;
begin
  Result := (StartupRevocation <> nil) and StartupRevocation.Revoked(Reason);
end;

{$IF defined(KVM_STATIC_PORTAL)}
function TKvmWaylandCapture.BindBridge(out Reason: string): Boolean;
begin
  Reason := '';
  Result := KvmPortalAbi = PortalAbi;
  if not Result then
  begin
    Reason := 'Incompatible built-in portal ABI';
    Exit;
  end;
  NativeOpen := @KvmPortalOpenConfigured;
  NativeClose := @KvmPortalClose;
  NativeAlive := @KvmPortalAlive;
  NativeActive := @KvmPortalActive;
  NativeRate := @KvmPortalRate;
  NativeGeometry := @KvmPortalGeometry;
  NativeCount := @KvmPortalStreamCount;
  NativeAt := @KvmPortalStreamAt;
  NativeRead := @KvmPortalReadSample;
  NativeCursor := @KvmPortalCursor;
  NativeDamage := @KvmPortalDamageCount;
  NativeStats := @KvmPortalStats;
  NativeMouse := @KvmPortalMouse;
  NativeKey := @KvmPortalKey;
  NativeWheelAxis := @KvmPortalWheelAxis;
end;
{$ELSEIF defined(KVM_STANDALONE)}
function TKvmWaylandCapture.BindBridge(out Reason: string): Boolean;
begin
  Reason := 'Wayland is not included in this standalone profile. ' +
    'Rebuild with --with-portal; the default build targets X11.';
  Result := False;
end;
{$ELSE}
function TKvmWaylandCapture.BindBridge(out Reason: string): Boolean;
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
    Lib := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'liblazdesk_portal.so');
  if Lib = NilHandle then
  begin
    Reason := 'Run native/linux/build.sh and place liblazdesk_portal.so next to the server.';
    Exit;
  end;
  Pointer(Abi) := Symbol('kvm_portal_abi');
  if not Assigned(Abi) then
  begin
    Reason := 'Portal bridge has no ABI version';
    Exit;
  end;
  if Abi() <> PortalAbi then
  begin
    Reason := 'Incompatible portal bridge ABI';
    Exit;
  end;
  Pointer(NativeOpen) := Symbol('kvm_portal_open_configured');
  Pointer(NativeClose) := Symbol('kvm_portal_close');
  Pointer(NativeAlive) := Symbol('kvm_portal_alive');
  Pointer(NativeActive) := Symbol('kvm_portal_active');
  Pointer(NativeRate) := Symbol('kvm_portal_rate');
  Pointer(NativeGeometry) := Symbol('kvm_portal_geometry');
  Pointer(NativeCount) := Symbol('kvm_portal_stream_count');
  Pointer(NativeAt) := Symbol('kvm_portal_stream_at');
  Pointer(NativeRead) := Symbol('kvm_portal_read_sample');
  Pointer(NativeCursor) := Symbol('kvm_portal_cursor');
  Pointer(NativeDamage) := Symbol('kvm_portal_damage_count');
  Pointer(NativeStats) := Symbol('kvm_portal_stats');
  Pointer(NativeMouse) := Symbol('kvm_portal_pointer');
  Pointer(NativeKey) := Symbol('kvm_portal_key');
  Pointer(NativeWheelAxis) := Symbol('kvm_portal_wheel_axis');
  Result := Missing = '';
  if not Result then
    Reason := 'Incomplete portal bridge: missing ' + Missing;
end;
{$ENDIF}

function TKvmWaylandCapture.OpenWayland(Control: Boolean; FPS: Integer; out Reason: string;
  const Revocation: ILdDesktopRevocation; Multiple: Boolean; CursorMode: Integer;
  const Region: TLdRect; FastScaling: Boolean): Boolean;
var
  Err: TBridgeError;
begin
  Reason := '';
  if Handle <> nil then
    Exit(True);
  if not BindBridge(Reason) then
    Exit(False);
  FillChar(Err, SizeOf(Err), 0);
  WriteLn(StdErr, '[portal] Allow screen sharing locally',
    ' and, if prompted, keyboard and mouse access. Timeout: 120 s per dialog.');
  FCursorMode := CursorMode;
  StartupRevocation := Revocation;
  try
    Result := NativeOpen(Ord(Control), FPS, Handle, @Err[0], SizeOf(Err), @StartupCancelled, Self,
      Ord(Multiple), CursorMode, Region.X, Region.Y, Region.W, Region.H, Ord(FastScaling)) = 0;
  finally
    StartupRevocation := nil;
  end;
  if not Result then
    Reason := string(PAnsiChar(@Err[0]));
  Active := Result;
  if Result then
    PauseWayland;
end;

function TKvmWaylandCapture.WaylandAlive: Boolean;
begin
  Result := (Handle <> nil) and (NativeAlive(Handle) <> 0);
end;

procedure TKvmWaylandCapture.PauseWayland;
begin
  if Active and (Handle <> nil) then
    NativeActive(Handle, 0);
  Active := False;
  ClearCache;
end;

procedure TKvmWaylandCapture.CloseWayland;
begin
  if Handle <> nil then
    NativeClose(Handle);
  Handle := nil;
  Active := False;
  ClearCache;
end;

procedure TKvmWaylandCapture.ClearCache;
var
  I: Integer;
begin
  Montage := Default(TRgbFrame);
  MontageGeometry := 0;
  FLayout := Default(TLdDisplayLayout);
  FCursor := Default(TLdCursor);
  FDamageCount := -1;
  for I := Low(Streams) to High(Streams) do
    Streams[I] := Default(TKvmPortalStream);
end;

function TKvmWaylandCapture.SourceStats: TLdCaptureSourceMetricsArray;
var
  N: Integer;
begin
  Result := nil;
  if Handle = nil then
    Exit;
  SetLength(Result, KVM_PORTAL_STREAMS);
  N := NativeStats(Handle, @Result[0], Length(Result));
  if (N < 1) or (N > Length(Result)) then
    N := 0;
  SetLength(Result, N);
end;

function TKvmWaylandCapture.WaylandGeometry: QWord;
begin
  Result := 0;
  if Handle <> nil then
    Result := NativeGeometry(Handle);
end;

procedure TKvmWaylandCapture.SetWaylandRate(FPS: Integer);
begin
  if Handle <> nil then
    NativeRate(Handle, FPS);
end;

// Cursor metadata of the image just copied; W and H are its transmitted size.
function TKvmWaylandCapture.ReadCursor(Stream: Pointer; Seq: QWord; W, H: Integer): TLdCursor;
var
  Value: TLdCursor;
  Status: CInt;
begin
  Result := Default(TLdCursor);
  if FCursorMode <> PortalCursorMetadata then
    Exit;
  Value := Default(TLdCursor);
  SetLength(Value.PremultipliedBGRA, LDMaxCursorSide * LDMaxCursorSide * 4);
  Status := NativeCursor(Stream, Seq, W, H, Value.X, Value.Y, Value.Width, Value.Height,
    Value.HotX, Value.HotY, Value.ShapeRevision, Pointer(Value.PremultipliedBGRA),
    Length(Value.PremultipliedBGRA));
  if Status = 0 then
    Result.VisibilityKnown := True;  // hidden
  if (Status <> 1) or (Value.Width > LDMaxCursorSide) or (Value.Height > LDMaxCursorSide) then
    Exit;
  SetLength(Value.PremultipliedBGRA, Integer(Value.Width) * Value.Height * 4);
  Value.Visible := True;
  Value.VisibilityKnown := True;
  Value.PositionKnown := True;
  if ValidCursor(Value) then
    Result := Value;
end;

// Read the newest image of one stream, or its cached image when it is current.
function TKvmWaylandCapture.ReadStream(Index, MaxW, MaxH: Integer; out Frame: TRgbFrame;
  out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  Stream: PKvmPortalStream;
  Native: Pointer;
  Image: TRgbFrame;
  W, H, Status: CInt;
  Attempt: Integer;
  LastSeen: QWord;
  Err: TBridgeError;
begin
  Frame := Default(TRgbFrame);
  Seq := 0;
  Geometry := 0;
  TimeNs := 0;
  Changed := False;
  if not WaylandAlive then
    Exit(lsDenied);
  if (MaxW < 1) or (MaxH < 1) or (MaxW > KVM_MAX_FRAME_SIDE) or (MaxH > KVM_MAX_FRAME_SIDE) then
    Exit(lsInvalid);
  Native := NativeAt(Handle, Index);
  if Native = nil then
    Exit(lsDenied);
  Stream := @Streams[Index];
  LastSeen := 0;
  if (Stream^.MaxW = MaxW) and (Stream^.MaxH = MaxH) then
    LastSeen := Stream^.Seen;
  Image := Default(TRgbFrame);
  for Attempt := 1 to ReadAttempts do
  begin
    W := 0;
    H := 0;
    Status := NativeRead(Native, Pointer(Image.RGB), Length(Image.RGB), MaxW, MaxH, W, H,
      @Err[0], SizeOf(Err), LastSeen, Seq, Geometry, TimeNs);
    case Status of
      PortalTooSmall:
        if not AllocateFrame(Image, W, H) then
          Exit(lsInvalid);
      PortalSameFrame:
        begin
          if (Stream^.Seen <> Seq) or (Stream^.Geometry <> Geometry) or
            (Stream^.Frame.Width <> W) or (Stream^.Frame.Height <> H) then
            Exit(lsAgain);
          Frame := Stream^.Frame;
          TimeNs := Stream^.TimeNs;
          Exit(lsOk);
        end;
      PortalFrame:
        begin
          if (W <> Image.Width) or (H <> Image.Height) then
          begin
            // The producer changed geometry between the probe and copy.
            // Never interpret a differently sized buffer as the previous image.
            Image := Default(TRgbFrame);
            if not AllocateFrame(Image, W, H) then
              Exit(lsInvalid);
            Continue;
          end;
          Changed := Seq <> Stream^.Seen;
          Stream^.Seen := Seq;
          Stream^.Geometry := Geometry;
          Stream^.TimeNs := TimeNs;
          Stream^.MaxW := MaxW;
          Stream^.MaxH := MaxH;
          Stream^.Frame := Image;
          Stream^.DamageCount := NativeDamage(Native, Seq);
          Stream^.Cursor := ReadCursor(Native, Seq, W, H);
          Frame := Image;
          Exit(lsOk);
        end;
    else
      if Status = PortalPaused then
      begin
        Stream^.Frame := Default(TRgbFrame);
        Stream^.Seen := 0;
      end;
      Exit(EmptyStatus(Status));
    end;
  end;
  Result := lsAgain;
end;

// Place the streams side by side, scaled together within the output limits.
function TKvmWaylandCapture.ReadMontage(Count, MaxW, MaxH: Integer; Geometry: QWord;
  out Frame: TRgbFrame; out Seq: QWord; out Changed: Boolean): TLdStatus;
var
  I, Y, Left, TotalW, Tallest: Integer;
  W, H, Status: CInt;
  Native: array[0..KVM_PORTAL_STREAMS - 1] of record W, H: Integer; end;
  Frames: array[0..KVM_PORTAL_STREAMS - 1] of TRgbFrame;
  Seqs: array[0..KVM_PORTAL_STREAMS - 1] of QWord;
  Ignored, IgnoredTime: QWord;
  IgnoredChange: Boolean;
  Scale: Double;
  Err: TBridgeError;
  Image: TRgbFrame;
  Placement: TLdDisplayLayout;
begin
  Frame := Default(TRgbFrame);
  Seq := 0;
  Changed := False;
  // Probe all producer dimensions before allocating the bounded montage.
  TotalW := 0;
  Tallest := 0;
  for I := 0 to Count - 1 do
  begin
    Status := NativeRead(NativeAt(Handle, I), nil, 0, LDMaxSide, LDMaxSide, W, H, @Err[0],
      SizeOf(Err), 0, Ignored, Ignored, Ignored);
    if Status <> PortalTooSmall then
      Exit(EmptyStatus(Status));
    if (W < 1) or (H < 1) or (W > LDMaxSide) or (H > LDMaxSide) then
      Exit(lsInvalid);
    Native[I].W := W;
    Native[I].H := H;
    Inc(TotalW, W);
    Tallest := Max(Tallest, H);
  end;
  if (MaxW < Count) or (MaxH < 1) then
    Exit(lsInvalid);
  Scale := Min(1.0, Min(MaxW / TotalW, MaxH / Tallest));
  Scale := Min(Scale, Sqrt(LDMaxPixels / ((TotalW * 1.0) * Tallest)));
  TotalW := 0;
  Tallest := 0;
  for I := 0 to Count - 1 do
  begin
    Result := ReadStream(I, Max(1, Trunc(Native[I].W * Scale)), Max(1, Trunc(Native[I].H * Scale)),
      Frames[I], Seqs[I], Ignored, IgnoredTime, IgnoredChange);
    if Result <> lsOk then
      Exit;
    Inc(TotalW, Frames[I].Width);
    Tallest := Max(Tallest, Frames[I].Height);
    Changed := Changed or (Seqs[I] <> Streams[I].Merged);
  end;
  if Geometry <> WaylandGeometry then
    Exit(lsAgain);
  if (TotalW > MaxW) or (Tallest > MaxH) or (Int64(TotalW) * Tallest > LDMaxPixels) then
    Exit(lsInvalid);
  Placement := SurfaceLayout(TotalW, Tallest);
  SetLength(Placement.Items, Count);
  Left := 0;
  for I := 0 to Count - 1 do
  begin
    Placement.Items[I].Id := I + 1;
    Placement.Items[I].Name := 'Portal display ' + IntToStr(I + 1);
    Placement.Items[I].Bounds.X := Left;
    Placement.Items[I].Bounds.W := Frames[I].Width;
    Placement.Items[I].Bounds.H := Frames[I].Height;
    Placement.Items[I].PixelWidth := Native[I].W;
    Placement.Items[I].PixelHeight := Native[I].H;
    Inc(Left, Frames[I].Width);
  end;
  if not ValidDisplayLayout(Placement) then
    Exit(lsInvalid);
  Changed := Changed or (MontageGeometry <> Geometry) or not SameDisplayLayout(FLayout, Placement);
  if Changed then
  begin
    Image := Default(TRgbFrame);
    if not AllocateFrame(Image, TotalW, Tallest) then
      Exit(lsInvalid);
    FillChar(Image.RGB[1], Length(Image.RGB), 0);
    for I := 0 to Count - 1 do
      for Y := 0 to Frames[I].Height - 1 do
        Move(Frames[I].RGB[1 + Y * Frames[I].Width * 3],
          Image.RGB[1 + (Y * TotalW + Placement.Items[I].Bounds.X) * 3], Frames[I].Width * 3);
    if Geometry <> WaylandGeometry then
      Exit(lsAgain);
    Montage := Image;
    MontageGeometry := Geometry;
    FLayout := Placement;
    for I := 0 to Count - 1 do
      Streams[I].Merged := Seqs[I];
    Inc(MontageSequence);
  end;
  if not WaylandAlive then
    Exit(lsDenied);
  FDamageCount := 0;
  for I := 0 to Count - 1 do
  begin
    if Streams[I].DamageCount < 0 then
    begin
      FDamageCount := -1;  // unknown for one stream: unknown for the montage
      Break;
    end;
    Inc(FDamageCount, Streams[I].DamageCount);
  end;
  Frame := Montage;
  Seq := MontageSequence;
  Result := lsOk;
end;

function TKvmWaylandCapture.CaptureWaylandSample(MaxW, MaxH: Integer; out Frame: TRgbFrame;
  out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  Count: Integer;
  Before: QWord;
begin
  Frame := Default(TRgbFrame);
  Seq := 0;
  Geometry := 0;
  TimeNs := 0;
  Changed := False;
  if not WaylandAlive then
    Exit(lsDenied);
  if not Active then
  begin
    NativeActive(Handle, 1);
    Active := True;
  end;
  Count := NativeCount(Handle);
  Before := WaylandGeometry;
  if (Count < 1) or (Count > KVM_PORTAL_STREAMS) or (Before = 0) then
    Exit(lsDenied);
  if Count > 1 then
  begin
    // The streams have no common clock: TimeNs stays unknown.
    Result := ReadMontage(Count, MaxW, MaxH, Before, Frame, Seq, Changed);
    if Result = lsOk then
      Geometry := Before;
    Exit;
  end;
  Result := ReadStream(0, MaxW, MaxH, Frame, Seq, Geometry, TimeNs, Changed);
  if Result <> lsOk then
    Exit;
  if (Geometry <> Before) or (WaylandGeometry <> Before) then
  begin
    Frame := Default(TRgbFrame);
    Exit(lsAgain);
  end;
  FLayout := SurfaceLayout(Frame.Width, Frame.Height);
  FCursor := Streams[0].Cursor;
  FDamageCount := Streams[0].DamageCount;
end;

procedure TKvmWaylandCapture.WaylandMouse(Action, Button: Byte; X, Y: Word);
begin
  if WaylandAlive and (NativeMouse(Handle, Action, Button, X, Y) = 0) then
    raise Exception.Create('Portal: mouse command rejected.');
end;

procedure TKvmWaylandCapture.WaylandKey(Pressed: Boolean; VKey: Word);
var
  Sym: Cardinal;
begin
  if (VKey = 0) or (VKey > 255) then
    raise Exception.Create('Portal: invalid keyboard key.');
  Sym := KvmKeysym(VKey);
  // NotifyKeyboardKeysym expects the logical XKB AltGr modifier, not Alt_R
  // (which may be absent or act as ordinary Alt in the remote layout).
  if VKey = $a5 then
    Sym := ISOLevel3Shift;
  if Sym = 0 then
    raise Exception.Create('Portal: key has no Wayland keysym mapping.');
  if not WaylandAlive then
    raise Exception.Create('Portal: keyboard session unavailable.');
  if NativeKey(Handle, Sym, Ord(Pressed)) = 0 then
    raise Exception.Create('Portal: keyboard command rejected.');
end;

procedure TKvmWaylandCapture.WaylandText(CodePoint: Cardinal);
var
  Sym: Cardinal;
begin
  if (CodePoint < 32) or (CodePoint > $10ffff) or ((CodePoint >= $d800) and (CodePoint <= $dfff))
    or not WaylandAlive then
    raise Exception.Create('Portal: unavailable or invalid character');
  if CodePoint <= $ff then
    Sym := CodePoint
  else
    Sym := $01000000 or CodePoint;
  if NativeKey(Handle, Sym, 1) = 0 then
    raise Exception.Create('Portal: character not accepted.');
  if NativeKey(Handle, Sym, 0) = 0 then
    raise Exception.Create('Portal: character key release rejected.');
end;

procedure TKvmWaylandCapture.WaylandWheel(Notches: SmallInt; Horizontal: Boolean);
begin
  if not WaylandAlive then
    raise Exception.Create('Portal unavailable');
  if NativeWheelAxis(Handle, Notches, Ord(Horizontal)) = 0 then
    raise Exception.Create('Portal: mouse wheel command rejected.');
end;

destructor TKvmWaylandCapture.Destroy;
begin
  CloseWayland;
  if Lib <> NilHandle then
    UnloadLibrary(Lib);
  inherited Destroy;
end;

end.
