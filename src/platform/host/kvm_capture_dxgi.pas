unit kvm_capture_dxgi;

{$mode objfpc}
{$H+}
{$I ../shared/kvm_build.inc}

interface

uses
  kvm_frame,
  Dynlibs,
  ctypes,
  kvm_monitors,
  lazdesk.core;

type
  /// Native DXGI bridge entry point for opening a capture context.
  TDxgiOpenProc = function(Monitor: PtrUInt; out H: Pointer; Error: PAnsiChar; Cap: CInt): CInt;
    cdecl;

  /// Native DXGI bridge entry point for reading a copied RGB frame.
  TDxgiReadProc = function(H: Pointer; RGB: Pointer; Cap: csize_t; W, Y: CInt; Error: PAnsiChar;
    ErrorCap: CInt): CInt; cdecl;

  /// Optional bridge entry point returning a borrowed cached pixel buffer.
  TDxgiReadCachedProc = function(H: Pointer; out RGB: Pointer; out Bytes: csize_t;
    W, Y: CInt; Error: PAnsiChar; ErrorCap: CInt): CInt; cdecl;

  /// Optional bridge entry point returning damage regions for the latest acquisition.
  TDxgiDamageProc = function(H: Pointer; Rects: Pointer; Capacity: CInt): CInt; cdecl;

  /// Native DXGI bridge entry point for closing a capture context.
  TDxgiCloseProc = procedure(H: Pointer); cdecl;

  /// Bridge entry point reporting whether the cursor is embedded in the capture.
  TDxgiCursorEmbeddedProc = function(H: Pointer): CInt; cdecl;

  /// Owner of a DXGI bridge context, cached pixels and capture diagnostics.
  TKvmDxgiCapture = class
  private
    Lib: TLibHandle;
    Handle: Pointer;
    Selected: QWord;
    SavedX, SavedY, SavedW, SavedH: Integer;
    RetryAfter: QWord;
    FLastCaptureFailed: Boolean;
    FLastError: string;
    OpenNative: TDxgiOpenProc;
    ReadNative: TDxgiReadProc;
    ReadCachedNative: TDxgiReadCachedProc;
    DamageNative: TDxgiDamageProc;
    FDamage: TLdFrameDamage;
    FCached: TRgbFrame;
    CloseNative: TDxgiCloseProc;
    CursorEmbeddedNative: TDxgiCursorEmbeddedProc;
  public
    /// Close the DXGI context and release its dynamic library when owned.
    destructor Destroy; override;
    /// Check the bridge ABI and resolve required and optional exports.
    function CheckDxgi(out Reason: string): Boolean;
    /// Capture the selected monitor into a packed frame within the requested size limits.
    function CaptureDxgi(const M: TKvmMonitor; MaxW, MaxH: Integer; var Frame: TRgbFrame): Boolean;
    /// Report whether the active bridge captures the cursor in its pixels.
    function DxgiCursorEmbedded: Boolean;
    /// Close the current native capture and discard cached frame/damage state.
    procedure CloseDxgi;
    /// Distinguish an ordinary no-new-frame timeout from an actual failure.
    property LastDamage: TLdFrameDamage read FDamage;
    /// Whether the previous capture failed rather than simply returning no new pixels.
    property LastError: string read FLastError;
    property LastCaptureFailed: Boolean read FLastCaptureFailed;
  end;

implementation

uses
  {$IFDEF KVM_STATIC_DXGI}
  kvm_dxgi_static,
  {$ENDIF}
  SysUtils;

function TKvmDxgiCapture.CheckDxgi(out Reason: string): Boolean;
var
  Abi: function: CInt; cdecl;
begin
  Reason := '';
  Result := False;
  {$IFDEF KVM_STATIC_DXGI}
  if not KvmDxgiReady then
  begin
    Reason := 'Cannot resolve DXGI or D3D11 in System32';
    Exit;
  end;
  Abi := @KvmDxgiAbi;
  OpenNative := @KvmDxgiOpen;
  ReadNative := @KvmDxgiRead;
  ReadCachedNative := @KvmDxgiReadCached;
  DamageNative := @KvmDxgiLastDamage;
  CloseNative := @KvmDxgiClose;
  CursorEmbeddedNative := @KvmDxgiCursorEmbedded;
  Result := Abi() = 3;
  if not Result then
    Reason := 'Incompatible built-in DXGI ABI';
  Exit;
  {$ELSE}
  {$IFDEF KVM_STANDALONE}
  Reason :=
    'DXGI is not included in this standalone profile. Rebuild with --with-dxgi or use --backend gdi.';
  Exit;
  {$ELSE}
  if Lib = NilHandle then
    Lib := LoadLibrary(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'lazdesk_dxgi.dll');
  if Lib = NilHandle then
  begin
    Reason := 'Cannot load lazdesk_dxgi.dll beside executable: ' + GetLoadErrorStr;
    Exit;
  end;
  Pointer(Abi) := GetProcedureAddress(Lib, 'kvm_dxgi_abi');
  if not Assigned(Abi) then
  begin
    Reason := 'DXGI bridge has no ABI version';
    Exit;
  end;
  if Abi() <> 3 then
  begin
    Reason := 'Incompatible DXGI bridge (rebuild lazdesk_dxgi.dll)';
    Exit;
  end;
  Pointer(OpenNative) := GetProcedureAddress(Lib, 'kvm_dxgi_open');
  Pointer(ReadNative) := GetProcedureAddress(Lib, 'kvm_dxgi_read');
  Pointer(ReadCachedNative) := GetProcedureAddress(Lib, 'kvm_dxgi_read_cached');
  Pointer(DamageNative) := GetProcedureAddress(Lib, 'kvm_dxgi_last_damage');
  Pointer(CloseNative) := GetProcedureAddress(Lib, 'kvm_dxgi_close');
  Pointer(CursorEmbeddedNative) := GetProcedureAddress(Lib, 'kvm_dxgi_cursor_embedded');
  Result := Assigned(OpenNative) and Assigned(ReadNative) and Assigned(CloseNative) and
    Assigned(CursorEmbeddedNative);
  if not Result then
    Reason := 'Missing DXGI bridge exports';
  {$ENDIF}
  {$ENDIF}
end;

function TKvmDxgiCapture.DxgiCursorEmbedded: Boolean;
begin
  Result := (Handle <> nil) and Assigned(CursorEmbeddedNative);
  if Result then
    Result := CursorEmbeddedNative(Handle) <> 0;
end;

procedure TKvmDxgiCapture.CloseDxgi;
begin
  if (Handle <> nil) and Assigned(CloseNative) then
    CloseNative(Handle);
  Handle := nil;
  RetryAfter := 0;
  FCached := Default(TRgbFrame);
  FDamage := Default(TLdFrameDamage);
end;

function TKvmDxgiCapture.CaptureDxgi(const M: TKvmMonitor; MaxW, MaxH: Integer;
  var Frame: TRgbFrame): Boolean;
var
  W, H, Status: CInt;
  Err: array[0..511] of AnsiChar;
  Pixels: Pointer;
  Bytes: csize_t;
  Areas: array[0..LDMaxPatches - 1] of TLdRect;
  N, I: Integer;
  HadBase: Boolean;
begin
  Result := False;
  FLastCaptureFailed := False;
  FDamage := Default(TLdFrameDamage);
  if not Assigned(OpenNative) or (GetTickCount64 < RetryAfter) then
  begin
    FLastCaptureFailed := True;
    Exit;
  end;
  if not ScaledSize(M.PixelW, M.PixelH, MaxW, MaxH, W, H) then
    Exit;
  if (Handle <> nil) and ((M.NativeID <> Selected) or (M.Bounds.X <> SavedX) or
    (M.Bounds.Y <> SavedY) or (M.PixelW <> SavedW) or (M.PixelH <> SavedH)) then
    CloseDxgi;
  FillChar(Err, SizeOf(Err), 0);
  if Handle = nil then
  begin
    if OpenNative(PtrUInt(M.NativeID), Handle, @Err[0], SizeOf(Err)) <> 0 then
    begin
      FLastCaptureFailed := True;
      RetryAfter := GetTickCount64 + 5000;
      FLastError := string(PAnsiChar(@Err[0]));
      Exit;
    end;
    Selected := M.NativeID;
    SavedX := M.Bounds.X;
    SavedY := M.Bounds.Y;
    SavedW := M.PixelW;
    SavedH := M.PixelH;
  end;
  if Assigned(ReadCachedNative) then
  begin
    HadBase := (FCached.Width = W) and (FCached.Height = H) and (FCached.RGB <> '');
    Status := ReadCachedNative(Handle, Pixels, Bytes, W, H, @Err[0], SizeOf(Err));
    if Status in [1, 2] then
    begin
      if (Pixels = nil) or (Bytes <> csize_t(W) * H * 3) then
        Status := -1
      else
      begin
        if (Status = 1) or (FCached.Width <> W) or (FCached.Height <> H) or
          (Length(FCached.RGB) <> Bytes) then
        begin
          // A fresh allocation, not UniqueString of the previous image.
          Frame := Default(TRgbFrame);
          if not AllocateFrame(Frame, W, H) then
          begin
            FCached := Default(TRgbFrame);
            Exit;
          end;
          Move(Pixels^, Frame.RGB[1], Bytes);
          FCached := Frame;
        end
        else
          Frame := FCached;
        if HadBase then
        begin
          if Status = 2 then
            FDamage.Kind := dkUnchanged
          else if Assigned(DamageNative) then
          begin
            N := DamageNative(Handle, @Areas[0], Length(Areas));
            if (N > 0) and (N <= Length(Areas)) then
            begin
              SetLength(FDamage.Areas, N);
              FDamage.Kind := dkRegions;
              for I := 0 to N - 1 do
              begin
                if not ValidRect(Areas[I], W, H) then
                begin
                  FDamage := Default(TLdFrameDamage);
                  Break;
                end;
                FDamage.Areas[I] := Areas[I];
              end;
            end;
          end;
        end;
        Status := 1;
      end;
    end
    else
      FCached := Default(TRgbFrame);
  end
  else
  begin
    if not AllocateFrame(Frame, W, H) then
      Exit;
    Status := ReadNative(Handle, @Frame.RGB[1], Length(Frame.RGB), W, H, @Err[0], SizeOf(Err));
  end;
  if Status < 0 then
  begin
    FLastCaptureFailed := True;
    if Err[0] <> #0 then
      FLastError := string(PAnsiChar(@Err[0]));
    CloseDxgi;
    RetryAfter := GetTickCount64 + 1000;
  end;
  Result := Status = 1;
end;

destructor TKvmDxgiCapture.Destroy;
begin
  // Must run on the owning capture thread.
  CloseDxgi;
  if Lib <> NilHandle then
    UnloadLibrary(Lib);
  inherited Destroy;
end;

end.
