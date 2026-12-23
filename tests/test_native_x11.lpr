program test_native_x11;

{$mode objfpc}{$H+}

// Exercises the REAL X11 backend, input included, on a private Xvfb server.
// Run it only through "build.py native-x11": it draws on the display and moves
// its pointer. The logind check is disabled because Xvfb has no login session.
uses
  cthreads, SysUtils, ctypes, lazdesk.core, lazdesk.capture, lazdesk.desktop,
  lazdesk.desktop.worker, lazdesk.input, lazdesk.platform.native;

function XOpenDisplay(Name: PAnsiChar): Pointer; cdecl; external 'libX11.so.6';
function XCloseDisplay(D: Pointer): CInt; cdecl; external 'libX11.so.6';
function XDefaultRootWindow(D: Pointer): CULong; cdecl; external 'libX11.so.6';
function XCreateSimpleWindow(D: Pointer; Parent: CULong; X, Y: CInt; W, H, Border: CUInt;
  BorderPixel, Background: CULong): CULong; cdecl; external 'libX11.so.6';
function XMapWindow(D: Pointer; W: CULong): CInt; cdecl; external 'libX11.so.6';
function XCreateGC(D: Pointer; W, Mask: CULong; Values: Pointer): Pointer; cdecl; external 'libX11.so.6';
function XSetForeground(D, GC: Pointer; Pixel: CULong): CInt; cdecl; external 'libX11.so.6';
function XFillRectangle(D: Pointer; W: CULong; GC: Pointer; X, Y: CInt; Width, Height: CUInt): CInt;
  cdecl; external 'libX11.so.6';
function XSync(D: Pointer; Discard: CInt): CInt; cdecl; external 'libX11.so.6';
function XQueryPointer(D: Pointer; W: CULong; out Root, Child: CULong; out RX, RY, WX, WY: CInt;
  out Mask: CUInt): CInt; cdecl; external 'libX11.so.6';

const
  SideW = 1920;
  SideH = 1080;

var
  D, GC: Pointer;
  Win: CULong;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure Fill(Color: CULong; X, Y, W, H: Integer);
begin
  XSetForeground(D, GC, Color);
  XFillRectangle(D, Win, GC, X, Y, W, H);
  XSync(D, 0);
end;

function Pixel(const F: TLdFrame; X, Y: Integer): Cardinal;
var
  At: Integer;
begin
  Check(F.Info.Format = pfRGB24, 'Unexpected pixel format');
  At := Y * F.Info.Stride + X * 3 + 1;
  Result := (Ord(F.Pixels[At]) shl 16) or (Ord(F.Pixels[At + 1]) shl 8) or Ord(F.Pixels[At + 2]);
end;

function Options: TLdCaptureOptions;
begin
  Result := DefaultCaptureOptions;
  Result.Backend := 'x11';
  Result.FPS := 60;
  Result.SeparateCursor := True;
  Result.DisableSessionGuard := True;
  Result.Revocation := CreateDesktopRevocation;
end;

function Open(const O: TLdCaptureOptions; Clipboard: Boolean = False): ILdCapture;
begin
  Result := CreateNativeDesktopWorker(O, Clipboard, False);
end;

function WaitColor(const C: ILdCapture; X, Y: Integer; Color: Cardinal): TLdCaptureSample;
var
  Samples: ILdCaptureSample;
  Poll: ILdDesktopPoll;
  Limit: QWord;
  S: TLdStatus;
begin
  Check(Supports(C, ILdCaptureSample, Samples) and Supports(C, ILdDesktopPoll, Poll), 'Contract');
  Limit := GetTickCount64 + 3000;
  repeat
    Poll.PollAccess;
    S := Samples.NextSample(Result);
    Check(S in [lsOk, lsAgain], 'Capture: ' + StatusText(S));
    if S = lsOk then
    begin
      Check(ValidCaptureSample(Result) and (Result.SourceGeneration > 0), 'Invalid sample');
      if Pixel(Result.Frame, X, Y) = Color then Exit;
    end;
    Sleep(2);
  until GetTickCount64 >= Limit;
  raise Exception.CreateFmt('Expected colour %.6x never captured', [Color]);
end;

function WaitInput(const C: ILdCapture; const Input: ILdInputInjector; const E: TLdInputEvent): TLdStatus;
var
  Poll: ILdDesktopPoll;
  Limit: QWord;
begin
  // lsAgain only means that the caller's revision or access decision is old.
  Check(Supports(C, ILdDesktopPoll, Poll), 'Contract');
  Limit := GetTickCount64 + 2000;
  repeat
    Poll.PollAccess;
    Result := Input.Inject(E);
    if Result <> lsAgain then Exit;
    Sleep(2);
  until GetTickCount64 >= Limit;
end;

procedure CheckPointer(const C: ILdCapture; const Input: ILdInputInjector; NX, NY: Word);
var
  E: TLdInputEvent;
  Root, Child: CULong;
  X, Y, WX, WY: CInt;
  Mask: CUInt;
  Deadline: QWord;
  Reached: Boolean;
begin
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  E.X := NX;
  E.Y := NY;
  Require(WaitInput(C, Input, E), 'Pointer');
  // The event travels on another connection, without a server round trip.
  Deadline := GetTickCount64 + 1000;
  repeat
    XQueryPointer(D, XDefaultRootWindow(D), Root, Child, X, Y, WX, WY, Mask);
    Reached := (Abs(X - Int64(NX) * (SideW - 1) div 65535) <= 1) and
      (Abs(Y - Int64(NY) * (SideH - 1) div 65535) <= 1);
    if not Reached then
      Sleep(1);
  until Reached or (GetTickCount64 > Deadline);
  Check(Reached, 'Pointer not at the requested position');
end;

procedure TestCapture;
var
  C: ILdCapture;
  Drive: ILdCaptureDrive;
  Size: ILdCaptureSize;
  O: TLdCaptureOptions;
  S, Next: TLdCaptureSample;
  Refused: Boolean;
begin
  O := Options;
  C := Open(O);
  Check(Supports(C, ILdCaptureDrive, Drive) and Supports(C, ILdCaptureSize, Size), 'Controls');
  Drive.SetCaptureRate(60);
  Fill($ff8040, 100, 100, 64, 64);
  S := WaitColor(C, 130, 130, $ff8040);
  Check((S.Frame.Info.Width = SideW) and (S.Frame.Info.Height = SideH), 'Native size');
  Check((Length(S.Sources) = 1) and (S.Sources[0].Width = SideW), 'Source metadata');
  Fill($0040ff, 100, 100, 64, 64);
  Next := WaitColor(C, 130, 130, $0040ff);
  Check((Next.NativeSequence > S.NativeSequence) and Next.NewNativeImage and
    (Next.DesktopRevision = S.DesktopRevision), 'Sequence or revision');
  Check(Pixel(S.Frame, 130, 130) = $ff8040, 'A published frame was modified');
  Require(Size.SetCaptureSize(960, 540), 'Resize');
  Next := WaitColor(C, 65, 65, $0040ff);
  Check((Next.Frame.Info.Width = 960) and (Next.Frame.Info.Height = 540) and
    (Next.DesktopRevision > S.DesktopRevision) and
    (Next.SourceGeneration > S.SourceGeneration), 'Stale geometry');
  Drive.SetCaptureRate(0);
  Drive.SetCaptureRate(30);
  WaitColor(C, 65, 65, $0040ff);
  O.Revocation.Revoke('test');
  Check(C.Next(Next.Frame) = lsDenied, 'Capture after revocation');
  C.Close;

  O := Options;
  O.Region.X := 100;
  O.Region.Y := 100;
  O.Region.W := 40;
  O.Region.H := 30;
  C := Open(O);
  Check(Supports(C, ILdCaptureDrive, Drive), 'Controls');
  Drive.SetCaptureRate(60);
  S := WaitColor(C, 0, 0, $0040ff);
  Check((S.Frame.Info.Width = 40) and (S.Frame.Info.Height = 30) and
    (Length(S.Layout.Items) = 0) and (S.Layout.Bounds.X = 100), 'Region geometry');
  C.Close;

  O := Options;
  O.Region.X := SideW - 10;
  O.Region.W := 40;
  O.Region.H := 40;
  Refused := False;
  try
    C := Open(O);
  except
    on ELazDesk do Refused := True;
  end;
  Check(Refused, 'Region outside the display accepted');
end;

procedure TestInput;
var
  C, Other: ILdCapture;
  Input: ILdInputInjector;
  Drive: ILdCaptureDrive;
  Size: ILdCaptureSize;
  Poll: ILdDesktopPoll;
  O: TLdCaptureOptions;
  E: TLdInputEvent;
  Refused: Boolean;
  S: TLdStatus;
begin
  O := Options;
  O.AllowInput := True;
  C := Open(O);
  Check(Supports(C, ILdInputInjector, Input) and Supports(C, ILdCaptureDrive, Drive) and
    Supports(C, ILdCaptureSize, Size) and Supports(C, ILdDesktopPoll, Poll), 'Controls');
  Check([capMouse, capKeyboard] * C.Capabilities = [capMouse, capKeyboard], 'Input capability');
  CheckPointer(C, Input, 0, 0);
  Drive.SetCaptureRate(60);
  CheckPointer(C, Input, 32768, 16384);
  CheckPointer(C, Input, 65535, 65535);

  // Coordinates from a superseded geometry must never be injected.
  Require(Size.SetCaptureSize(640, 360), 'Resize');
  Refused := False;
  try
    Other := Open(O);
  except
    on ELazDesk do Refused := True;
  end;
  Check(Refused, 'Two interactive contexts accepted');
  CheckPointer(C, Input, 1000, 1000);
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  E.Code := $41;
  E.Down := True;
  Require(WaitInput(C, Input, E), 'Key down');
  Input.ReleaseAll;
  O.Revocation.Revoke('test');
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  S := Input.Inject(E);
  Check(S = lsDenied, 'Input after revocation: ' + StatusText(S));
  Input := nil;
  C.Close;

  // The exclusive lease must be returned.
  O.Revocation := CreateDesktopRevocation;
  C := Open(O);
  C.Close;
end;

procedure MeasureInput;
var
  C: ILdCapture;
  Input: ILdInputInjector;
  Drive: ILdCaptureDrive;
  Poll: ILdDesktopPoll;
  O: TLdCaptureOptions;
  E: TLdInputEvent;
  I, N: Integer;
  T, Worst, Total: QWord;
begin
  O := Options;
  O.AllowInput := True;
  O.MaxWidth := 1280;
  O.MaxHeight := 720;
  C := Open(O);
  Check(Supports(C, ILdInputInjector, Input) and Supports(C, ILdCaptureDrive, Drive) and
    Supports(C, ILdDesktopPoll, Poll), 'Controls');
  Drive.SetCaptureRate(60);
  Worst := 0;
  Total := 0;
  N := 0;
  for I := 1 to 300 do
  begin
    Fill(Cardinal(I) * $010305 and $ffffff, 0, 0, SideW, SideH);
    E := Default(TLdInputEvent);
    E.Kind := ikMove;
    E.X := I * 200;
    E.Y := I * 200;
    Poll.PollAccess;
    T := GetTickCount64;
    if Input.Inject(E) = lsOk then
    begin
      T := GetTickCount64 - T;
      if T > Worst then Worst := T;
      Inc(Total, T);
      Inc(N);
    end;
    Sleep(3);
  end;
  Check(N > 150, 'Input refused too often during capture');
  WriteLn(Format('Input during capture: %d events, average %.1f ms, worst %d ms',
    [N, Total / N, Worst]));
  Input := nil;
  C.Close;
end;

begin
  D := XOpenDisplay(nil);
  Check(D <> nil, 'No X11 display');
  Win := XCreateSimpleWindow(D, XDefaultRootWindow(D), 0, 0, SideW, SideH, 0, 0, $202020);
  XMapWindow(D, Win);
  GC := XCreateGC(D, Win, 0, nil);
  XSync(D, 0);
  Sleep(100);
  Fill($202020, 0, 0, SideW, SideH);
  TestCapture;
  TestInput;
  MeasureInput;
  XCloseDisplay(D);
  WriteLn('PASS: native X11 capture, region, resize, input, exclusivity and revocation');
end.
