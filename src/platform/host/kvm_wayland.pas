unit kvm_wayland;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  ctypes, Dynlibs, kvm_frame, lazdesk.core, lazdesk.desktop, lazdesk.cursor, lazdesk.capture
  {$IFDEF KVM_STATIC_PORTAL}, kvm_portal_static{$ENDIF};

{$IFNDEF KVM_STATIC_PORTAL}
type
  TKvmPortalCancel = function(Context: Pointer): cint; cdecl;
{$ENDIF}
type
  TKvmPortalCache = record
    Cached: TRgbFrame;
    Seen, CachedGeometry, CachedTime: QWord;
    SavedMaxW, SavedMaxH: Integer;
    Cursor: TLdCursor;
    DamageCount: Integer;
  end;
  TKvmWaylandCapture = class
  private
    Lib: TLibHandle;
  Handle: Pointer;
  Active: Boolean;
  Cached: TRgbFrame;
  Slots: array[0..3] of TKvmPortalCache;
  Delivered: array[0..3] of QWord;
  GroupSequence: QWord;
  FLayout: TLdDisplayLayout;
  GroupGeometry: QWord;
  FCursorMode: Integer;
  FCursor: TLdCursor;
  FDamageCount: Integer;
  NativeStats: function(H,OutData: Pointer; Cap: CInt): CInt; cdecl;
  NativeDamage: function(H: Pointer; Seq: QWord): CInt; cdecl;
  NativeCursor: function(H: Pointer; Seq: QWord; W,Ht: CInt;
    out NX,NY,CW,CH,HX,HY: Word; out Rev: Cardinal; Pixels: Pointer; Cap: csize_t): CInt; cdecl;
  NativeCount: function(H: Pointer): CInt; cdecl;
  NativeAt: function(H: Pointer; Index: CInt): Pointer; cdecl;
  NativeConfigured: function(Control,FPS: CInt; out H: Pointer; Err: PAnsiChar; Cap: CInt;
    Cancel: TKvmPortalCancel; Context: Pointer; Multiple,CursorMode,RX,RY,RW,RH,FastScaling: CInt): CInt; cdecl;
  function ReadSingle(Index,MaxW,MaxH: Integer; out Frame: TRgbFrame;
    out Seq,Geometry,TimeNs: QWord; out Changed: Boolean): TLdStatus;
  procedure ClearCache;
  private
  StartupRevocation: ILdDesktopRevocation;
  NativeGeometry: function(H: Pointer): QWord; cdecl;
  NativeRate: procedure(H: Pointer; FPS: CInt); cdecl;
  NativeOpenCancelable: function(Control,FPS: CInt; out H: Pointer; Err: PAnsiChar; Cap: CInt;
    Cancel: TKvmPortalCancel; Context: Pointer): CInt; cdecl;
  NativeReadSample: function(H, Dst: Pointer; Cap: csize_t; MaxW, MaxH: CInt; out W,Y: CInt;
    Err: PAnsiChar; ErrCap: CInt; Seen: QWord; out Seq, Geometry, TimeNs: QWord): CInt; cdecl;
  NativeOpen: function(Control, FPS: CInt; out H: Pointer; Err: PAnsiChar; Cap: CInt): CInt; cdecl;
  NativeClose: procedure(H: Pointer); cdecl;
  NativeRead: function(H: Pointer; Dst: Pointer; Cap: csize_t; MaxW, MaxH: CInt; out W, Y: CInt;
    Err: PAnsiChar; ErrCap: CInt): CInt; cdecl;
  NativeAlive: function(H: Pointer): CInt; cdecl;
  NativeActive: procedure(H: Pointer; Enabled: CInt); cdecl;
  NativeMouse: function(H: Pointer; Action, Button: CInt; X, Y: Word): CInt; cdecl;
  NativeKey: function(H: Pointer; Sym: CUInt; Down: CInt): CInt; cdecl;
  NativeWheel: function(H: Pointer; Steps: CInt): CInt; cdecl;
  NativeWheelAxis: function(H: Pointer; Steps, Axis: CInt): CInt; cdecl;
  public
    destructor Destroy; override;
    function OpenWayland(Control: Boolean; FPS: Integer; out Reason: string;
      const Revocation: ILdDesktopRevocation; Multiple: Boolean; CursorMode: Integer; const Region: TLdRect; FastScaling: Boolean): Boolean;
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
  SysUtils, Math,
  kvm_keysym,
  kvm_wire;

function StartupCancelled(Context: Pointer): CInt; cdecl;
begin
  Result := Ord((Context <> nil) and TKvmWaylandCapture(Context).Cancelled);
end;

function TKvmWaylandCapture.Cancelled: Boolean;
var Reason: string;
begin
  Result := (StartupRevocation <> nil) and StartupRevocation.Revoked(Reason);
end;

function TKvmWaylandCapture.OpenWayland(Control: Boolean; FPS: Integer; out Reason: string;
  const Revocation: ILdDesktopRevocation; Multiple: Boolean; CursorMode: Integer; const Region: TLdRect; FastScaling: Boolean): Boolean;
var
  Err: array[0..511] of AnsiChar;
  Abi: function: CInt; cdecl;
begin
  Reason := '';
  Result := False;
  if Handle <> nil then
    Exit(True);
  {$IFDEF KVM_STATIC_PORTAL}
  Abi := @KvmPortalAbi;
  if Abi() <> 3 then
  begin
    Reason := 'Incompatible built-in portal ABI';
    Exit;
  end;
  NativeStats:=@KvmPortalStats;
  NativeDamage := @KvmPortalDamageCount;
  NativeCursor := @KvmPortalCursor;
  NativeConfigured := @KvmPortalOpenConfigured;
  NativeCount := @KvmPortalStreamCount;
  NativeAt := @KvmPortalStreamAt;
  NativeOpen := @KvmPortalOpen;
  NativeOpenCancelable := @KvmPortalOpenCancelable;
  NativeReadSample := @KvmPortalReadSample;
  NativeGeometry := @KvmPortalGeometry;
  NativeRate := @KvmPortalRate;
  NativeClose := @KvmPortalClose;
  NativeRead := @KvmPortalRead;
  NativeAlive := @KvmPortalAlive;
  NativeActive := @KvmPortalActive;
  NativeMouse := @KvmPortalMouse;
  NativeKey := @KvmPortalKey;
  NativeWheel := @KvmPortalWheel;
  NativeWheelAxis := @KvmPortalWheelAxis;
  {$ELSE}
  {$IFDEF KVM_STANDALONE}
  Reason :=
    'Wayland is not included in this standalone profile. Rebuild with --with-portal; the default build targets X11.';
  Exit;
  {$ELSE}
  if Lib = NilHandle then
    Lib := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'liblazdesk_portal.so');
  if Lib = NilHandle then
  begin
    Reason := 'Run native/linux/build.sh and place liblazdesk_portal.so next to the server.';
    Exit;
  end;
  Pointer(Abi) := GetProcedureAddress(Lib, 'kvm_portal_abi');
  if not Assigned(Abi) then
  begin
    Reason := 'Portal bridge has no ABI version';
    Exit;
  end;
  if Abi() <> 3 then
  begin
    Reason := 'Incompatible portal bridge ABI';
    Exit;
  end;
  Pointer(NativeStats):=GetProcedureAddress(Lib,'kvm_portal_stats');
  Pointer(NativeDamage) := GetProcedureAddress(Lib,'kvm_portal_damage_count');
  Pointer(NativeCursor) := GetProcedureAddress(Lib,'kvm_portal_cursor');
  Pointer(NativeConfigured) := GetProcedureAddress(Lib,'kvm_portal_open_configured');
  Pointer(NativeCount) := GetProcedureAddress(Lib,'kvm_portal_stream_count');
  Pointer(NativeAt) := GetProcedureAddress(Lib,'kvm_portal_stream_at');
  Pointer(NativeOpen) := GetProcedureAddress(Lib, 'kvm_portal_open');
  Pointer(NativeOpenCancelable) := GetProcedureAddress(Lib, 'kvm_portal_open_cancelable');
  Pointer(NativeReadSample) := GetProcedureAddress(Lib, 'kvm_portal_read_sample');
  Pointer(NativeGeometry) := GetProcedureAddress(Lib, 'kvm_portal_geometry');
  Pointer(NativeRate) := GetProcedureAddress(Lib, 'kvm_portal_rate');
  Pointer(NativeClose) := GetProcedureAddress(Lib, 'kvm_portal_close');
  Pointer(NativeRead) := GetProcedureAddress(Lib, 'kvm_portal_read');
  Pointer(NativeAlive) := GetProcedureAddress(Lib, 'kvm_portal_alive');
  Pointer(NativeActive) := GetProcedureAddress(Lib, 'kvm_portal_active');
  Pointer(NativeMouse) := GetProcedureAddress(Lib, 'kvm_portal_pointer');
  Pointer(NativeKey) := GetProcedureAddress(Lib, 'kvm_portal_key');
  Pointer(NativeWheel) := GetProcedureAddress(Lib, 'kvm_portal_wheel');
  Pointer(NativeWheelAxis) := GetProcedureAddress(Lib, 'kvm_portal_wheel_axis');
  if not Assigned(NativeStats) or not Assigned(NativeDamage) or not Assigned(NativeCursor) or not Assigned(NativeConfigured) or not Assigned(NativeCount) or not Assigned(NativeAt) or not Assigned(NativeOpenCancelable) or not Assigned(NativeReadSample) or
    not Assigned(NativeGeometry) or not Assigned(NativeRate) or
    not Assigned(NativeOpen) or not Assigned(NativeClose) or not Assigned(NativeRead) or
    not Assigned(NativeAlive) or not Assigned(NativeActive) or not Assigned(NativeMouse) or
    not Assigned(NativeKey) or not Assigned(NativeWheel) then
  begin
    Reason := 'Incomplete portal bridge';
    Exit;
  end;
  {$ENDIF}
  {$ENDIF}
  FillChar(Err, SizeOf(Err), 0);
  WriteLn(StdErr,'[portal] Allow screen sharing locally',
    ' and, if prompted, keyboard and mouse access. Timeout: 120 s per dialog.');
  FCursorMode:=CursorMode;
  StartupRevocation := Revocation;
  try
    Result := NativeConfigured(Ord(Control), FPS, Handle, @Err[0], SizeOf(Err),
      @StartupCancelled, Self, Ord(Multiple), CursorMode, Region.X,Region.Y,Region.W,Region.H,Ord(FastScaling)) = 0;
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
  Result := (Handle <> nil) and Assigned(NativeAlive);
  if Result then
    Result := NativeAlive(Handle) <> 0;
end;

procedure TKvmWaylandCapture.PauseWayland;
begin
  if Active and (Handle <> nil) and Assigned(NativeActive) then
    NativeActive(Handle, 0);
  Active := False;
  ClearCache;
end;

procedure TKvmWaylandCapture.CloseWayland;
begin
  if (Handle <> nil) and Assigned(NativeClose) then
    NativeClose(Handle);
  Handle := nil;
  Active := False;
  ClearCache;
end;

procedure TKvmWaylandCapture.ClearCache;
var I: Integer;
begin
  Cached := Default(TRgbFrame);
  FLayout := Default(TLdDisplayLayout);
  GroupGeometry := 0;
  FCursor:=Default(TLdCursor); FDamageCount:=-1;
  for I := Low(Slots) to High(Slots) do
  begin
    Slots[I] := Default(TKvmPortalCache);
    Delivered[I] := 0;
  end;
end;

function TKvmWaylandCapture.SourceStats: TLdCaptureSourceMetricsArray;
var N: Integer;
begin
  Result:=nil;
  if (Handle=nil) or not Assigned(NativeStats) then Exit;
  SetLength(Result,4);
  N:=NativeStats(Handle,@Result[0],Length(Result));
  if (N<1) or (N>Length(Result)) then Result:=nil else SetLength(Result,N);
end;

function TKvmWaylandCapture.WaylandGeometry: QWord;
begin
  Result := 0;
  if (Handle <> nil) and Assigned(NativeGeometry) then
    Result := NativeGeometry(Handle);
end;

procedure TKvmWaylandCapture.SetWaylandRate(FPS: Integer);
begin
  if (Handle <> nil) and Assigned(NativeRate) then NativeRate(Handle,FPS);
end;

function TKvmWaylandCapture.ReadSingle(Index,MaxW, MaxH: Integer; out Frame: TRgbFrame;
  out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  W,H,Status,Attempt: CInt;
  Err: array[0..511] of AnsiChar;
  Candidate: TRgbFrame;
  CursorData: TLdCursor;
  CS: CInt;
  LastSeen: QWord;
  P, Hnd: Pointer;
  Capacity: SizeUInt;
begin
  Frame := Default(TRgbFrame);
  Seq := 0; Geometry := 0; TimeNs := 0; Changed := False;
  if not WaylandAlive then Exit(lsDenied);
  if (MaxW < 1) or (MaxH < 1) or (MaxW > KVM_MAX_FRAME_SIDE) or
    (MaxH > KVM_MAX_FRAME_SIDE) then Exit(lsInvalid);
  Hnd := NativeAt(Handle,Index);
  if Hnd=nil then Exit(lsDenied);
  with Slots[Index] do
  begin
  LastSeen := 0;
  if (SavedMaxW = MaxW) and (SavedMaxH = MaxH) then LastSeen := Seen;
  Candidate := Default(TRgbFrame);
  for Attempt := 0 to 3 do
  begin
    W := 0; H := 0;
    P := Pointer(Candidate.RGB);
    Capacity := Length(Candidate.RGB);
    FillChar(Err, SizeOf(Err), 0);
    Status := NativeReadSample(Hnd,P,Capacity,MaxW,MaxH,W,H,
      @Err[0],SizeOf(Err),LastSeen,Seq,Geometry,TimeNs);
    case Status of
      -4: Exit(lsDenied);
      -3:
        begin
          Cached := Default(TRgbFrame);
          Seen := 0;
          Exit(lsSuspended);
        end;
      -2:
        begin
          if not AllocateFrame(Candidate,W,H) then Exit(lsInvalid);
          Continue;
        end;
      -1: Exit(lsFailed);
      0: Exit(lsAgain);
      2:
        begin
          if (Seen <> Seq) or (CachedGeometry <> Geometry) or
             (Cached.Width <> W) or (Cached.Height <> H) then Exit(lsAgain);
          Frame := Cached;
          TimeNs := CachedTime;
          Exit(lsOk);
        end;
      1:
        begin
          if (W <> Candidate.Width) or (H <> Candidate.Height) then
          begin
            // The producer changed geometry between the probe and copy.
            // Never interpret a differently sized buffer as the previous image.
            Candidate := Default(TRgbFrame);
            if not AllocateFrame(Candidate,W,H) then Exit(lsInvalid);
            Continue;
          end;
          Changed := Seq <> Seen;
          Seen := Seq;
          CachedGeometry := Geometry;
          CachedTime := TimeNs;
          SavedMaxW := MaxW;
          SavedMaxH := MaxH;
          Cached := Candidate;
          DamageCount:=NativeDamage(Hnd,Seq);
          Cursor:=Default(TLdCursor);
          if FCursorMode=4 then
          begin
            CursorData:=Default(TLdCursor);
            SetLength(CursorData.PremultipliedBGRA,LDMaxCursorSide*LDMaxCursorSide*4);
            CS:=NativeCursor(Hnd,Seq,W,H,CursorData.X,CursorData.Y,CursorData.Width,
              CursorData.Height,CursorData.HotX,CursorData.HotY,CursorData.ShapeRevision,
              Pointer(CursorData.PremultipliedBGRA),Length(CursorData.PremultipliedBGRA));
            if (CS=1) and (CursorData.Width<=LDMaxCursorSide) and (CursorData.Height<=LDMaxCursorSide) then
            begin
              SetLength(CursorData.PremultipliedBGRA,Integer(CursorData.Width)*CursorData.Height*4);
              CursorData.Visible:=True; CursorData.VisibilityKnown:=True; CursorData.PositionKnown:=True;
              if ValidCursor(CursorData) then Cursor:=CursorData;
            end
            else if CS=0 then Cursor.VisibilityKnown:=True;
          end;
          Frame := Candidate;
          Exit(lsOk);
        end;
    else Exit(lsFailed);
    end;
  end;
  Result := lsAgain;
  end;
end;

function TKvmWaylandCapture.CaptureWaylandSample(MaxW, MaxH: Integer; out Frame: TRgbFrame;
  out Seq, Geometry, TimeNs: QWord; out Changed: Boolean): TLdStatus;
var
  N,I,J,Y,W,H,TotalW,Tallest,Status: Integer;
  Ws,Hs: array[0..3] of Integer;
  Frames: array[0..3] of TRgbFrame;
  Seqs: array[0..3] of QWord;
  G,T,Before: QWord;
  Ignored: Boolean;
  Scale: Double;
  Err: array[0..511] of AnsiChar;
  Candidate: TRgbFrame;
  L: TLdDisplayLayout;
begin
  Frame := Default(TRgbFrame);
  Seq := 0; Geometry := 0; TimeNs := 0; Changed := False;
  if not WaylandAlive then Exit(lsDenied);
  if not Active then begin NativeActive(Handle,1); Active := True; end;
  N := NativeCount(Handle);
  if (N<1) or (N>Length(Slots)) then Exit(lsDenied);
  Before := WaylandGeometry;
  if Before=0 then Exit(lsDenied);
  if N=1 then
  begin
    Result := ReadSingle(0,MaxW,MaxH,Frame,Seq,Geometry,TimeNs,Changed);
    if Result<>lsOk then Exit;
    if (Geometry<>Before) or (WaylandGeometry<>Before) then begin
      Frame:=Default(TRgbFrame); Exit(lsAgain);
    end;
    FLayout := SurfaceLayout(Frame.Width,Frame.Height);
    FCursor:=Slots[0].Cursor; FDamageCount:=Slots[0].DamageCount;
    Exit;
  end;
  // Probe all producer dimensions before allocating the bounded composite.
  TotalW:=0; Tallest:=0;
  for I:=0 to N-1 do
  begin
    Status:=NativeReadSample(NativeAt(Handle,I),nil,0,LDMaxSide,LDMaxSide,
      W,H,@Err[0],SizeOf(Err),0,G,T,TimeNs);
    case Status of
      -4: Exit(lsDenied);
      -3: Exit(lsSuspended);
      -1: Exit(lsFailed);
      0: Exit(lsAgain);
      -2: ;
    else Exit(lsFailed);
    end;
    if (W<1) or (H<1) or (W>LDMaxSide) or (H>LDMaxSide) then Exit(lsInvalid);
    Ws[I]:=W; Hs[I]:=H; Inc(TotalW,W); Tallest:=Max(Tallest,H);
  end;
  if (MaxW<N) or (MaxH<1) then Exit(lsInvalid);
  Scale:=Min(1.0,Min(MaxW/TotalW,MaxH/Tallest));
  Scale:=Min(Scale,Sqrt(LDMaxPixels/((TotalW*1.0)*Tallest)));
  TotalW:=0; Tallest:=0; Changed:=False;
  for I:=0 to N-1 do
  begin
    W:=Max(1,Trunc(Ws[I]*Scale)); H:=Max(1,Trunc(Hs[I]*Scale));
    Result:=ReadSingle(I,W,H,Frames[I],Seqs[I],G,T,Ignored);
    if Result<>lsOk then Exit;
    Inc(TotalW,Frames[I].Width); Tallest:=Max(Tallest,Frames[I].Height);
    Changed:=Changed or (Seqs[I]<>Delivered[I]);
  end;
  if Before<>WaylandGeometry then Exit(lsAgain);
  if (TotalW>MaxW) or (Tallest>MaxH) or (Int64(TotalW)*Tallest>LDMaxPixels) then Exit(lsInvalid);
  L:=SurfaceLayout(TotalW,Tallest);
  SetLength(L.Items,N);
  J:=0;
  for I:=0 to N-1 do
  begin
    L.Items[I].Id:=I+1; L.Items[I].Name:='Portal display '+IntToStr(I+1);
    L.Items[I].Bounds.X:=J; L.Items[I].Bounds.W:=Frames[I].Width;
    L.Items[I].Bounds.H:=Frames[I].Height;
    L.Items[I].PixelWidth:=Ws[I]; L.Items[I].PixelHeight:=Hs[I];
    Inc(J,Frames[I].Width);
  end;
  if not ValidDisplayLayout(L) then Exit(lsInvalid);
  Changed:=Changed or (GroupGeometry<>Before) or not SameDisplayLayout(FLayout,L);
  if Changed then
  begin
    if not AllocateFrame(Candidate,TotalW,Tallest) then Exit(lsInvalid);
    FillChar(Candidate.RGB[1],Length(Candidate.RGB),0);
    for I:=0 to N-1 do
      for Y:=0 to Frames[I].Height-1 do
        Move(Frames[I].RGB[1+Y*Frames[I].Width*3],
          Candidate.RGB[1+(Y*TotalW+L.Items[I].Bounds.X)*3],Frames[I].Width*3);
    if Before<>WaylandGeometry then Exit(lsAgain);
    Cached:=Candidate; FLayout:=L; GroupGeometry:=Before;
    for I:=0 to N-1 do Delivered[I]:=Seqs[I];
    Inc(GroupSequence);
  end;
  if not WaylandAlive then Exit(lsDenied);
  FDamageCount:=0;
  for I:=0 to N-1 do
    if Slots[I].DamageCount<0 then begin FDamageCount:=-1; Break; end
    else Inc(FDamageCount,Slots[I].DamageCount);
  Frame:=Cached; Seq:=GroupSequence; Geometry:=Before; TimeNs:=0;
  Result:=lsOk;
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
    Sym := $fe03;  // ISO_Level3_Shift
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
  if Assigned(NativeWheelAxis) then
  begin
    if NativeWheelAxis(Handle, Notches, Ord(Horizontal)) <> 0 then Exit;
  end
  else if not Horizontal then
    if NativeWheel(Handle, Notches) <> 0 then Exit;
  raise Exception.Create('Portal: mouse wheel command rejected.');
end;

destructor TKvmWaylandCapture.Destroy;
begin
  CloseWayland;
  if Lib <> NilHandle then UnloadLibrary(Lib);
  inherited Destroy;
end;

end.
