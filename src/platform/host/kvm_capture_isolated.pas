unit kvm_capture_isolated;

{$mode objfpc}{$H+}{$B-}{$pointermath on}

interface

uses
  lazdesk.core, lazdesk.capture, lazdesk.desktop.worker;

/// Private anonymous-pipe channel to a trusted local executable. View-only.
function CreateIsolatedCapture(const O: TLdCaptureOptions): ILdCapture;
procedure RunIsolatedHelper(Factory: TLdDesktopServicesFactory);

implementation

uses
  Classes, SysUtils, Math, Process, lazdesk.desktop, lazdesk.cursor
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

const
  IPCMagic = $4C444301;
  OpGuard=1; OpSample=2; OpRate=3; OpSize=4;
  MaxBackend=32;

type
  TCommand = packed record
    Magic: Cardinal;
    Op,A,B: LongInt;
  end;
  TReply = packed record
    Magic: Cardinal;
    Status: LongInt;
    Revision: QWord;
    Caps: TLdCapabilities;
    NameSize: Cardinal;
    Info: TLdFrameInfo;
    Bounds: TLdRect;
    Displays, Areas, PixelBytes, CursorBytes, Sources: Cardinal;
    SourceGeneration, NativeSequence, NativeTimeNs, PublishedAtMs: QWord;
    DamageBase: QWord;
    DamageKind, NativeDamageCount: LongInt;
    Flags: Byte;
    X,Y,W,H,HotX,HotY: Word;
    CursorRevision: Cardinal;
  end;
  TDisplayHeader = packed record
    Id: QWord;
    Bounds: TLdRect;
    W,H: LongInt;
    NameSize: Cardinal;
  end;
  TIsolatedCapture = class(TInterfacedObject, ILdCapture, ILdCaptureSample,
    ILdDesktopGuard, ILdDesktopRevision, ILdDesktopGuardDiagnostics,
    ILdCaptureActivity, ILdCaptureSize, ILdCursorProvider)
  private
    P: TProcess;
    O: TLdCaptureOptions;
    FBackend,FDiagnostic: string;
    FCaps: TLdCapabilities;
    FRevision: QWord;
    FCursor: TLdCursor;
    Deadline: QWord;
    function Cancelled: Boolean;
    function Receive(var Buf; Count: SizeInt): Boolean;
    function Reply(out R: TReply): TLdStatus;
    function Command(Op,A,B: LongInt; out R: TReply): TLdStatus;
    function Fault(const Reason: string): TLdStatus;
    function ReadSample(const R: TReply; out S: TLdCaptureSample): Boolean;
  public
    constructor Create(const Options: TLdCaptureOptions);
    destructor Destroy; override;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function GuardDiagnostic: string;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function SetActivity(FPS: Integer): TLdStatus;
    function SetCaptureSize(MaxWidth,MaxHeight: Integer): TLdStatus;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
    procedure Close;
  end;

function TIsolatedCapture.Cancelled: Boolean;
var Reason: string;
begin
  Result:=(O.Revocation<>nil) and O.Revocation.Revoked(Reason);
end;

function TIsolatedCapture.Receive(var Buf; Count: SizeInt): Boolean;
var
  N,Want: LongInt;
  Posn: SizeInt;
  Discard: array[0..1023] of Byte;
begin
  Result:=False;
  if (Count<0) or (P=nil) then Exit;
  Posn:=0;
  while Posn<Count do
  begin
    if Cancelled or (GetTickCount64>=Deadline) then Exit;
    // Keep diagnostics from blocking the child; never mix them with frame bytes.
    N:=Min(Int64(P.Stderr.NumBytesAvailable),Int64(SizeOf(Discard)));
    if N>0 then P.Stderr.Read(Discard,N);
    Want:=Min(Int64(P.Output.NumBytesAvailable),Int64(Count-Posn));
    if Want>0 then begin
      N:=P.Output.Read((PByte(@Buf)+Posn)^,Want);
      if N<=0 then Exit;
      Inc(Posn,N);
    end else begin
      if not P.Running then Exit;
      Sleep(2);
    end;
  end;
  Result:=not Cancelled;
end;

function TIsolatedCapture.Fault(const Reason: string): TLdStatus;
begin
  FDiagnostic:=Reason;
  if Cancelled then Result:=lsDenied else Result:=lsFailed;
  Close;
end;

function TIsolatedCapture.Reply(out R: TReply): TLdStatus;
begin
  R:=Default(TReply);
  if not Receive(R,SizeOf(R)) then Exit(Fault('Capture helper deadline, revocation or pipe closed'));
  if (R.Magic<>IPCMagic) or (R.Status<Ord(Low(TLdStatus))) or
    (R.Status>Ord(High(TLdStatus))) or (R.NameSize>MaxBackend) or
    ((R.Caps * [capKeyboard,capMouse,capClipboard])<>[]) or
    (R.Revision<FRevision) then Exit(Fault('Invalid capture helper response'));
  FCaps:=R.Caps;
  FRevision:=R.Revision;
  Result:=TLdStatus(R.Status);
  if Result in [lsDenied,lsClosed] then Close;
end;

function TIsolatedCapture.Command(Op,A,B: LongInt; out R: TReply): TLdStatus;
var C:TCommand;
begin
  R:=Default(TReply);
  if P=nil then Exit(lsClosed);
  if Cancelled then Exit(Fault('Desktop access revoked'));
  Deadline:=GetTickCount64+O.OperationTimeoutMs;
  C.Magic:=IPCMagic; C.Op:=Op; C.A:=A; C.B:=B;
  // Only one tiny request in flight (smaller than the pipe capacity).
  try
    if not P.Running then Exit(Fault('Capture helper exited'));
    P.Input.WriteBuffer(C,SizeOf(C));
    Result:=Reply(R);
    if (P<>nil) and (R.NameSize<>0) then Exit(Fault('Unexpected helper payload'));
  except
    Result:=Fault('Capture helper pipe error');
  end;
end;

constructor TIsolatedCapture.Create(const Options: TLdCaptureOptions);
var R:TReply; S:TLdStatus; Exe:string;
  {$IFDEF UNIX} Mask:TSigSet;{$ENDIF}
begin
  inherited Create;
  O:=Options;
  if not ValidCaptureOptions(O) or O.AllowInput then
    raise ELazDesk.Create('Invalid isolated capture configuration');
  if O.StartupTimeoutMs=0 then O.StartupTimeoutMs:=180000;
  if O.OperationTimeoutMs=0 then O.OperationTimeoutMs:=3000;
  if Cancelled then raise ELazDesk.Create('Capture revoked before helper startup');
  Exe:=ExtractFilePath(ExpandFileName(ParamStr(0)))+'LazDeskCaptureHelper'{$IFDEF WINDOWS}+'.exe'{$ENDIF};
  if not FileExists(Exe) then raise ELazDesk.Create('Trusted LazDeskCaptureHelper not installed beside application');
  {$IFDEF UNIX}
  // A peer may die between Running and write; block SIGPIPE on THIS owner
  // thread for its lifetime, so EPIPE is an error rather than process death.
  fpSigEmptySet(Mask); fpSigAddSet(Mask,SIGPIPE);
  if fpSigProcMask(SIG_BLOCK,@Mask,nil)<>0 then raise ELazDesk.Create('Cannot protect helper pipe');
  {$ENDIF}
  P:=TProcess.Create(nil);
  P.Executable:=Exe;
  P.Options:=[poUsePipes,poNoConsole];
  P.Parameters.Add('--capture-ipc-v1');
  P.Parameters.Add(O.Backend);
  P.Parameters.Add(IntToStr(O.Monitor));
  P.Parameters.Add(UIntToStr(O.ExpectedNativeID));
  P.Parameters.Add(IntToStr(O.FPS));
  P.Parameters.Add(IntToStr(O.MaxWidth)); P.Parameters.Add(IntToStr(O.MaxHeight));
  P.Parameters.Add(IntToStr(O.Region.X)); P.Parameters.Add(IntToStr(O.Region.Y));
  P.Parameters.Add(IntToStr(O.Region.W)); P.Parameters.Add(IntToStr(O.Region.H));
  P.Parameters.Add(IntToStr(Ord(O.CursorMode))); P.Parameters.Add(IntToStr(Ord(O.SeparateCursor)));
  P.Parameters.Add(IntToStr(Ord(O.PortalMultiple)));
  P.Parameters.Add(IntToStr(Ord(O.AllowUnverifiedGuard)));
  P.Parameters.Add(IntToStr(Ord(O.DisableSessionGuard)));
  P.Parameters.Add(IntToStr(Ord(O.FastScaling)));
  try
    P.Execute;
    Deadline:=GetTickCount64+O.StartupTimeoutMs;
    S:=Reply(R);
    if not (S in [lsOk,lsUnsupported]) or (P=nil) or (R.NameSize=0) or
      not (capCapture in FCaps) then raise ELazDesk.Create('Capture helper did not authorize source');
    SetLength(FBackend,R.NameSize);
    if not Receive(FBackend[1],R.NameSize) then raise ELazDesk.Create('Invalid helper startup reply');
  except
    Close;
    raise;
  end;
end;

procedure TIsolatedCapture.Close;
var UntilMs: QWord;
begin
  FCaps:=[]; FCursor:=Default(TLdCursor);
  if P=nil then Exit;
  try
    // Close stdin to allow ordinary cleanup. A stuck OS call must not keep
    // the host waiting; terminate only this dedicated capture process.
    if P.Input<>nil then P.CloseInput;
    UntilMs:=GetTickCount64+150;
    while P.Running and (GetTickCount64<UntilMs) do Sleep(5);
    if P.Running then begin
      {$IFDEF UNIX}
      fpKill(P.ProcessID,SIGKILL);
      {$ELSE}
      P.Terminate(1);
      {$ENDIF}
      UntilMs:=GetTickCount64+500;
      while P.Running and (GetTickCount64<UntilMs) do Sleep(5);
    end;
  finally
    FreeAndNil(P);
  end;
end;

destructor TIsolatedCapture.Destroy;
begin Close; inherited Destroy; end;

function TIsolatedCapture.Backend:string; begin Result:=FBackend; end;
function TIsolatedCapture.Capabilities:TLdCapabilities; begin Result:=FCaps; end;
function TIsolatedCapture.Revision:QWord; begin Result:=FRevision; end;
function TIsolatedCapture.GuardDiagnostic:string; begin Result:=FDiagnostic; end;
function TIsolatedCapture.CheckAccess:TLdStatus;
var R:TReply;
begin Result:=Command(OpGuard,0,0,R); end;
function TIsolatedCapture.SetActivity(FPS:Integer):TLdStatus;
var R:TReply;
begin FCursor:=Default(TLdCursor); Result:=Command(OpRate,FPS,0,R); end;
function TIsolatedCapture.SetCaptureSize(MaxWidth,MaxHeight:Integer):TLdStatus;
var R:TReply;
begin FCursor:=Default(TLdCursor); Result:=Command(OpSize,MaxWidth,MaxHeight,R); end;
function TIsolatedCapture.ReadCursor(out Cursor:TLdCursor):TLdStatus;
begin Cursor:=Default(TLdCursor); Result:=CheckAccess; if Result=lsOk then Cursor:=FCursor; end;

function TIsolatedCapture.ReadSample(const R:TReply; out S:TLdCaptureSample):Boolean;
var I:Integer; D:TDisplayHeader;
begin
  S:=Default(TLdCaptureSample); Result:=False;
  if (R.Info.Width<1) or (R.Info.Width>LDMaxSide) or (R.Info.Height<1) or
    (R.Info.Height>LDMaxSide) or (Int64(R.Info.Width)*R.Info.Height>LDMaxPixels) or
    not (R.Info.Format in [pfRGB24,pfBGR24,pfBGRX32,pfBGRA32]) or
    (R.Info.Stride<>R.Info.Width*BytesPerPixel(R.Info.Format)) or
    (R.PixelBytes<>QWord(R.Info.Stride)*R.Info.Height) or
    (R.Displays>LDMaxDisplays) or (R.Sources>LDMaxDisplays) or (R.Areas>LDMaxPatches) or
    (R.CursorBytes>LDMaxCursorSide*LDMaxCursorSide*4) or
    (R.DamageKind<Ord(Low(TLdDamageKind))) or (R.DamageKind>Ord(High(TLdDamageKind))) then Exit;
  S.Frame.Info:=R.Info; S.Layout:=SurfaceLayout(R.Info.Width,R.Info.Height);
  S.Layout.Bounds:=R.Bounds; SetLength(S.Layout.Items,R.Displays);
  for I:=0 to Integer(R.Displays)-1 do begin
    if not Receive(D,SizeOf(D)) or (D.NameSize<1) or (D.NameSize>LDMaxDisplayName) then Exit;
    with S.Layout.Items[I] do begin
      Id:=D.Id; Bounds:=D.Bounds; PixelWidth:=D.W; PixelHeight:=D.H;
      SetLength(Name,D.NameSize); if not Receive(Name[1],D.NameSize) then Exit;
    end;
  end;
  if not ValidDisplayLayout(S.Layout) then Exit;
  SetLength(S.Sources,R.Sources);
  if (R.Sources>0) and not Receive(S.Sources[0],R.Sources*SizeOf(TLdCaptureSourceMetrics)) then Exit;
  S.NativeDamageKnown:=(R.Flags and 64)<>0; S.NativeDamageCount:=R.NativeDamageCount;
  S.Damage.Kind:=TLdDamageKind(R.DamageKind); S.Damage.BaseSequence:=R.DamageBase;
  SetLength(S.Damage.Areas,R.Areas);
  if (R.Areas>0) and not Receive(S.Damage.Areas[0],R.Areas*SizeOf(TLdRect)) then Exit;
  if not ValidDamage(S.Damage,S.Frame.Info) then Exit;
  S.DesktopRevision:=R.Revision; S.SourceGeneration:=R.SourceGeneration;
  S.NativeSequence:=R.NativeSequence; S.NativeTimeNs:=R.NativeTimeNs;
  S.PublishedAtMs:=R.PublishedAtMs; S.NewNativeImage:=(R.Flags and 1)<>0;
  S.ProtectedMasked:=(R.Flags and 2)<>0; S.CursorSampled:=(R.Flags and 4)<>0;
  S.Cursor.VisibilityKnown:=(R.Flags and 8)<>0;
  S.Cursor.Visible:=(R.Flags and 16)<>0; S.Cursor.PositionKnown:=(R.Flags and 32)<>0;
  S.Cursor.X:=R.X; S.Cursor.Y:=R.Y; S.Cursor.Width:=R.W; S.Cursor.Height:=R.H;
  S.Cursor.HotX:=R.HotX; S.Cursor.HotY:=R.HotY; S.Cursor.ShapeRevision:=R.CursorRevision;
  SetLength(S.Cursor.PremultipliedBGRA,R.CursorBytes);
  if (R.CursorBytes>0) and not Receive(S.Cursor.PremultipliedBGRA[1],R.CursorBytes) then Exit;
  if not ValidCursor(S.Cursor) then Exit;
  SetLength(S.Frame.Pixels,R.PixelBytes);
  if not Receive(S.Frame.Pixels[1],R.PixelBytes) then Exit;
  Result:=ValidCaptureSample(S) and not Cancelled;
end;

function TIsolatedCapture.NextSample(out Sample:TLdCaptureSample):TLdStatus;
var R:TReply;
begin
  Sample:=Default(TLdCaptureSample); FCursor:=Default(TLdCursor);
  Result:=Command(OpSample,0,0,R);
  if Result<>lsOk then Exit;
  try
    if not ReadSample(R,Sample) then begin
      Sample:=Default(TLdCaptureSample); Exit(Fault('Invalid or incomplete helper sample'));
    end;
    FCursor:=Sample.Cursor;
  except
    Sample:=Default(TLdCaptureSample); Result:=Fault('Capture IPC error');
  end;
end;

function TIsolatedCapture.Next(out Frame:TLdFrame):TLdStatus;
var S:TLdCaptureSample;
begin Result:=NextSample(S); Frame:=S.Frame; end;

function CreateIsolatedCapture(const O:TLdCaptureOptions):ILdCapture;
begin Result:=TIsolatedCapture.Create(O); end;

procedure RunIsolatedHelper(Factory:TLdDesktopServicesFactory);
var
  O:TLdCaptureOptions; Services:TLdDesktopServices;
  C:TCommand; R:TReply; S:TLdCaptureSample;
  G:ILdDesktopGuard; V:ILdDesktopRevision; A:ILdCaptureActivity; Z:ILdCaptureSize;
  InPipe,OutPipe:THandleStream;
  D:TDisplayHeader; Name:string; Status:TLdStatus;
  function Arg(N:Integer; Lo,Hi:Int64):Int64;
  begin
    if not TryStrToInt64(ParamStr(N),Result) or (Result<Lo) or (Result>Hi) then
      raise ELazDesk.Create('Invalid helper argument');
  end;
  procedure Header(St:TLdStatus);
  begin
    R:=Default(TReply); R.Magic:=IPCMagic; R.Status:=Ord(St);
    R.Caps:=Services.Capture.Capabilities-[capKeyboard,capMouse,capClipboard];
    R.Revision:=V.Revision;
  end;
  procedure SendSample;
  var I:Integer;
  begin
    R.Info:=S.Frame.Info; R.Bounds:=S.Layout.Bounds; R.Displays:=Length(S.Layout.Items);
    R.Sources:=Length(S.Sources); R.Areas:=Length(S.Damage.Areas); R.DamageKind:=Ord(S.Damage.Kind); R.DamageBase:=S.Damage.BaseSequence;
    R.PixelBytes:=Length(S.Frame.Pixels); R.CursorBytes:=Length(S.Cursor.PremultipliedBGRA);
    R.SourceGeneration:=S.SourceGeneration; R.NativeSequence:=S.NativeSequence;
    R.NativeTimeNs:=S.NativeTimeNs; R.PublishedAtMs:=S.PublishedAtMs;
    R.Flags:=Ord(S.NewNativeImage) or (Ord(S.ProtectedMasked) shl 1) or (Ord(S.CursorSampled) shl 2) or
      (Ord(S.Cursor.VisibilityKnown) shl 3) or (Ord(S.Cursor.Visible) shl 4) or (Ord(S.Cursor.PositionKnown) shl 5) or (Ord(S.NativeDamageKnown) shl 6);
    R.NativeDamageCount:=S.NativeDamageCount;
    R.X:=S.Cursor.X; R.Y:=S.Cursor.Y; R.W:=S.Cursor.Width; R.H:=S.Cursor.Height;
    R.HotX:=S.Cursor.HotX; R.HotY:=S.Cursor.HotY; R.CursorRevision:=S.Cursor.ShapeRevision;
    OutPipe.WriteBuffer(R,SizeOf(R));
    for I:=0 to High(S.Layout.Items) do begin
      with S.Layout.Items[I] do begin
        D.Id:=Id; D.Bounds:=Bounds; D.W:=PixelWidth; D.H:=PixelHeight; D.NameSize:=Length(Name);
      end;
      OutPipe.WriteBuffer(D,SizeOf(D));
      OutPipe.WriteBuffer(S.Layout.Items[I].Name[1],D.NameSize);
    end;
    if R.Sources>0 then OutPipe.WriteBuffer(S.Sources[0],R.Sources*SizeOf(TLdCaptureSourceMetrics));
    if R.Areas>0 then OutPipe.WriteBuffer(S.Damage.Areas[0],R.Areas*SizeOf(TLdRect));
    if R.CursorBytes>0 then OutPipe.WriteBuffer(S.Cursor.PremultipliedBGRA[1],R.CursorBytes);
    OutPipe.WriteBuffer(S.Frame.Pixels[1],R.PixelBytes);
  end;
begin
  if (ParamCount<>17) or (ParamStr(1)<>'--capture-ipc-v1') or not Assigned(Factory) then
    raise ELazDesk.Create('Private capture helper invocation required');
  O:=DefaultCaptureOptions; O.Backend:=ParamStr(2); O.Monitor:=Arg(3,0,LDMaxDisplays);
  if not TryStrToQWord(ParamStr(4),O.ExpectedNativeID) then raise ELazDesk.Create('Invalid display identity');
  O.FPS:=Arg(5,1,60); O.MaxWidth:=Arg(6,0,LDMaxSide); O.MaxHeight:=Arg(7,0,LDMaxSide);
  O.Region.X:=Arg(8,0,LDMaxSide); O.Region.Y:=Arg(9,0,LDMaxSide);
  O.Region.W:=Arg(10,0,LDMaxSide); O.Region.H:=Arg(11,0,LDMaxSide);
  O.CursorMode:=TLdNativeCursorMode(Arg(12,0,Ord(High(TLdNativeCursorMode))));
  O.SeparateCursor:=Arg(13,0,1)=1; O.PortalMultiple:=Arg(14,0,1)=1;
  O.AllowUnverifiedGuard:=Arg(15,0,1)=1; O.DisableSessionGuard:=Arg(16,0,1)=1;
  O.FastScaling:=Arg(17,0,1)=1;
  if not ValidCaptureOptions(O) then raise ELazDesk.Create('Invalid capture helper configuration');
  InPipe:=THandleStream.Create(TTextRec(Input).Handle);
  try
    OutPipe:=THandleStream.Create(TTextRec(Output).Handle);
    try
      Factory(O,False,Services);
      if not Supports(Services.Capture,ILdDesktopGuard,G) or
        not Supports(Services.Capture,ILdDesktopRevision,V) then raise ELazDesk.Create('Missing native guard');
      Supports(Services.Capture,ILdCaptureActivity,A); Supports(Services.Capture,ILdCaptureSize,Z);
      Status:=G.CheckAccess; Header(Status);
      Name:=Services.Capture.Backend; R.NameSize:=Length(Name);
      if (R.NameSize<1) or (R.NameSize>MaxBackend) then raise ELazDesk.Create('Invalid backend');
      OutPipe.WriteBuffer(R,SizeOf(R)); OutPipe.WriteBuffer(Name[1],R.NameSize);
      if not ((Status=lsOk) or ((Status=lsUnsupported) and O.AllowUnverifiedGuard)) then Exit;
      while True do begin
        try InPipe.ReadBuffer(C,SizeOf(C)); except on E:EReadError do Break; end;
        if C.Magic<>IPCMagic then Break;
        Status:=G.CheckAccess;
        if (Status=lsOk) or ((Status=lsUnsupported) and O.AllowUnverifiedGuard) then
          case C.Op of
            OpGuard:;
            OpSample:begin
              Status:=AcquireSample(Services.Capture,S,O.AllowUnverifiedGuard);
              if (Status=lsOk) and O.SeparateCursor and not S.CursorSampled and
                (Services.Cursor<>nil) and not (capCursorEmbedded in Services.Capture.Capabilities) then begin
                S.CursorSampled:=True;
                if Services.Cursor.ReadCursor(S.Cursor)<>lsOk then S.Cursor:=Default(TLdCursor);
                if not DesktopAccessAllowed(G,O.AllowUnverifiedGuard) or (V.Revision<>S.DesktopRevision) then
                  Status:=lsAgain;
              end;
            end;
            OpRate:if A<>nil then Status:=A.SetActivity(C.A) else Status:=lsUnsupported;
            OpSize:if Z<>nil then Status:=Z.SetCaptureSize(C.A,C.B) else Status:=lsUnsupported;
          else Break;
          end;
        Header(Status);
        if (C.Op=OpSample) and (Status=lsOk) then SendSample
        else OutPipe.WriteBuffer(R,SizeOf(R));
        S:=Default(TLdCaptureSample);
        if Status in [lsDenied,lsClosed] then Break;
      end;
    finally
      G:=nil; V:=nil; A:=nil; Z:=nil;
      Services.Cursor:=nil;
      if Services.Capture<>nil then Services.Capture.Close;
      Services:=Default(TLdDesktopServices); OutPipe.Free;
    end;
  finally InPipe.Free; end;
end;

end.
