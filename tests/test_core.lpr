program test_core;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  Classes,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.feed,
  lazdesk.capture.selection,
  lazdesk.processing,
  lazdesk.compositor,
  lazdesk.codec,
  lazdesk.pipeline,
  lazdesk.transport,
  lazdesk.transport.memory,
  lazdesk.serialization,
  lazdesk.protocol,
  lazdesk.input,
  lazdesk.input.shared,
  lazdesk.clipboard,
  lazdesk.security,
  lazdesk.recording,
  lazdesk.recording.capture,
  lazdesk.recording.timeline,
  lazdesk.session,
  lazdesk.delta,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.flow,
  lazdesk.video.worker,
  lazdesk.tiles,
  lazdesk.video.fragments,
  lazdesk.surface.pool,
  lazdesk.presentation,
  lazdesk.capture.worker,
  lazdesk.desktop.worker,
  lazdesk.recording.session,
  lazdesk.clipboard.sync,
  lazdesk.metrics;

const
  Token = '01234567890123456789012345678901';  // deterministic test fixture only
procedure Check(B: Boolean; const Msg: string);
begin
  if not B then
    raise Exception.Create(Msg);
end;

type
  TMockInput = class(TInterfacedObject, ILdInputInjector)
  public
    Count, Released, Attempts: Integer;
    FailCode: Cardinal;
    FailAt: Integer;
    Last: TLdInputEvent;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TMockInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  Inc(Attempts);
  if (FailCode <> 0) and (E.Code = FailCode) then
    Exit(lsUnsupported);
  Inc(Count);
  Last := E;
  if (FailAt > 0) and (Count = FailAt) then
    Result := lsFailed
  else
    Result := lsOk;
end;

procedure TMockInput.ReleaseAll;
begin
  Inc(Released);
end;

// Deterministic transport with a transient outgoing-queue failure.
type
  TBusyTransport = class(TInterfacedObject, ILdTransport)
  private
    FInner: ILdTransport;
  public
    SendStatus: TLdStatus;
    constructor Create(const Inner: ILdTransport);
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
  end;

constructor TBusyTransport.Create(const Inner: ILdTransport);
begin
  inherited Create;
  FInner := Inner;
  SendStatus := lsOk;
end;

function TBusyTransport.Send(const Data: RawByteString): TLdStatus;
begin
  if SendStatus = lsOk then
    Result := FInner.Send(Data)
  else
    Result := SendStatus;
end;

function TBusyTransport.Receive(out Data: RawByteString): TLdStatus;
begin
  Result := FInner.Receive(Data);
end;

function TBusyTransport.Connected: Boolean;
begin
  Result := FInner.Connected;
end;

function TBusyTransport.Security: TLdChannelSecurity;
begin
  Result := FInner.Security;
end;

function TBusyTransport.MaxMessage: Integer;
begin
  Result := FInner.MaxMessage;
end;

procedure TBusyTransport.Close;
begin
  FInner.Close;
end;

type
  TRecoveringMockInput = class(TMockInput, ILdInputRecovery)
  public
    RecoveryBlocked: Boolean;
    function RetryRelease: TLdStatus;
  end;

function TRecoveringMockInput.RetryRelease: TLdStatus;
begin
  if RecoveryBlocked then
    Result := lsAgain
  else
    Result := lsOk;
end;

procedure TestSharedInput;
var
  Mock: TRecoveringMockInput;
  Native, A, B: ILdInputInjector;
  Hub: ILdSharedInput;
  E: TLdInputEvent;
  Before: Integer;
begin
  Mock := TRecoveringMockInput.Create;
  Native := Mock;
  Hub := CreateSharedInput(Native);
  A := Hub.NewPeer;
  B := Hub.NewPeer;
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  E.Code := $11;
  E.Down := True;
  Require(A.Inject(E), 'first Ctrl');
  Require(B.Inject(E), 'shared Ctrl');
  Check(Mock.Count = 1, 'one physical Ctrl down');
  Require(A.Inject(E), 'repeat from owner');
  Check(Mock.Count = 2, 'repeat forwarded');
  A.ReleaseAll;
  Check(Mock.Count = 2, 'other owner retains Ctrl');
  B.ReleaseAll;
  Check((Mock.Count = 3) and not Mock.Last.Down, 'last owner releases Ctrl');
  B.ReleaseAll;
  Check(Mock.Count = 3, 'idempotent release');
  E.Kind := ikButton;
  E.Code := 1;
  E.X := 100;
  E.Y := 200;
  Require(A.Inject(E), 'first button');
  Require(B.Inject(E), 'shared button');
  A := nil;  // peer destructor must only release its own references
  Check(Mock.Count = 4, 'disconnect preserves shared button');
  B.ReleaseAll;
  Check((Mock.Count = 5) and not Mock.Last.Down and (Mock.Last.X = 100), 'last button release');
  A := Hub.NewPeer;
  E.Kind := ikKey;
  E.Code := 65;
  Require(A.Inject(E), 'held before native failure');
  E.Code := 66;
  Mock.RecoveryBlocked := True;
  Mock.FailAt := Mock.Count + 1;
  Check(B.Inject(E) = lsFailed, 'native failure reported');
  Check(Mock.Released > 0, 'global native cleanup on failure');
  Mock.FailAt := 0;
  Before := Mock.Count;
  A.ReleaseAll;
  Check(Mock.Count = Before, 'old generation ignored after native reset');
  Check(B.Inject(E) = lsAgain, 'no input while physical release pending');
  Check(Mock.Count = Before, 'blocked call cannot reach OS');
  Mock.RecoveryBlocked := False;
  Require(Hub.RetryRelease, 'retry without active peer');
  E.Code := 65;
  Require(B.Inject(E), 'new generation down');
  B.ReleaseAll;
  Check(Mock.Count = Before + 2, 'new generation balanced');
  A := nil;
  B := nil;
  Hub := nil;
end;

procedure TestSharedSession;
const
  P: TLdPermissions = [lpView, lpKeyboard, lpMouse];
var
  Server: TLdRemoteServer;
  C1, C2, ReadOnlyClient: TLdRemoteClient;
  A, B, D, E, G, H: ILdTransport;
  Mock: TMockInput;
  Input: ILdInputInjector;
  S1, S2, S3: ILdFrameSink;
  Ev: TLdInputEvent;
  I, Before, Releases: Integer;
  Shortcut: TLdShortcutReceipt;
  Keys: TLdShortcutKeys;
  Events: TLdInputEvents;
  procedure Pump;
  begin
    Server.Step;
    C1.Poll;
    C2.Poll;
    ReadOnlyClient.Poll;
  end;
begin
  Mock := TMockInput.Create;
  Input := Mock;
  S1 := TLdLatestFrame.Create;
  S2 := TLdLatestFrame.Create;
  S3 := TLdLatestFrame.Create;
  CreateMemoryPair(A, B);
  CreateMemoryPair(D, E);
  CreateMemoryPair(G, H);
  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, P), CreateFixedAuthorization(P), 60, Input);
  C1 := nil;
  C2 := nil;
  ReadOnlyClient := nil;
  try
    Server.EnableSharedControl;
    Server.AddPeer(A);
    Server.AddPeer(D);
    Server.AddPeer(G);
    C1 := TLdRemoteClient.Create(B, CreateProtocol, S1, Token, lcRaw, P);
    C2 := TLdRemoteClient.Create(E, CreateProtocol, S2, Token, lcRaw, P, False, False);
    ReadOnlyClient := TLdRemoteClient.Create(H, CreateProtocol, S3, Token, lcRaw, [lpView]);
    for I := 1 to 25 do
    begin
      Pump;
      Sleep(5);
    end;
    Check(C1.ControlEnabled and not C2.ControlEnabled, 'initial independent intent');
    Check(lpKeyboard in C2.Permissions, 'view intent retains capability');
    Check(ReadOnlyClient.RequestControl(True) = lsDenied, 'no permission no control');
    Check(ReadOnlyClient.SendShortcut([$11, $43]) = lsDenied, 'readonly shortcut denied');
    Check(not BuildShortcut([$11, $11], Events) and
      not BuildShortcut([256], Events), 'invalid shortcut keys');
    Check(UnpackShortcutKeys(PackShortcutKeys([$11, $43]), Keys) and
      (Length(Keys) = 2) and (Keys[1] = $43), 'shortcut wire body');
    Check(not UnpackShortcutKeys(#17#17, Keys), 'duplicate wire key rejected');
    Ev := Default(TLdInputEvent);
    Ev.Kind := ikKey;
    Ev.Code := $11;
    Ev.Down := True;
    Check(C2.SendInput(Ev) = lsDenied, 'no injection before control');
    Require(C2.RequestControl(True), 'request shared control');
    Check(C2.ControlPending and (C2.SendInput(Ev) = lsDenied), 'pending no injection');
    Pump;
    Pump;
    Check(C1.ControlEnabled and C2.ControlEnabled, 'both control granted');
    Require(C1.SendInput(Ev), 'first logical key');
    Require(C2.SendInput(Ev), 'second logical key');
    Pump;
    Check(Mock.Count = 1, 'one native down');
    Require(C1.SendShortcut([$11, $43]), 'queue shortcut while held');
    Pump;
    Pump;
    Check(C1.TakeShortcutReceipt(Shortcut) and (Shortcut.Status = lsAgain) and
      (Shortcut.Applied = 0) and (Mock.Count = 1), 'shared shortcut refuses held input');
    Require(C1.RequestControl(False), 'first relinquish');
    Pump;
    Pump;
    Check(not C1.ControlEnabled and C2.ControlEnabled and (Mock.Count = 1),
      'relinquish preserves other controller');
    C2.Close;
    Pump;
    Check((Mock.Count = 2) and not Mock.Last.Down, 'disconnect final owner');
    Require(C1.RequestControl(True), 'reacquire control');
    Pump;
    Pump;
    Check(C1.ControlEnabled and (C1.State = ssActive), 'reacquired without reconnect');
    for I := 1 to 5 do
    begin
      Server.Step;
      C1.Poll;
      Sleep(20);
    end;
    Before := Mock.Count;
    Require(C1.SendShortcut([$11, $43]), 'queue shortcut');
    Server.Step;
    C1.Poll;
    Check(C1.TakeShortcutReceipt(Shortcut) and (Shortcut.Status = lsOk) and
      (Shortcut.Requested = 4) and (Shortcut.Applied = 4) and
      (Mock.Count = Before + 4) and (Mock.Last.Code = $11) and not Mock.Last.Down,
      'shortcut balanced press and reverse release');
    Check(not C1.TakeShortcutReceipt(Shortcut), 'receipt consumed once');
    Mock.FailCode := $43;
    Releases := Mock.Released;
    Require(C1.SendShortcut([$11, $43]), 'queue partial shortcut');
    Server.Step;
    C1.Poll;
    Check(C1.TakeShortcutReceipt(Shortcut) and (Shortcut.Status <> lsOk) and
      (Shortcut.Applied = 1) and (Mock.Released > Releases), 'partial shortcut releases held input');
    Mock.FailCode := 0;
  finally
    ReadOnlyClient.Free;
    C2.Free;
    C1.Free;
    Server.Free;
  end;
end;

procedure TestCursorInvert;
var
  F, Patch: TLdFrame;
  C, Restored: TLdCursor;
  R: TLdRect;
  FormatValue: TLdPixelFormat;
  Original: RawByteString;
begin
  for FormatValue := Low(TLdPixelFormat) to High(TLdPixelFormat) do
  begin
    F := NewFrame(2, 1, FormatValue, 1, 0);
    F.Pixels[1] := #12;
    F.Pixels[2] := #100;
    F.Pixels[3] := #240;
    if BytesPerPixel(FormatValue) = 4 then
      F.Pixels[4] := #123;
    Original := F.Pixels;
    C := Default(TLdCursor);
    C.Visible := True;
    C.PositionKnown := True;
    C.VisibilityKnown := True;
    C.Width := 1;
    C.Height := 1;
    C.ShapeRevision := 1;
    C.PremultipliedBGRA := LDCursorInvertPixel;
    Check(UnpackCursor(PackCursor(C), Restored), 'XOR marker survives serialization');
    Require(CursorPatch(F, Restored, R, Patch), 'XOR cursor patch');
    Check((Patch.Pixels[1] = #243) and (Patch.Pixels[2] = #155) and
      (Patch.Pixels[3] = #15) and (F.Pixels = Original), 'invert RGB without source mutation');
    if BytesPerPixel(FormatValue) = 4 then
      Check(Patch.Pixels[4] = #123, 'preserve destination alpha/padding');
  end;
end;

procedure TestFrames;
var
  C: ILdCapture;
  A, B, F, G: TLdFrame;
  D: ILdDamageDetector;
  Regions: TLdRects;
  E: TLdEncoded;
  Enc: ILdEncoder;
  Dec: ILdDecoder;
  Codec: TLdCodec;
  R: TLdRect;
  Co: ILdCompositor;
  P: TLdPatches;
  S: RawByteString;
begin
  C := CreateSyntheticCapture(31, 19);
  Require(C.Next(A), 'capture');
  Check(ValidFrame(A), 'valid frame');
  Require(ConvertFrame(A, pfBGRX32, B), 'convert');
  Require(ConvertFrame(B, pfRGB24, F), 'convert back');
  Check(F.Pixels = A.Pixels, 'conversion round trip');
  for Codec := lcRaw to lcRle do
  begin
    Enc := CreateEncoder(Codec);
    Dec := CreateDecoder(Codec);
    Require(Enc.Encode(A, E), 'encode');
    Require(Dec.Decode(E, F), 'decode');
    Check(F.Pixels = A.Pixels, 'lossless');
    S := PackEncoded(E);
    Check(UnpackEncoded(S, E), 'serialize');
    Check(not UnpackEncoded(Copy(S, 1, Length(S) - 1), E), 'truncated');
  end;
  R.X := 0;
  R.Y := 0;
  R.W := 1;
  R.H := 1;
  F := A;
  Require(C.Next(B), 'capture B');
  Require(CropFrame(B, R, G), 'crop');
  Co := CreateCompositor;
  Require(Co.Reset(A), 'compositor reset');
  SetLength(P, 1);
  P[0].Area := R;
  P[0].Frame := G;
  Require(Co.Apply(A.Info.Sequence, B.Info.Sequence, P), 'patch');
  Check(Co.Snapshot(F), 'snapshot');
  Check(F.Pixels <> A.Pixels, 'changed');
  Check(A.Pixels[1] <> F.Pixels[1], 'shared snapshot preserved');
  Check(Co.Apply(A.Info.Sequence, B.Info.Sequence, P) = lsInvalid, 'stale patch');
  D := CreateDamageDetector(16);
  Require(D.Compare(A, A, Regions), 'damage same');
  Check(Length(Regions) = 0, 'no damage');
  Require(D.Compare(B, A, Regions), 'damage');
  Check(Length(Regions) > 0, 'damage detected');
  E.Info := A.Info;
  E.Codec := lcRle;
  E.KeyFrame := True;
  E.Data := #0#1;
  Check(Dec.Decode(E, F) = lsInvalid, 'malformed RLE');
  C.Close;
  Check(C.Next(A) = lsClosed, 'closed capture');
end;

procedure TestWire;
var
  P: ILdProtocol;
  M: TLdMessage;
  E, F: TLdInputEvent;
  S: RawByteString;
  I, J: Integer;
begin
  P := CreateProtocol;
  S := P.Pack(mkHeartbeat, '');
  Check(P.Unpack(S, M), 'heartbeat');
  S[3] := #99;
  Check(not P.Unpack(S, M), 'unknown version');
  E := Default(TLdInputEvent);
  E.Kind := ikWheel;
  E.Wheel := -4;
  Check(UnpackInput(PackInput(E), F) and (F.Wheel = -4), 'signed wheel');
  RandSeed := 42;
  for I := 1 to 5000 do
  begin
    SetLength(S, Random(64));
    for J := 1 to Length(S) do
      S[J] := AnsiChar(Random(256));
    P.Unpack(S, M);
    UnpackInput(S, F);
  end;
end;

procedure TestUnicodeInput;
const
  // ASCII punctuation, French accents, Euro and a supplementary scalar.
  Expected: array[0..8] of Cardinal = (Ord('.'), Ord(','), Ord('/'), Ord('@'),
    Ord('|'), $e9, $e0, $20ac, $1f600);
var
  Events: TLdInputEvents;
  E: TLdInputEvent;
  I: Integer;
begin
  Check(DecodeInputText('.,/@|' + #$c3#$a9#$c3#$a0#$e2#$82#$ac#$f0#$9f#$98#$80,
    Events), 'Decode UTF-8 keyboard commit');
  Check(Length(Events) = Length(Expected), 'One event per scalar');
  for I := 0 to High(Events) do
  begin
    Check((Events[I].Kind = ikText) and not Events[I].Down and
      (Events[I].Code = Expected[I]), 'Correct Unicode scalar');
    Check(UnpackInput(PackInput(Events[I]), E) and (E.Kind = ikText) and
      (E.Code = Expected[I]), 'Unicode input wire round trip');
  end;
  Check(IsPrintableKey($be) and IsPrintableKey($bf) and IsPrintableKey($df) and
    IsPrintableKey($e2), 'OEM/ISO punctuation candidates');
  Check(not IsPrintableKey($0d) and not IsPrintableKey($09) and
    not IsPrintableKey($70) and not IsPrintableKey($11), 'Control/navigation stay keys');
  Check(not DecodeInputText(#$c0#$af, Events) and (Length(Events) = 0), 'Overlong UTF-8');
  Check(not DecodeInputText('a' + #$e2#$82, Events) and (Length(Events) = 0), 'Truncated UTF-8');
  Check(not DecodeInputText(#$ed#$a0#$80, Events), 'UTF-8 surrogate');
  Check(not DecodeInputText(#$f4#$90#$80#$80, Events), 'Out of Unicode range');
  Check(not DecodeInputText(#9, Events) and not DecodeInputText(#13, Events), 'Control text');
  Check(not DecodeInputText(StringOfChar('a', LDMaxInputText + 1), Events), 'Text commit bound');
end;

procedure TestMemory;
var
  A, B: ILdTransport;
  Box: ILdMailbox;
  S: RawByteString;
begin
  CreateMemoryPair(A, B, 1);
  Require(A.Send('a'), 'send');
  Check(A.Send('b') = lsFull, 'bounded queue');
  Require(B.Receive(S), 'recv');
  Check(S = 'a', 'ordered');
  A.Close;
  Check(not B.Connected, 'peer closed');
  Box := CreateMailbox(1, 16);
  Require(Box.Push('x'), 'diagnostic queue');
  Check(Box.Push('y') = lsFull, 'diagnostic queue full');
  Box.CloseWithReason('queue full');
  Box.CloseWithReason('later socket closed');
  Box.Close;
  Check((Box.DisconnectReason = 'queue full') and (Box.Pop(S) = lsClosed),
    'Preserve first closure reason');
end;

procedure TestRecording;
var
  W: ILdRecordingWriter;
  R: ILdRecordingReader;
  C: ILdCapture;
  E: TLdEncoded;
  F: TLdFrame;
  Name: string;
  Stream: TFileStream;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldn');
  try
    C := CreateSyntheticCapture(17, 13);
    Require(C.Next(F), 'record capture');
    Require(CreateEncoder(lcRle).Encode(F, E), 'record encode');
    W := CreateRecordingWriter(Name);
    Require(W.ConsumeEncoded(E), 'write');
    Require(W.Finish, 'finish');
    W := nil;
    R := OpenRecording(Name);
    Require(R.Next(E), 'read');
    Check(R.Next(E) = lsClosed, 'clean end');
    R := nil;
    R := OpenRecording(Name);
    C := CreateRecordingCapture(R);
    Require(C.Next(F), 'play');
    Check(ValidFrame(F), 'play frame');
    C.Close;
    R := nil;
    Stream := TFileStream.Create(Name, fmOpenReadWrite);
    try
      Stream.Size := Stream.Size - 1;
    finally
      Stream.Free;
    end;
    R := OpenRecording(Name);
    Require(R.Next(E), 'read prefix');
    Check(R.Next(E) = lsInvalid, 'truncated footer');
    R := nil;
  finally
    DeleteFile(Name);
  end;
end;

procedure TestPipeline;
var
  C: ILdCapture;
  P: TLdPipeline;
  O1, O2: TLdLatestFrame;
  A, B: ILdFrameSink;
  F: TLdFrame;
begin
  C := CreateSyntheticCapture(80, 60);
  O1 := TLdLatestFrame.Create;
  A := O1;
  O2 := TLdLatestFrame.Create;
  B := O2;
  P := TLdPipeline.Create(C);
  try
    P.AddSink(A);
    P.AddSink(TLdProcessSink.Create(CreateResize(20, 15), B));
    Require(P.Step, 'pipeline');
    Check(O1.Snapshot(F) and (F.Info.Width = 80), 'raw branch');
    Check(O2.Snapshot(F) and (F.Info.Width = 20), 'resize branch');
  finally
    P.Free;
  end;
end;

procedure TestSession;
var
  Server: TLdRemoteServer;
  C1, C2: TLdRemoteClient;
  A, B, D, E: ILdTransport;
  Mock: TMockInput;
  Input: ILdInputInjector;
  Latest, Latest2: TLdLatestFrame;
  Sink, Sink2: ILdFrameSink;
  I: Integer;
  Ev: TLdInputEvent;
  F: TLdFrame;
  Clip: ILdClipboard;
  S: TLdStatus;
  Text: RawByteString;
begin
  Mock := TMockInput.Create;
  Input := Mock;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Latest2 := TLdLatestFrame.Create;
  Sink2 := Latest2;
  Clip := CreateMemoryClipboard;
  CreateMemoryPair(A, B);
  CreateMemoryPair(D, E);
  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView, lpKeyboard, lpMouse, lpClipboardRead]),
    CreateFixedAuthorization([lpView, lpKeyboard, lpMouse, lpClipboardRead]), 60, Input, Clip);
  C1 := nil;
  C2 := nil;
  try
    Server.AddPeer(A);
    Server.AddPeer(D);
    C1 := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView, lpKeyboard,
      lpClipboardRead]);
    C2 := TLdRemoteClient.Create(E, CreateProtocol, Sink2, Token, lcRaw, [lpView, lpKeyboard]);
    for I := 1 to 20 do
    begin
      Server.Step;
      C1.Poll;
      C2.Poll;
      Sleep(5);
    end;
    Check(C1.State = ssActive, 'first authenticated');
    Check(C2.State = ssActive, 'second authenticated');
    Check(lpKeyboard in C1.Permissions, 'control grant');
    Check(not (lpKeyboard in C2.Permissions), 'single controller');
    Check(Latest.Snapshot(F), 'frame delivered');
    Check(Latest2.Snapshot(F), 'second frame');
    Ev := Default(TLdInputEvent);
    Ev.Kind := ikKey;
    Ev.Code := 65;
    Ev.Down := True;
    Check(C2.SendInput(Ev) = lsDenied, 'view cannot control');
    Require(C1.SendInput(Ev), 'controller send');
    Server.Step;
    Check(Mock.Count = 1, 'input injected');
    Require(Clip.WriteText('hello'), 'clipboard write local');
    Require(C1.RequestClipboardRead, 'clipboard request');
    Server.Step;
    C1.Poll;
    Check(C1.ClipboardReply(S, Text) and (S = lsOk) and (Text = 'hello'), 'clipboard result');
    C1.Close;
    Server.Step;
    Check(Mock.Released > 0, 'input released');
    Server.RevokeAll;
  finally
    C1.Free;
    C2.Free;
    Server.Free;
  end;
  CreateMemoryPair(A, B);
  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  C1 := nil;
  try
    Server.AddPeer(A);
    C1 := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token + 'wrong', lcRaw, [lpView]);
    Server.Step;
    C1.Poll;
    Check(C1.State = ssClosed, 'wrong token rejected');
  finally
    C1.Free;
    Server.Free;
  end;
end;

type
  TSparseCapture = class(TInterfacedObject, ILdCapture)
  private
    FSeq: QWord;
    FClosed: Boolean;
  public
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

  TTestGuard = class(TInterfacedObject, ILdDesktopGuard, ILdDesktopRevision)
  public
    Access: TLdStatus;
    CurrentRevision: QWord;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
  end;

  TTestCursor = class(TInterfacedObject, ILdCursorProvider)
  public
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
  end;

function TSparseCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  Inc(FSeq);
  Frame := NewFrame(256, 256, pfRGB24, FSeq, FSeq);
  Frame.Pixels[1] := AnsiChar(FSeq and 255);
  Result := lsOk;
end;

function TSparseCapture.Backend: string;
begin
  Result := 'sparse-test';
end;

function TSparseCapture.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capMultiInstance];
end;

procedure TSparseCapture.Close;
begin
  FClosed := True;
end;

function TTestGuard.CheckAccess: TLdStatus;
begin
  Result := Access;
end;

function TTestGuard.Revision: QWord;
begin
  Result := CurrentRevision;
end;

function TTestCursor.ReadCursor(out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  Cursor.Visible := True;
  Cursor.PositionKnown := True;
  Cursor.VisibilityKnown := True;
  Cursor.X := 0;
  Cursor.Y := 0;
  Cursor.Width := 1;
  Cursor.Height := 1;
  Cursor.ShapeRevision := 1;
  Cursor.PremultipliedBGRA := #0#0#255#255;
  Result := lsOk;
end;

procedure TestDeltaAndCursor;
var
  A, B, F, Patch: TLdFrame;
  U, V: TLdEncodedUpdate;
  C: ILdCapture;
  Co: ILdCompositor;
  Enc: ILdEncoder;
  Dec: ILdDecoder;
  S: RawByteString;
  Cursor, Restored: TLdCursor;
  R: TLdRect;
  Provider: ILdCursorProvider;
begin
  C := TSparseCapture.Create;
  Require(C.Next(A), 'base');
  Require(C.Next(B), 'changed');
  Enc := CreateEncoder(lcRaw);
  Dec := CreateDecoder(lcRaw);
  Co := CreateCompositor;
  Require(EncodeDelta(B, A, CreateDamageDetector(64), Enc, LDMaxPayload - 8, U), 'sparse delta');
  Check(Length(U.Patches) = 1, 'only changed tile');
  S := PackDelta(U);
  Check(S <> '', 'pack delta');
  Check(UnpackDelta(S, V), 'unpack delta');
  Require(Co.Reset(A), 'reset base');
  Require(ApplyEncodedDelta(V, Dec, Co), 'apply delta');
  Check(Co.Snapshot(F) and (F.Pixels = B.Pixels) and (F.Info.Sequence = B.Info.Sequence),
    'reconstruction');
  Check(ApplyEncodedDelta(V, Dec, Co) = lsInvalid, 'reject stale base');
  Check(not UnpackDelta(Copy(S, 1, Length(S) - 1), V), 'truncated delta');
  Put32(S, 25, High(Cardinal));
  Check(not UnpackDelta(S, V), 'excessive patch count');
  Check(Co.Snapshot(F) and (F.Pixels = B.Pixels), 'rejection preserves surface');
  F := B;
  Inc(F.Info.Sequence);
  Check(EncodeDelta(F, B, CreateDamageDetector(64), Enc, LDMaxPayload - 8, U) = lsAgain,
    'unchanged');
  Provider := TTestCursor.Create;
  Require(Provider.ReadCursor(Cursor), 'cursor provider');
  S := PackCursor(Cursor);
  Check(UnpackCursor(S, Restored), 'cursor wire');
  Require(CursorPatch(A, Restored, R, Patch), 'cursor blend');
  Check((R.W = 1) and (R.H = 1) and (Patch.Pixels[1] = #255) and (A.Pixels[1] = #1),
    'cursor independent of source');
  Check(not UnpackCursor(Copy(S, 1, Length(S) - 1), Restored), 'truncated cursor');
  Cursor.Width := 257;
  Check(PackCursor(Cursor) = '', 'oversized cursor');
end;

procedure TestSessionRecording;
var
  Name: string;
  W: ILdSessionRecordingWriter;
  R: ILdSessionRecordingReader;
  Legacy: ILdRecordingWriter;
  Old: ILdRecordingReader;
  Player: TLdRecordingPlayback;
  Timeline: TLdRecordingTimeline;
  C: ILdCapture;
  A, B, F: TLdFrame;
  Enc: ILdEncoder;
  E: TLdRecordEvent;
  Encoded: TLdEncoded;
  Provider: ILdCursorProvider;
  Stream: TFileStream;
  ByteValue: Byte;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldr');
  Player := nil;
  Timeline := TLdRecordingTimeline.Create;
  try
    C := TSparseCapture.Create;
    Require(C.Next(A), 'record base');
    Require(C.Next(B), 'record delta frame');
    Enc := CreateEncoder(lcRaw);
    W := CreateSessionRecordingWriter(Name);
    E := Default(TLdRecordEvent);
    E.Kind := rkInput;
    E.Input.Kind := ikKey;
    E.Input.Code := $41;
    E.Input.Down := True;
    Check(W.WriteEvent(E) = lsDenied, 'keyboard track off by default');
    E.Input.Kind := ikText;
    E.Input.Down := False;
    Check(W.WriteEvent(E) = lsDenied, 'text track off by default');
    E.Input := Default(TLdInputEvent);
    Check(W.WriteEvent(E) = lsDenied, 'mouse track off by default');
    W := nil;

    W := CreateSessionRecordingWriter(Name, [rtMouse, rtKeyboard, rtText]);
    E := Default(TLdRecordEvent);
    E.Kind := rkLayout;
    E.Layout := SurfaceLayout(A.Info.Width, A.Info.Height);
    Require(W.WriteEvent(E), 'record layout');
    E := Default(TLdRecordEvent);
    E.Kind := rkCursor;
    Provider := TTestCursor.Create;
    Require(Provider.ReadCursor(E.Cursor), 'record cursor source');
    Require(W.WriteEvent(E), 'record cursor');
    E := Default(TLdRecordEvent);
    E.Kind := rkFrame;
    E.TimeMs := 10;
    Require(Enc.Encode(A, E.Encoded), 'encode recording base');
    Require(W.WriteEvent(E), 'record full');
    E := Default(TLdRecordEvent);
    E.Kind := rkDelta;
    E.TimeMs := 100;
    Require(EncodeDelta(B, A, CreateDamageDetector(64), Enc, LDMaxPayload - 8,
      E.Delta), 'record sparse delta');
    Require(W.WriteEvent(E), 'record delta');
    Check(W.WriteEvent(E) = lsInvalid, 'reject repeated base');
    E := Default(TLdRecordEvent);
    E.Kind := rkInput;
    E.TimeMs := 120;
    E.Input.Kind := ikButton;
    E.Input.Code := 1;
    E.Input.Down := True;
    Require(W.WriteEvent(E), 'record click');
    E.Input := Default(TLdInputEvent);
    E.Input.Kind := ikKey;
    E.Input.Code := $41;
    E.Input.Down := True;
    Require(W.WriteEvent(E), 'record key');
    E.Input := Default(TLdInputEvent);
    E.Input.Kind := ikText;
    E.Input.Code := $20ac;
    Require(W.WriteEvent(E), 'record Unicode');
    E.TimeMs := 119;
    Check(W.WriteEvent(E) = lsInvalid, 'reject backwards time');
    E := Default(TLdRecordEvent);
    E.Kind := rkTextReceipt;
    E.TimeMs := 130;
    E.Receipt.RequestId := 1;
    E.Receipt.Requested := 1;
    E.Receipt.Injected := 1;
    E.Receipt.Status := lsOk;
    Require(W.WriteEvent(E), 'record receipt');
    E := Default(TLdRecordEvent);
    E.Kind := rkMarker;
    E.TimeMs := 140;
    E.Marker := 'checkpoint';
    Require(W.WriteEvent(E), 'record marker');
    E := Default(TLdRecordEvent);
    E.Kind := rkFrame;
    E.TimeMs := 200;
    Require(Enc.Encode(B, E.Encoded), 'encode second keyframe');
    Require(W.WriteEvent(E), 'record second keyframe');
    E := Default(TLdRecordEvent);
    E.Kind := rkEpoch;
    E.TimeMs := 300;
    E.Epoch := 2;
    Require(W.WriteEvent(E), 'record epoch');
    E.Kind := rkDelta;
    E.TimeMs := 310;
    Check(W.WriteEvent(E) = lsInvalid, 'epoch needs full frame');
    E := Default(TLdRecordEvent);
    E.Kind := rkFrame;
    E.TimeMs := 400;
    Require(Enc.Encode(A, E.Encoded), 'encode epoch base');
    Require(W.WriteEvent(E), 'record epoch base');
    Require(W.Finish, 'finish v2');
    Require(W.Finish, 'finish idempotent');
    W := nil;
    R := OpenSessionRecording(Name);
    Check(R.FormatVersion = 2, 'v2 magic');
    Require(R.BuildIndex, 'scan v2');
    Check(R.DurationMs >= 400, 'relative duration');
    Require(Timeline.Build(R), 'index all v2 tracks');
    Check((Timeline.Count = 12) and (Timeline.Through(0) = 2) and
      (Timeline.Through(119) = 4) and (Timeline.Through(120) = 7),
      'Timeline preserves same-time input order and excludes end');
    Check((Timeline[4].Track = ttButton) and (Timeline[5].Track = ttKey) and
      (Timeline[6].Track = ttText) and (Timeline[6].Detail = 'U+20AC'),
      'Timeline classifies typed events');
    Check((Timeline.TrackCount(ttFrame) = 3) and
      (Timeline.TrackCount(ttDelta) = 1) and (Timeline.TrackCount(ttReceipt) = 1),
      'Timeline independent track counts');
    Player := TLdRecordingPlayback.Create(R);
    Require(Player.Seek(105), 'seek delta');
    F := Player.Frame;
    Check(F.Pixels = B.Pixels, 'seek reconstructed delta');
    Check(Player.Cursor.Visible and (Player.Layout.Width = A.Info.Width), 'seek metadata');
    Require(Player.Step(E), 'step click');
    Check((E.Kind = rkInput) and (E.Input.Kind = ikButton), 'click decoded');
    Require(Player.Step(E), 'step key');
    Check((E.Kind = rkInput) and (E.Input.Code = $41), 'key decoded');
    Require(Player.Step(E), 'step unicode');
    Check((E.Kind = rkInput) and (E.Input.Code = $20ac), 'Unicode decoded');
    Require(Player.Step(E), 'step receipt');
    Check((E.Kind = rkTextReceipt) and (E.Receipt.Injected = 1), 'receipt decoded');
    Require(Player.Step(E), 'step marker');
    Check((E.Kind = rkMarker) and (E.Marker = 'checkpoint'), 'marker decoded');
    Require(Player.Seek(210), 'seek second keyframe');
    Check(Player.Cursor.Visible and (Player.Layout.Width = A.Info.Width), 'keyframe prior metadata restored');
    Require(Player.Seek(350), 'seek empty epoch');
    Check(not ValidFrame(Player.Frame) and not Player.Cursor.Visible and
      (Player.Layout.Width = 0), 'epoch clears state');
    Check(Player.Seek(400) in [lsOk, lsClosed], 'seek epoch base');
    Check((Player.Frame.Pixels = A.Pixels) and not Player.Cursor.Visible, 'new base, no stale cursor');
    FreeAndNil(Player);
    R := nil;
    Old := OpenRecording(Name);
    Require(Old.Next(Encoded), 'legacy encoded API full');
    Check(Old.Next(Encoded) = lsUnsupported, 'encoded API does not silently skip delta');
    Old := nil;
    C := CreateRecordingCapture(OpenRecording(Name));
    Require(C.Next(F), 'capture full');
    Require(C.Next(F), 'capture reconstruct delta');
    Check(F.Pixels = B.Pixels, 'capture delta');
    C.Close;
    C := nil;

    // Unknown kind, valid framing but invalid typed payload. Clear files do
    // not authenticate their contents; structural errors must still fail.
    Stream := TFileStream.Create(Name, fmOpenReadWrite);
    try
      Stream.Position := 25 + 4;
      ByteValue := 255;
      Stream.WriteBuffer(ByteValue, 1);
    finally
      Stream.Free;
    end;
    R := OpenSessionRecording(Name);
    Check(R.BuildIndex = lsInvalid, 'unknown record kind rejected');
    Check((Timeline.Build(R) = lsInvalid) and (Timeline.Count = 0), 'Clear invalid timeline');
    R := nil;

    Legacy := CreateLegacyRecordingWriter(Name);
    Require(Enc.Encode(A, Encoded), 'legacy encode');
    Encoded.Info.TimeMs := 1000;
    Require(Legacy.ConsumeEncoded(Encoded), 'legacy full');
    Require(Enc.Encode(B, Encoded), 'legacy encode 2');
    Encoded.Info.TimeMs := 1100;
    Require(Legacy.ConsumeEncoded(Encoded), 'legacy full 2');
    Require(Legacy.Finish, 'finish legacy');
    Legacy := nil;
    R := OpenSessionRecording(Name);
    Check(R.FormatVersion = 1, 'legacy magic');
    Require(R.BuildIndex, 'scan legacy');
    Check(R.DurationMs = 100, 'legacy relative time');
    Require(Timeline.Build(R), 'legacy event timeline');
    Check((Timeline.Count = 2) and (Timeline.Through(0) = 1) and
      (Timeline.Through(100) = 2) and (Timeline.TrackCount(ttFrame) = 2),
      'Legacy events indexed with relative times');
    Player := TLdRecordingPlayback.Create(R);
    Check(Player.Seek(100) = lsClosed, 'seek legacy end');
    Check(Player.Frame.Pixels = B.Pixels, 'legacy seek pixels');
  finally
    Timeline.Free;
    Player.Free;
    R := nil;
    W := nil;
    Legacy := nil;
    Old := nil;
    C := nil;
    DeleteFile(Name);
  end;
end;

procedure TestRecordingDiagnostics;
var
  Name: string;
  W: ILdSessionRecordingWriter;
  R: ILdSessionRecordingReader;
  D: ILdRecordingDiagnostics;
  E: TLdRecordEvent;
  Stream: TFileStream;
  B: Byte;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldi');
  try
    W := CreateSessionRecordingWriter(Name);
    E := Default(TLdRecordEvent);
    E.Kind := rkMarker;
    E.Marker := 'x';
    Require(W.WriteEvent(E), 'diagnostic marker');
    W := nil;  // intentionally omit Finish
    R := OpenSessionRecording(Name);
    Check(Supports(R, ILdRecordingDiagnostics, D), 'recording diagnostics supported');
    Check(R.BuildIndex = lsInvalid, 'reject missing terminator');
    Check(Pos('Block 1 at byte 39: Missing end marker', D.LastError) = 1,
      'missing footer diagnostic survives index rewind');
    Check(R.BuildIndex = lsInvalid, 'repeated indexing rejects incomplete file');
    D := nil;
    R := nil;

    W := CreateSessionRecordingWriter(Name);
    Require(W.WriteEvent(E), 'complete marker');
    Require(W.Finish, 'complete footer');
    W := nil;
    R := OpenSessionRecording(Name);
    Check(Supports(R, ILdRecordingDiagnostics, D), 'complete recording diagnostics');
    Require(R.BuildIndex, 'valid recording index');
    Check(D.LastError = '', 'valid file has no diagnostic');
    D := nil;
    R := nil;
    Stream := TFileStream.Create(Name, fmOpenReadWrite);
    try
      Stream.Size := Stream.Size - 1;
    finally
      Stream.Free;
    end;
    R := OpenSessionRecording(Name);
    Check(Supports(R, ILdRecordingDiagnostics, D), 'truncated diagnostics');
    Check(R.BuildIndex = lsInvalid, 'truncated footer refused');
    Check(Pos('Block 1 at byte 39: Truncated block payload', D.LastError) = 1,
      'truncated footer location');
    D := nil;
    R := nil;
    Stream := TFileStream.Create(Name, fmOpenReadWrite);
    try
      Stream.Position := 29;
      B := 255;
      Stream.WriteBuffer(B, 1);
    finally
      Stream.Free;
    end;
    R := OpenSessionRecording(Name);
    Check(Supports(R, ILdRecordingDiagnostics, D), 'unknown kind diagnostics');
    Check(R.BuildIndex = lsInvalid, 'unknown event refused');
    Check(Pos('Block 0 at byte 25: Unknown record type: 255', D.LastError) = 1,
      'unknown event diagnostic');
  finally
    D := nil;
    R := nil;
    W := nil;
    DeleteFile(Name);
  end;
end;

procedure TestMouseTimeline;
var
  Name: string;
  W: ILdSessionRecordingWriter;
  R: ILdSessionRecordingReader;
  T: TLdRecordingTimeline;
  E: TLdRecordEvent;
  Player: TLdRecordingPlayback;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldt');
  T := TLdRecordingTimeline.Create;
  Player := nil;
  try
    W := CreateSessionRecordingWriter(Name, [rtMouse]);
    E := Default(TLdRecordEvent);
    E.Kind := rkInput;
    E.TimeMs := 10;
    E.Input.Kind := ikMove;
    E.Input.X := 123;
    E.Input.Y := 456;
    Require(W.WriteEvent(E), 'record timeline move');
    E.Input.Kind := ikWheel;
    E.Input.Wheel := -1;
    Require(W.WriteEvent(E), 'record same-time wheel');
    Require(W.Finish, 'finish timeline');
    W := nil;
    R := OpenSessionRecording(Name);
    Require(T.Build(R), 'mouse timeline');
    Check((T.Count = 2) and (T[0].Track = ttMove) and (T[1].Track = ttWheel) and
      (T.Through(9) = 0) and (T.Through(10) = 2) and
      (T.TrackCount(ttFrame) = 0), 'Mouse tracks and equal timestamp');
    Player := TLdRecordingPlayback.Create(R);
    Require(Player.Seek(0), 'timeline scan rewinds reader');
    Require(Player.Step(E), 'step move only');
    Check(E.Input.Kind = ikMove, 'First ordinal at tied time');
    Require(Player.Step(E), 'step wheel only');
    Check(E.Input.Kind = ikWheel, 'Second ordinal at tied time');
  finally
    Player.Free;
    T.Free;
    R := nil;
    W := nil;
    DeleteFile(Name);
  end;
end;

procedure TestIndependentRecordingFixture(const Name: string);
var
  R: ILdSessionRecordingReader;
  Player: TLdRecordingPlayback;
  Timeline: TLdRecordingTimeline;
  F: TLdFrame;
  P: Integer;
begin
  R := OpenSessionRecording(Name);
  Require(R.BuildIndex, 'index independent Python fixture');
  Check((R.FormatVersion = 2) and (R.DurationMs = 3000), 'fixture duration');
  Timeline := TLdRecordingTimeline.Create;
  try
    Require(Timeline.Build(R), 'fixture timeline');
    Check((Timeline.Count = 15) and (Timeline.Through(0) = 4) and
      (Timeline.Through(699) = 5) and (Timeline.Through(700) = 6) and
      (Timeline.Through(3000) = 15), 'Fixture event prefix');
    Check((Timeline.TrackCount(ttCursor) = 3) and
      (Timeline.TrackCount(ttButton) = 2) and (Timeline.TrackCount(ttKey) = 2) and
      (Timeline.TrackCount(ttText) = 1) and (Timeline.BinCount(ttEpoch, 0) = 1),
      'Fixture track bins');
  finally
    Timeline.Free;
  end;
  Player := TLdRecordingPlayback.Create(R);
  try
    Require(Player.Seek(700), 'fixture seek delta');
    F := Player.Frame;
    Check(ValidFrame(F) and (F.Info.Width = 320) and (F.Info.Height = 180) and
      (F.Info.Sequence = 2), 'fixture frame geometry and sequence');
    P := 1 + (72 * 320 + 215) * 3;
    Check((Ord(F.Pixels[P]) = 218) and (Ord(F.Pixels[P + 1]) = 90) and
      (Ord(F.Pixels[P + 2]) = 67), 'fixture reconstructed patch');
    Check(Player.Cursor.Visible and (Player.Cursor.X = 50000), 'fixture cursor');
    Check(Length(Player.Layout.Items) = 2, 'fixture two displays');
    Require(Player.Seek(2200), 'fixture later keyframe');
    Check(Player.Cursor.X = 20000, 'fixture cursor after seek');
    Check(Player.AdvanceTo(3000) = lsClosed, 'fixture explicit end');
  finally
    Player.Free;
  end;
end;

procedure TestDeltaSession;
var
  Server: TLdRemoteServer;
  C1, C2: TLdRemoteClient;
  A, B, D, E, N, M: ILdTransport;
  Latest, Slow: TLdLatestFrame;
  Sink, SlowSink: ILdFrameSink;
  GuardObj: TTestGuard;
  Guard: ILdDesktopGuard;
  P: ILdCursorProvider;
  F, G: TLdFrame;
  Cursor: TLdCursor;
  I: Integer;
  Stats: TLdServerStats;
begin
  GuardObj := TTestGuard.Create;
  Guard := GuardObj;
  GuardObj.Access := lsOk;
  P := TTestCursor.Create;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Slow := TLdLatestFrame.Create;
  SlowSink := Slow;
  CreateMemoryPair(A, B);
  CreateMemoryPair(D, E);
  Server := TLdRemoteServer.Create(TSparseCapture.Create, CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  C1 := nil;
  C2 := nil;
  try
    Server.SetDesktopGuard(Guard);
    Server.SetCursorProvider(P);
    Server.AddPeer(A);
    Server.AddPeer(D);
    C1 := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    C2 := TLdRemoteClient.Create(E, CreateProtocol, SlowSink, Token, lcRaw, [lpView]);
    for I := 1 to 4 do
    begin
      Server.Step;
      C1.Poll;
      C2.Poll;
      Sleep(20);
    end;
    Check(C1.State = ssActive, 'fast active');
    Check(C2.State = ssActive, 'slow active');
    for I := 1 to 5 do
    begin
      Server.Step;
      C1.Poll;
      Sleep(20);
    end;
    Check(Latest.Snapshot(F) and Slow.Snapshot(G) and (F.Info.Sequence > G.Info.Sequence),
      'slow viewer does not block fast viewer');
    C2.Poll;
    for I := 1 to 4 do
    begin
      Server.Step;
      C1.Poll;
      C2.Poll;
      Sleep(20);
    end;
    Check(Latest.Snapshot(F) and Slow.Snapshot(G) and (F.Info.Sequence = G.Info.Sequence) and
      (F.Pixels = G.Pixels), 'slow viewer resynchronised');
    Stats := Server.Stats;
    Check((Stats.DeltaFrames > 0) and (Stats.FullFrames >= 3) and (Stats.CursorUpdates > 0),
      'actual partial/full/cursor traffic');
    Check(C1.CursorSnapshot(Cursor) and Cursor.Visible, 'separate cursor');
    GuardObj.Access := lsDenied;
    Check(Server.Step = lsDenied, 'guard revoked');
    Check(Server.Stopped, 'share stopped');
    C1.Poll;
    C2.Poll;
    Check((C1.State = ssClosed) and (C2.State = ssClosed), 'all viewers disconnected');
    GuardObj.Access := lsOk;
    CreateMemoryPair(N, M);
    Server.AddPeer(N);
    Check(not M.Connected, 'cannot resume revoked share');
  finally
    C1.Free;
    C2.Free;
    Server.Free;
  end;
end;

procedure TestUnverifiedSession;
var
  GuardObj: TTestGuard;
  Guard: ILdDesktopGuard;
  Status: TLdStatus;
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  A, B: ILdTransport;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
  I: Integer;
begin
  GuardObj := TTestGuard.Create;
  Guard := GuardObj;
  for Status := Low(TLdStatus) to High(TLdStatus) do
  begin
    GuardObj.Access := Status;
    Check(DesktopAccessAllowed(Guard, False) = (Status = lsOk),
      'Strict desktop guard policy');
    Check(DesktopAccessAllowed(Guard, True) = (Status in [lsOk, lsUnsupported]),
      'Unverified policy accepts only unavailable verification');
  end;

  GuardObj.Access := lsUnsupported;
  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  try
    Server.SetDesktopGuard(Guard);
    CreateMemoryPair(A, B);
    Server.AddPeer(A);
    Check((Server.ClientCount = 0) and not B.Connected,
      'Strict server rejects unverified desktop');
  finally
    Server.Free;
  end;

  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  Client := nil;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  try
    Server.SetDesktopGuard(Guard, True);
    CreateMemoryPair(A, B);
    Server.AddPeer(A);
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw,
      [lpView, lpMouse, lpKeyboard]);
    for I := 1 to 20 do
    begin
      Server.Step;
      Client.Poll;
      Sleep(5);
    end;
    Check((Client.State = ssActive) and Latest.Snapshot(Frame),
      'Explicit unverified policy allows sharing');
    Check(Client.Permissions = [lpView], 'Unverified policy grants no additional rights');

    GuardObj.Access := lsDenied;
    Check((Server.Step = lsDenied) and Server.Stopped,
      'Explicit denial revokes unverified sharing');
    Client.Poll;
    Check(Client.State = ssClosed, 'Revocation closes client');
    GuardObj.Access := lsOk;
    CreateMemoryPair(A, B);
    Server.AddPeer(A);
    Check(not B.Connected, 'Revoked share cannot be resumed');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestSessionDiagnostics;
var
  A, B: ILdTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Sink: ILdFrameSink;
  I: Integer;
  C: TLdCodec;
  Credential, Expected: RawByteString;
begin
  for I := 0 to 1 do
  begin
    CreateMemoryPair(A, B);
    Server := TLdServerSession.Create(A, CreateProtocol,
      CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]), lcRaw);
    Client := nil;
    try
      Sink := TLdLatestFrame.Create;
      if I = 0 then
      begin
        C := lcRle;
        Credential := Token;
        Expected := 'Codec mismatch';
      end
      else
      begin
        C := lcRaw;
        Credential := StringOfChar('x', 32);
        Expected := 'Authentication rejected';
      end;
      Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Credential,
        C, [lpView]);
      Server.Poll(True);
      Check(Server.State = ssClosed, 'bad Hello must be rejected');
      Check(Pos(string(Expected), Server.LastError) = 1,
        'server must retain rejection reason');
      Check(Client.Poll <> lsOk, 'viewer must observe rejection');
      Check(Client.LastError <> '', 'viewer must retain disconnect reason');
    finally
      Client.Free;
      Server.Free;
      A := nil;
      B := nil;
    end;
  end;
end;

procedure TestControlBackpressure;
var
  A, B, Wrapped: ILdTransport;
  Blocker: TBusyTransport;
  Server: TLdServerSession;
  Protocol: ILdProtocol;
  P: TLdPermissions;
  Raw: RawByteString;
  Message: TLdMessage;
  Clip: ILdClipboard;
  Mock: TMockInput;
  Input: ILdInputInjector;
  Capture: ILdCapture;
  Encoder: ILdEncoder;
  F: TLdFrame;
  Encoded: TLdEncoded;
  E: TLdInputEvent;
  Released: Integer;
  Receipt: TLdTextReceipt;
  Request: RawByteString;
begin
  CreateMemoryPair(A, B, 64);
  Blocker := TBusyTransport.Create(A);
  Wrapped := Blocker;
  Protocol := CreateProtocol;
  Clip := CreateMemoryClipboard;
  Mock := TMockInput.Create;
  Input := Mock;
  P := [lpView, lpKeyboard, lpClipboardRead];
  Require(Clip.WriteText('test'), 'mock clipboard');
  Server := TLdServerSession.Create(Wrapped, Protocol,
    CreateTokenAuthenticator(Token, P), CreateFixedAuthorization(P), lcRaw, Input, Clip);
  try
    Blocker.SendStatus := lsAgain;
    Require(B.Send(Protocol.Pack(mkHello, AnsiChar(Ord(lcRaw)) +
      AnsiChar(PermissionBits(P)) + Token)), 'Hello');
    Server.Poll(True);
    Check((Server.State = ssActive) and not Server.ReadyForFrame,
      'Do not close on busy Accepted or send video before Accepted');
    Check(B.Receive(Raw) = lsAgain, 'Accepted still pending');
    Blocker.SendStatus := lsOk;
    Server.Poll(True);
    Require(B.Receive(Raw), 'Accepted after busy');
    Check(Protocol.Unpack(Raw, Message) and (Message.Kind = mkAccepted), 'Accepted order');
    Check(Server.ReadyForFrame, 'Video allowed after Accepted');

    Blocker.SendStatus := lsFull;
    Require(B.Send(Protocol.Pack(mkHeartbeat, '')), 'Heartbeat');
    Require(B.Send(Protocol.Pack(mkClipboardRead, '')), 'Clipboard request');
    Server.Poll(True);
    Server.Poll(True);
    Check((Server.State = ssActive) and not Server.ReadyForFrame,
      'Control queue full is transient');
    Check(B.Receive(Raw) = lsAgain, 'Control replies still pending');
    Blocker.SendStatus := lsOk;
    Server.Poll(True);
    Require(B.Receive(Raw), 'Heartbeat reply');
    Check(Protocol.Unpack(Raw, Message) and (Message.Kind = mkHeartbeat), 'Heartbeat order');
    Require(B.Receive(Raw), 'Clipboard reply');
    Check(Protocol.Unpack(Raw, Message) and (Message.Kind = mkClipboardReply) and
      (Message.Data = #0'test'), 'Clipboard reply order and data');

    Capture := CreateSyntheticCapture(32, 24);
    Encoder := CreateEncoder(lcRaw);
    Require(Capture.Next(F), 'Capture');
    F.Info.Sequence := 1;
    Require(Encoder.Encode(F, Encoded), 'Encode');
    Require(Server.Publish(Encoded), 'Publish frame');
    Require(B.Receive(Raw), 'Frame received');
    Require(B.Send(Protocol.Pack(mkFrameAck, PackAck(1))), 'Frame ACK');
    E := Default(TLdInputEvent);
    E.Kind := ikKey;
    E.Code := Ord('A');
    E.Down := True;
    Require(B.Send(Protocol.Pack(mkInput, PackAck(1) + PackInput(E))), 'Key down');
    Server.Poll(True);
    Check(Mock.Count = 1, 'Key injected');
    Released := Mock.Released;
    Sleep(3100);
    Require(B.Send(Protocol.Pack(mkInput, PackAck(1) + PackInput(E))), 'Stale input');
    Server.Poll(True);
    Check((Server.State = ssActive) and (Mock.Count = 1) and
      (Mock.Released = Released + 1), 'Stale frame releases input without disconnect');
    Require(Capture.Next(F), 'Fresh capture');
    F.Info.Sequence := 2;
    Require(Encoder.Encode(F, Encoded), 'Fresh encode');
    Require(Server.Publish(Encoded), 'Fresh frame');
    Require(B.Receive(Raw), 'Fresh frame received');
    Require(B.Send(Protocol.Pack(mkFrameAck, PackAck(2))), 'Fresh ACK');
    E := Default(TLdInputEvent);
    E.Kind := ikText;
    E.Code := Ord('@');
    Require(B.Send(Protocol.Pack(mkInput, PackAck(2) + PackInput(E))), 'Fresh text');
    Server.Poll(True);
    Check((Server.State = ssActive) and (Mock.Count = 2) and
      (Mock.Last.Kind = ikText) and (Mock.Last.Code = Ord('@')), 'Fresh ACK resumes text');
    Request := PackAck(2) + PackAck(1) + '.,/@';
    Mock.FailAt := 4;
    Require(B.Send(Protocol.Pack(mkTextRequest, Request)), 'Text batch');
    Server.Poll(True);
    Require(B.Receive(Raw), 'Partial receipt');
    Check(Protocol.Unpack(Raw, Message) and (Message.Kind = mkTextReceipt) and
      UnpackTextReceipt(Message.Data, Receipt) and (Receipt.RequestId = 1) and
      (Receipt.Requested = 4) and (Receipt.Injected = 1) and
      (Receipt.Status = lsFailed), 'Partial injection reported');
    Check(Server.State = ssActive, 'Native failure is not fatal');
    Require(B.Send(Protocol.Pack(mkTextRequest, Request)), 'Duplicate request');
    Server.Poll(True);
    Require(B.Receive(Raw), 'Duplicate receipt');
    Check(Mock.Count = 4, 'Duplicate never re-injected');
    Require(Capture.Next(F), 'Capture rejected frame');
    F.Info.Sequence := 3;
    Require(Encoder.Encode(F, Encoded), 'Encode rejected frame');
    Require(Server.Publish(Encoded), 'Publish rejected frame');
    Require(B.Receive(Raw), 'Receive rejected frame');
    Require(B.Send(Protocol.Pack(mkFrameNack, PackAck(3))), 'Reject frame');
    Server.Poll(True);
    Check((Server.State = ssActive) and Server.ReadyForFrame and
      (Server.LastAckSequence = 0), 'NACK invalidates base without disconnect');

  finally
    Server.Free;
  end;
end;

type
  TKeyTrace = class
  public
    Log: string;
    procedure Event(Key: Word; Down: Boolean);
  end;

procedure TKeyTrace.Event(Key: Word; Down: Boolean);
begin
  Log := Log + IntToHex(Key, 2);
  if Down then
    Log := Log + '+;'
  else
    Log := Log + '-;';
end;

procedure TestAltGrState;
var
  State: TLdAltGrState;
  Trace: TKeyTrace;
begin
  State := TLdAltGrState.Create;
  Trace := TKeyTrace.Create;
  try
    State.Apply($11, True, @Trace.Event);
    State.Apply($a5, True, @Trace.Event);
    State.Apply($a5, True, @Trace.Event);  // no modifier autorepeat
    State.Apply($11, False, @Trace.Event);
    State.Apply($51, True, @Trace.Event);
    State.Apply($51, False, @Trace.Event);
    State.Apply($a5, False, @Trace.Event);
    Check(Trace.Log = '11+;11-;A5+;51+;51-;A5-;',
      'Synthetic Ctrl must not reach XKB while AltGr is held');
    Trace.Log := '';
    State.Reset;
    State.Apply($a2, True, @Trace.Event);
    State.Apply($a5, True, @Trace.Event);
    State.Apply($a5, False, @Trace.Event);
    State.Apply($a2, False, @Trace.Event);
    Check(Trace.Log = 'A2+;A2-;A5+;A5-;A2+;A2-;',
      'Restore only a still logically held Ctrl');
  finally
    Trace.Free;
    State.Free;
  end;
end;

type
  TDelayedClipboard = class(TInterfacedObject, ILdClipboard, ILdClipboardCancel)
  public
    Ready: Boolean;
    Reads, Canceled: Integer;
    procedure Pump;
    procedure CancelRead;
    function ReadText(out Value: RawByteString): TLdStatus;
    function WriteText(const Value: RawByteString): TLdStatus;
  end;

procedure TDelayedClipboard.Pump;
begin
end;

procedure TDelayedClipboard.CancelRead;
begin
  Inc(Canceled);
end;

function TDelayedClipboard.ReadText(out Value: RawByteString): TLdStatus;
begin
  Inc(Reads);
  Value := '';
  if not Ready then
    Exit(lsAgain);
  Value := 'asynchronous clipboard';
  Result := lsOk;
end;

function TDelayedClipboard.WriteText(const Value: RawByteString): TLdStatus;
begin
  Result := lsOk;
end;

procedure TestReliableClientAndText;
var
  A, B, Wrapped: ILdTransport;
  Blocker: TBusyTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Protocol: ILdProtocol;
  Permissions: TLdPermissions;
  Mock: TMockInput;
  Input: ILdInputInjector;
  ClipObj: TDelayedClipboard;
  Clip: ILdClipboard;
  Sink: ILdFrameSink;
  Encoder: ILdEncoder;
  Frame: TLdFrame;
  Encoded: TLdEncoded;
  Receipt: TLdTextReceipt;
  Status: TLdStatus;
  Value: RawByteString;
  Attempts: Integer;
begin
  CreateMemoryPair(A, B, 64);
  Blocker := TBusyTransport.Create(B);
  Wrapped := Blocker;
  Protocol := CreateProtocol;
  Mock := TMockInput.Create;
  Input := Mock;
  ClipObj := TDelayedClipboard.Create;
  Clip := ClipObj;
  Sink := TLdLatestFrame.Create;
  Encoder := CreateEncoder(lcRaw);
  Permissions := [lpView, lpKeyboard, lpClipboardRead];
  Server := TLdServerSession.Create(A, Protocol,
    CreateTokenAuthenticator(Token, Permissions), CreateFixedAuthorization(Permissions),
    lcRaw, Input, Clip);
  Client := nil;
  try
    Blocker.SendStatus := lsAgain;
    Client := TLdRemoteClient.Create(Wrapped, Protocol, Sink, Token, lcRaw, Permissions);
    Server.Poll(True);
    Check(Server.State = ssWaiting, 'Busy Hello stays queued');
    Blocker.SendStatus := lsOk;
    Require(Client.Poll, 'Flush Hello');
    Server.Poll(True);
    Require(Client.Poll, 'Accepted');
    Check(Client.State = ssActive, 'Client authenticates after transient congestion');

    Frame := NewFrame(16, 16, pfRGB24, 1, GetTickCount64);
    Require(Encoder.Encode(Frame, Encoded), 'Encode frame');
    Require(Server.Publish(Encoded), 'Publish');
    Blocker.SendStatus := lsFull;
    Require(Client.Poll, 'ACK queued while busy');
    Mock.FailCode := Ord('@');
    Require(Client.SendText('a@b'), 'Text queued behind ACK');
    Server.Poll(True);
    Check((Mock.Attempts = 0) and (Server.State = ssActive), 'No premature input');
    Blocker.SendStatus := lsOk;
    Require(Client.Poll, 'Flush ACK and text in order');
    Server.Poll(True);
    Require(Client.Poll, 'Receive partial receipt');
    Check(Client.TakeTextReceipt(Receipt) and (Receipt.RequestId = 1) and
      (Receipt.Requested = 3) and (Receipt.Injected = 1) and
      (Receipt.Status = lsUnsupported), 'Partial text receipt');
    Check((Mock.Count = 1) and (Mock.Attempts = 2) and
      (Server.State = ssActive), 'Native text error is not fatal');
    Attempts := Mock.Attempts;
    Require(B.Send(Protocol.Pack(mkTextRequest, PackAck(1) + PackAck(1) + 'a@b')),
      'Duplicate request');
    Server.Poll(True);
    Require(Client.Poll, 'Ignore duplicate receipt');
    Check((Mock.Attempts = Attempts) and not Client.TakeTextReceipt(Receipt),
      'Duplicate request never reinjects text');

    Frame.Info.Sequence := 2;
    Require(Encoder.Encode(Frame, Encoded), 'Fresh image');
    Require(Server.Publish(Encoded), 'Publish fresh image');
    Require(Client.Poll, 'Receive fresh image');
    Server.Poll(True);
    Mock.FailCode := 0;
    Require(Client.SendText('.,/@'), 'Punctuation');
    Server.Poll(True);
    Require(Client.Poll, 'Receive text receipt');
    Check(Client.TakeTextReceipt(Receipt) and (Receipt.RequestId = 2) and
      (Receipt.Requested = 4) and (Receipt.Injected = 4) and (Receipt.Status = lsOk),
      'All punctuation delivered after recovery');

    Require(Client.RequestClipboardRead, 'Start asynchronous clipboard');
    Server.Poll(True);
    Require(Client.Poll, 'Clipboard pending');
    Check(not Client.ClipboardReply(Status, Value), 'Busy clipboard must not reply early');
    ClipObj.Ready := True;
    Sleep(25);
    Server.Poll(True);
    Require(Client.Poll, 'Receive clipboard result');
    Check(Client.ClipboardReply(Status, Value) and (Status = lsOk) and
      (Value = 'asynchronous clipboard'), 'Read completed after native busy');
    ClipObj.Ready := False;
    Require(Client.RequestClipboardRead, 'Start second pending clipboard read');
    Server.Poll(True);
    Client.Close;
    Server.Poll(True);
    Check(ClipObj.Canceled = 1, 'Pending clipboard canceled when client leaves');
  finally
    Client.Free;
    Server.Free;
  end;
end;

type
  TRejectOnceSink = class(TInterfacedObject, ILdFrameSink)
  public
    Calls: Integer;
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

function TRejectOnceSink.Consume(const Frame: TLdFrame): TLdStatus;
begin
  Inc(Calls);
  if Calls = 1 then
    Result := lsFailed
  else
    Result := lsOk;
end;

procedure TestVideoRecovery;
var
  A, B: ILdTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Sink: ILdFrameSink;
  Target: TRejectOnceSink;
  Encoder: ILdEncoder;
  Frame: TLdFrame;
  Encoded: TLdEncoded;
  Event: TLdInputEvent;
begin
  CreateMemoryPair(A, B);
  Target := TRejectOnceSink.Create;
  Sink := Target;
  Encoder := CreateEncoder(lcRaw);
  Server := TLdServerSession.Create(A, CreateProtocol,
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), lcRaw);
  Client := nil;
  try
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    Server.Poll(True);
    Require(Client.Poll, 'Accepted');
    Frame := NewFrame(8, 8, pfRGB24, 1, GetTickCount64);
    Require(Encoder.Encode(Frame, Encoded), 'Encode 1');
    Require(Server.Publish(Encoded), 'Publish 1');
    Require(Client.Poll, 'Renderer failure requests full resync');
    Server.Poll(True);
    Check((Server.State = ssActive) and Server.ReadyForFrame and
      (Server.LastAckSequence = 0), 'NACK invalidates reference, not session');
    Event := Default(TLdInputEvent);
    Event.Kind := ikMove;
    Check(Client.SendInput(Event) = lsDenied, 'No input without displayed base');
    Frame.Info.Sequence := 2;
    Require(Encoder.Encode(Frame, Encoded), 'Encode 2');
    Require(Server.Publish(Encoded), 'Publish 2');
    Require(Client.Poll, 'Second frame');
    Server.Poll(True);
    Check((Target.Calls = 2) and (Server.LastAckSequence = 2), 'Full recovery acknowledged');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestVideoWorkers;
var
  Job: TLdEncodeJob;
  DecodeJob: TLdDecodeJob;
  Enc: TLdEncodeWorker;
  Dec: TLdDecodeWorker;
  Video: TLdPreparedVideo;
  Frame: TLdFrame;
  Status: TLdStatus;
  Deadline: QWord;
  Done: Boolean;
begin
  Enc := TLdEncodeWorker.Create(CreateEncoder(lcRaw), CreateDamageDetector(64));
  Dec := nil;
  try
    Dec := TLdDecodeWorker.Create(CreateDecoder(lcRaw));
    Job := Default(TLdEncodeJob);
    Job.Current := NewFrame(32, 24, pfRGB24, 1, GetTickCount64);
    Job.ForceFull := True;
    Job.MaxDeltaBytes := LDMaxPayload - 8;
    Check(Enc.Submit(Job), 'Submit encode');
    Check(not Enc.Submit(Job), 'At most one encode job');
    Deadline := GetTickCount64 + 3000;
    repeat
      Done := Enc.Take(Status, Video);
      if not Done then
        Sleep(1);
    until Done or (GetTickCount64 >= Deadline);
    Check(Done and (Status = lsOk), 'Worker encoded');
    DecodeJob := Default(TLdDecodeJob);
    Check(UnpackEncoded(Video.FullData, DecodeJob.Full), 'Worker output format');
    Check(Dec.Submit(DecodeJob), 'Submit decode');
    Check(not Dec.Submit(DecodeJob), 'At most one decode job');
    Deadline := GetTickCount64 + 3000;
    repeat
      Done := Dec.Take(Status, Frame);
      if not Done then
        Sleep(1);
    until Done or (GetTickCount64 >= Deadline);
    Check(Done and (Status = lsOk) and (Frame.Pixels = Job.Current.Pixels),
      'Worker decoded identical immutable frame');
  finally
    Dec.Free;
    Enc.Free;
  end;
end;

procedure TestAsyncSession;
var
  A, B: ILdTransport;
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  GuardObj: TTestGuard;
  Guard: ILdDesktopGuard;
  Frame: TLdFrame;
  Deadline: QWord;
begin
  CreateMemoryPair(A, B);
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  GuardObj := TTestGuard.Create;
  Guard := GuardObj;
  GuardObj.Access := lsOk;
  Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  Client := nil;
  try
    Server.SetDesktopGuard(Guard);
    Server.EnableAsyncEncoding(64);
    Server.EnableTileCache;
    Server.AddPeer(A);
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    Client.EnableAsyncDecoding;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Poll asynchronous session');
      Sleep(1);
    until Latest.Snapshot(Frame) or (GetTickCount64 >= Deadline);
    Check((Client.State = ssActive) and ValidFrame(Frame), 'Async round trip');
    GuardObj.Access := lsDenied;
    Check(Server.Step = lsDenied, 'Guard still revokes during async mode');
    Check(Client.Poll <> lsOk, 'Revoked async session closes');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestVersionedTiles;
var
  Cache: TLdTileCache;
  Enc: ILdEncoder;
  Dec: ILdDecoder;
  A, B, C, OutFrame: TLdFrame;
  S1, S2, S3: TLdTileSnapshot;
  U: TLdEncodedUpdate;
  Job: TLdDecodeJob;
  EncodeJob: TLdEncodeJob;
  Video: TLdPreparedVideo;
  I: Integer;
begin
  Cache := TLdTileCache.Create(64);
  try
    Enc := CreateEncoder(lcRaw);
    Dec := CreateDecoder(lcRaw);
    A := NewFrame(192, 128, pfRGB24, 1, 1);
    B := A;
    B.Info.Sequence := 2;
    B.Info.TimeMs := 2;
    UniqueString(B.Pixels);
    B.Pixels[1] := #42;
    C := B;
    C.Info.Sequence := 3;
    C.Info.TimeMs := 3;
    UniqueString(C.Pixels);
    C.Pixels[1 + 3 * 128] := #99;

    Require(Cache.Update(A, Enc, S1), 'cache baseline');
    Check(TileDelta(S1, 0, LDMaxPayload - 8, U) = lsFull, 'new peer needs full');
    Require(Cache.Update(B, Enc, S2), 'cache first change');
    Require(Cache.Update(C, Enc, S3), 'cache second change');
    Require(TileDelta(S3, 1, LDMaxPayload - 8, U), 'slow client delta');
    Check(Length(U.Patches) = 2, 'slow peer gets both changed tiles');
    Job := Default(TLdDecodeJob);
    Job.IsDelta := True;
    Job.Base := A;
    Job.Delta := U;
    Require(DecodeVideo(Job, Dec, OutFrame), 'slow client reconstruct');
    Check(OutFrame.Pixels = C.Pixels, 'slow peer recovers exact pixels');
    Require(TileDelta(S3, 2, LDMaxPayload - 8, U), 'fast client delta');
    Check(Length(U.Patches) = 1, 'fast peer gets one tile');
    Job.Base := B;
    Job.Delta := U;
    Require(DecodeVideo(Job, Dec, OutFrame), 'fast client reconstruct');
    Check(OutFrame.Pixels = C.Pixels, 'fast peer exact pixels');
    Require(TileDelta(S2, 1, LDMaxPayload - 8, U), 'older immutable snapshot');
    Check((U.Sequence = 2) and (Length(U.Patches) = 1), 'snapshot did not mutate');
    Check(TileDelta(S3, 3, LDMaxPayload - 8, U) = lsAgain, 'no redundant update');
    Check(TileDelta(S3, 1, 64, U) = lsFull, 'oversized delta fallback');

    // Exercise the same media preparation function the remote worker uses.
    Cache.Reset;
    EncodeJob := Default(TLdEncodeJob);
    EncodeJob.Current := A;
    EncodeJob.ForceFull := True;
    EncodeJob.MaxDeltaBytes := LDMaxPayload - 8;
    SetLength(EncodeJob.Bases, 1);
    EncodeJob.Bases[0] := 0;
    Require(PrepareCachedVideo(EncodeJob, Enc, Cache, Video), 'prepare baseline');
    Check(Video.TileMode and (Video.FullData <> ''), 'baseline full data');
    EncodeJob.ForceFull := False;
    EncodeJob.Current := B;
    EncodeJob.Bases[0] := 1;
    Require(PrepareCachedVideo(EncodeJob, Enc, Cache, Video), 'prepare changed tile');
    Check((Video.FullData = '') and (Video.Variants[0].Status = lsOk), 'delta only');
    EncodeJob.Current := C;
    SetLength(EncodeJob.Bases, 3);
    EncodeJob.Bases[0] := 1;
    EncodeJob.Bases[1] := 2;
    EncodeJob.Bases[2] := 1;
    Require(PrepareCachedVideo(EncodeJob, Enc, Cache, Video), 'prepare multiple bases');
    Check((Video.FullData = '') and (Length(Video.Variants) = 2), 'deduplicate same base');
    for I := 0 to High(Video.Variants) do
    begin
      Check(UnpackDelta(Video.Variants[I].Data, U), 'packed cache variant');
      Check(Length(U.Patches) = 3 - Video.Variants[I].BaseSequence, 'correct patch count');
    end;
    Inc(C.Info.Sequence);
    EncodeJob.Current := C;
    SetLength(EncodeJob.Bases, 1);
    EncodeJob.Bases[0] := 3;
    Check(PrepareCachedVideo(EncodeJob, Enc, Cache, Video) = lsAgain, 'unchanged desktop');
    Inc(C.Info.Sequence);
    EncodeJob.Current := C;
    SetLength(EncodeJob.RefreshBases, 1);
    EncodeJob.RefreshBases[0] := 3;
    Require(PrepareCachedVideo(EncodeJob, Enc, Cache, Video), 'static refresh for input');
    Check((Video.FullData <> '') and (Video.Variants[0].Status = lsFull), 'static refresh full');
    EncodeJob.ForceFull := True;
    Inc(C.Info.Sequence);
    EncodeJob.Current := C;
    Require(PrepareCachedVideo(EncodeJob, Enc, Cache, Video), 'quality generation reset');
    Check(Video.Variants[0].Status = lsFull, 'old generation must refresh');
  finally
    Cache.Free;
  end;
end;

procedure TestVideoFragments;
var
  T: TLdVideoTransfer;
  Assembly: TLdVideoAssembly;
  F: TLdFrame;
  Enc: ILdEncoder;
  E: TLdEncoded;
  Body, Bad, Progress, Data: RawByteString;
  Complete: TLdMessage;
  Pending: array[0..LDVideoWindow - 1] of RawByteString;
  I, NextOffset: Integer;
  S: TLdStatus;
begin
  // Force many fragments with a small negotiated transport limit.
  F := NewFrame(256, 128, pfRGB24, 7, 7);
  F.Pixels[Length(F.Pixels)] := #99;
  Enc := CreateEncoder(lcRaw);
  Require(Enc.Encode(F, E), 'encode fragment fixture');
  Data := PackEncoded(E);
  Require(BeginVideoTransfer(mkFrame, 7, Data, 4096, T), 'begin transfer');
  Assembly := Default(TLdVideoAssembly);
  for I := 0 to LDVideoWindow - 1 do
  begin
    Require(NextVideoFragment(T, Pending[I], NextOffset), 'window send');
    Check(Length(Pending[I]) + 8 <= 4096, 'transport bound');
    T.Sent := NextOffset;
  end;
  Check(NextVideoFragment(T, Body, NextOffset) = lsAgain, 'credit window bounded');
  Bad := Pending[0];
  Put32(Bad, 14, 1);
  Check(ReceiveVideoFragment(Assembly, Bad, Complete, Progress) = lsInvalid,
    'nonzero initial offset refused');
  Bad := Pending[0];
  Put32(Bad, 10, LDMaxVideoBody + 1);
  Check(ReceiveVideoFragment(Assembly, Bad, Complete, Progress) = lsInvalid,
    'oversized allocation refused');
  for I := 0 to LDVideoWindow - 1 do
  begin
    Check(ReceiveVideoFragment(Assembly, Pending[I], Complete, Progress) = lsAgain,
      'partial assembly');
    Check(Complete.Data = '', 'partial not published');
    Bad := Progress;
    Put32(Bad, 9, T.Sent + 1);
    Check(not AcceptVideoProgress(T, Bad), 'future credit rejected');
    Check(AcceptVideoProgress(T, Progress), 'credit accepted');
    Check(not AcceptVideoProgress(T, Progress), 'duplicate credit rejected');
    Check(ReceiveVideoFragment(Assembly, Pending[I], Complete, Bad) = lsInvalid,
      'duplicate fragment refused');
  end;
  repeat
    Require(NextVideoFragment(T, Body, NextOffset), 'remaining fragment');
    T.Sent := NextOffset;
    S := ReceiveVideoFragment(Assembly, Body, Complete, Progress);
    Check(S in [lsOk, lsAgain], 'valid remaining fragment');
    Check(AcceptVideoProgress(T, Progress), 'remaining credit');
  until S = lsOk;
  Check(VideoTransferComplete(T), 'all fragment credits received');
  Check((Complete.Kind = mkFrame) and (Complete.Data = Data), 'exact reassembly');
  Check(Assembly.Data = '', 'assembly released');
end;

procedure TestLargeVideoSession;
var
  A, B: ILdTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  F, G: TLdFrame;
  E: TLdEncoded;
  Encoder: ILdEncoder;
  Deadline: QWord;
begin
  CreateMemoryPair(A, B, 2);  // backpressure before the three-fragment window is full
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Server := TLdServerSession.Create(A, CreateProtocol, CreateTokenAuthenticator(Token, [lpView]),
    CreateFixedAuthorization([lpView]), lcRaw);
  Client := nil;
  try
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    Client.EnableAsyncDecoding;
    Server.Poll(False);
    Require(Client.Poll, 'authenticate large frame');
    F := NewFrame(2048, 1536, pfRGB24, 1, 1);
    F.Pixels[Length(F.Pixels)] := #98;
    Encoder := CreateEncoder(lcRaw);
    Require(Encoder.Encode(F, E), 'encode large RAW');
    Check(Length(PackEncoded(E)) > LDMaxPayload, 'fixture larger than one message');
    Require(Server.Publish(E), 'schedule large RAW');
    Server.Poll(False);
    Check(not Server.ReadyForFrame, 'cannot queue another logical frame');
    Deadline := GetTickCount64 + 5000;
    repeat
      Require(Client.Poll, 'fragment client poll');
      Server.Poll(False);
      Sleep(1);
    until (Server.LastAckSequence = 1) or (GetTickCount64 >= Deadline);
    Check((Server.State = ssActive) and (Server.LastAckSequence = 1), 'logical frame ACK');
    Check(Latest.Snapshot(G) and (G.Pixels = F.Pixels), 'large RAW exact pixels');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestFlow;
var
  Rate: TLdAdaptiveRate;
  I: Integer;
begin
  Rate := TLdAdaptiveRate.Create(3, 20, 40, 80);
  try
    for I := 0 to 20 do
      Rate.Observe(QWord(I) * 100, True);
    Check((Rate.FPS < 20) and (Rate.FPS >= 3) and (Rate.Quality < 80),
      'reduce on sustained congestion');
    for I := 21 to 500 do
      Rate.Observe(QWord(I) * 100, False);
    Check((Rate.FPS = 20) and (Rate.Quality = 80), 'recover within limits');
  finally
    Rate.Free;
  end;
end;

procedure TestSurfacePool;
var
  Pool: TLdSurfacePool;
  Source, A, B, C, D: TLdFrame;
  Area: TLdRect;
  Stats: TLdSurfacePoolStats;
begin
  Pool := TLdSurfacePool.Create;
  try
    Source := NewFrame(32, 32, pfRGB24, 1, 1);
    Check(Pool.Snapshot(Source, A), 'Initial pooled snapshot');
    Area := Default(TLdRect);
    Area.W := 1;
    Area.H := 1;
    Source.Pixels[1] := #11;
    Source.Info.Sequence := 2;
    Pool.MarkDirty(Area);
    Check(Pool.Snapshot(Source, B), 'Second pooled snapshot');
    Check((A.Pixels[1] = #0) and (B.Pixels[1] = #11), 'Retained A is immutable');
    Source.Pixels[1] := #22;
    Source.Info.Sequence := 3;
    Pool.MarkDirty(Area);
    Check(Pool.Snapshot(Source, C), 'Pool saturation snapshot');
    Check((Pool.Stats.PrivateCopies = 1) and (A.Pixels[1] = #0) and
      (B.Pixels[1] = #11) and (C.Pixels[1] = #22), 'Fallback does not mutate readers');
    A := Default(TLdFrame);
    Source.Pixels[1] := #33;
    Source.Info.Sequence := 4;
    Pool.MarkDirty(Area);
    Stats := Pool.Stats;
    Check(Pool.Snapshot(Source, D), 'Reuse free slot');
    Check((Pool.Stats.Reuses = Stats.Reuses + 1) and
      (Pool.Stats.CopiedBytes - Stats.CopiedBytes = 3) and
      (D.Pixels = Source.Pixels) and (C.Pixels[1] = #22), 'Only dirty span copied');
    Pool.Reset;
    Source := NewFrame(12, 16, pfBGRX32, 5, 5);
    Check(Pool.Snapshot(Source, A) and (A.Pixels = Source.Pixels), 'Geometry reset');
    Check(B.Pixels[1] = #11, 'Reset leaves retained snapshots intact');
  finally
    Pool.Free;
  end;
end;

procedure TestPooledCompositor;
var
  Comp: ILdCompositor;
  Base, Snapshot, Current: TLdFrame;
  Patches: TLdPatches;
begin
  Comp := CreatePooledCompositor;
  Base := NewFrame(8, 8, pfRGB24, 1, 1);
  Require(Comp.Reset(Base), 'Pool base');
  Check(Comp.Snapshot(Snapshot), 'Initial canonical snapshot');
  SetLength(Patches, 2);
  Patches[0].Area.W := 1;
  Patches[0].Area.H := 1;
  Patches[0].Frame := NewFrame(1, 1, pfRGB24, 2, 2);
  Patches[0].Frame.Pixels[1] := #123;
  Patches[1] := Patches[0];
  Patches[1].Area.X := 8;
  Check(Comp.Apply(1, 2, Patches) = lsInvalid, 'Reject whole invalid batch');
  Check(Comp.Snapshot(Current) and (Current.Info.Sequence = 1) and
    (Current.Pixels = Base.Pixels), 'Failed batch did not change canonical surface');
  SetLength(Patches, 1);
  Require(Comp.Apply(1, 2, Patches), 'Apply validated patch');
  Check(Comp.Snapshot(Current) and (Current.Info.Sequence = 2) and
    (Current.Pixels[1] = #123) and (Snapshot.Pixels[1] = #0) and
    (Base.Pixels[1] = #0), 'Canonical update preserves snapshots and caller base');
end;

type
  TPresentationSink = class(TInterfacedObject, ILdFrameSink, ILdFrameUpdateSink,
    ILdCursorSink)
  public
    Calls, CursorCalls: Integer;
    LastBase: QWord;
    LastAreas: TLdRects;
    LastFrame: TLdFrame;
    LastCursor: TLdCursor;
    BusyOnce: Boolean;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    function ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
  end;

function TPresentationSink.Consume(const Frame: TLdFrame): TLdStatus;
begin
  Result := ConsumeUpdate(Frame, 0, nil);
end;

function TPresentationSink.ConsumeUpdate(const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;
begin
  if BusyOnce then
  begin
    BusyOnce := False;
    Exit(lsAgain);
  end;
  Inc(Calls);
  LastFrame := Frame;
  LastBase := BaseSequence;
  LastAreas := Areas;
  Result := lsOk;
end;

function TPresentationSink.ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
begin
  Inc(CursorCalls);
  LastCursor := Cursor;
  Result := lsOk;
end;

procedure TestPresentationQueue;
var
  Queue: TLdPresentationQueue;
  Target: TPresentationSink;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
  Areas: TLdRects;
  Cursor: TLdCursor;
begin
  Target := TPresentationSink.Create;
  Sink := Target;
  Queue := TLdPresentationQueue.Create(Sink);
  try
    Frame := NewFrame(16, 16, pfRGB24, 1, 1);
    Require(Queue.Submit(Frame, 0, nil), 'Queue initial frame');
    Check(Target.Calls = 0, 'Submit is not paint');
    Require(Queue.Drain, 'Initial presentation');
    SetLength(Areas, 1);
    Areas[0].W := 2;
    Areas[0].H := 2;
    Frame.Info.Sequence := 2;
    Require(Queue.Submit(Frame, 1, Areas), 'First delta');
    Areas[0].X := 4;
    Frame.Info.Sequence := 3;
    Require(Queue.Submit(Frame, 2, Areas), 'Second delta');
    Check(Target.Calls = 1, 'No eager presentation');
    Require(Queue.Drain, 'Coalesced presentation');
    Check((Target.Calls = 2) and (Target.LastBase = 1) and
      (Length(Target.LastAreas) = 2) and (Target.LastAreas[0].X = 0) and
      (Target.LastAreas[1].X = 4) and (Target.LastFrame.Info.Sequence = 3),
      'Merged damage from exact displayed base');
    Check(Queue.Stats.Coalesced = 1, 'Coalesced count');
    Frame.Info.Sequence := 5;
    Require(Queue.Submit(Frame, 4, Areas), 'Missing displayed base');
    Require(Queue.Drain, 'Gap full refresh');
    Check(Target.LastBase = 0, 'Gap forces full');
    Frame.Info.Sequence := 6;
    Require(Queue.Submit(Frame, 5, Areas), 'Submit before busy renderer');
    Target.BusyOnce := True;
    Check(Queue.Drain = lsAgain, 'Transient presentation backpressure');
    Require(Queue.Drain, 'Retry full snapshot');
    Check(Target.LastBase = 0, 'Retry forces full');
    Cursor := Default(TLdCursor);
    Require(Queue.SubmitCursor(Cursor), 'Queue hidden cursor');
    Cursor.PositionKnown := True;
    Require(Queue.SubmitCursor(Cursor), 'Replace cursor');
    Require(Queue.Drain, 'Cursor only presentation');
    Check((Target.CursorCalls = 1) and Target.LastCursor.PositionKnown,
      'Latest cursor coalesced independently');
    Queue.Reset;
    Check((Queue.PresentedSequence = 0) and (Queue.Drain = lsAgain), 'Clear pending on close');
  finally
    Queue.Free;
  end;
end;

procedure TestDeferredSession;
var
  A, B: ILdTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Target: TPresentationSink;
  Sink: ILdFrameSink;
  Encoder: ILdEncoder;
  Frame: TLdFrame;
  Encoded: TLdEncoded;
  I: Integer;
begin
  CreateMemoryPair(A, B);
  Target := TPresentationSink.Create;
  Sink := Target;
  Encoder := CreateEncoder(lcRaw);
  Server := TLdServerSession.Create(A, CreateProtocol,
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), lcRaw);
  Client := nil;
  try
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    Client.EnableDeferredPresentation;
    Server.Poll(True);
    Require(Client.Poll, 'Accepted');
    for I := 1 to 2 do
    begin
      Frame := NewFrame(8, 8, pfRGB24, I, I);
      Require(Encoder.Encode(Frame, Encoded), 'Encode');
      Require(Server.Publish(Encoded), 'Publish');
      Require(Client.Poll, 'Decode and submit');
      Server.Poll(True);
      Check(Server.LastAckSequence = QWord(I), 'ACK before actual presentation');
    end;
    Check(Target.Calls = 0, 'Renderer has not been called');
    Require(Client.PresentPending, 'Present latest decoded snapshot');
    Check((Target.Calls = 1) and (Target.LastFrame.Info.Sequence = 2),
      'Only newest snapshot displayed');
    Check(Client.PresentationStats.Coalesced = 1, 'Presentation metrics');
  finally
    Client.Free;
    Server.Free;
  end;
end;

var
  CaptureCreatedOn, CaptureReadOn, CaptureClosedOn: TThreadID;

type
  TThreadProbeCapture = class(TInterfacedObject, ILdCapture)
  public
    constructor Create;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

constructor TThreadProbeCapture.Create;
begin
  inherited Create;
  CaptureCreatedOn := GetCurrentThreadID;
end;

function TThreadProbeCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  CaptureReadOn := GetCurrentThreadID;
  Frame := NewFrame(8, 8, pfRGB24, 1, 1);
  Result := lsOk;
end;

function TThreadProbeCapture.Backend: string;
begin
  Result := 'threadprobe';
end;

function TThreadProbeCapture.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capKeyboard];
end;

procedure TThreadProbeCapture.Close;
begin
  CaptureClosedOn := GetCurrentThreadID;
end;

function ThreadProbeFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  Result := TThreadProbeCapture.Create;
end;

procedure TestCaptureWorker;
var
  Options: TLdCaptureOptions;
  Source: ILdCapture;
  Frame: TLdFrame;
  Deadline: QWord;
  S: TLdStatus;
begin
  RegisterCapture('threadprobe', @ThreadProbeFactory);
  Options := DefaultCaptureOptions;
  Options.Backend := 'threadprobe';
  Source := CreateThreadedCapture(Options);
  try
    Check((Source.Backend = 'threadprobe') and
      not (capKeyboard in Source.Capabilities), 'Worker exposes capture only');
    Check(Source.Next(Frame) = lsAgain, 'Request is nonblocking');
    Deadline := GetTickCount64 + 3000;
    repeat
      S := Source.Next(Frame);
      if S = lsAgain then
        Sleep(1);
    until (S <> lsAgain) or (GetTickCount64 >= Deadline);
    Check((S = lsOk) and ValidFrame(Frame), 'Capture completed on worker');
    Source.Close;
    Check(Source.Next(Frame) = lsClosed, 'Closed worker');
    Check((CaptureCreatedOn <> GetCurrentThreadID) and
      (CaptureReadOn = CaptureCreatedOn) and (CaptureClosedOn = CaptureCreatedOn),
      'Factory, capture and cleanup same worker thread');
  finally
    Source.Close;
  end;
end;


type
  TDesktopProbe = class(TInterfacedObject, ILdCapture, ILdDesktopGuard,
    ILdDesktopRevision, ILdInputInjector)
  private
    fOwner: TThreadID;
    fRevision, fSequence: QWord;
    procedure CheckOwner;
  public
    constructor Create;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

constructor TDesktopProbe.Create;
begin
  inherited Create;
  fOwner := GetCurrentThreadID;
  CaptureCreatedOn := fOwner;
  fRevision := 1;
end;

procedure TDesktopProbe.CheckOwner;
begin
  Check(GetCurrentThreadID = fOwner, 'desktop services must stay on owner thread');
end;

function TDesktopProbe.Next(out Frame: TLdFrame): TLdStatus;
begin
  CheckOwner;
  CaptureReadOn := GetCurrentThreadID;
  Inc(fSequence);
  if fSequence = 2 then
    Inc(fRevision);  // revision crossing during acquisition
  Frame := NewFrame(8, 8, pfRGB24, fSequence, fSequence);
  Result := lsOk;
end;

function TDesktopProbe.Backend: string;
begin
  CheckOwner;
  Result := 'desktop-probe';
end;

function TDesktopProbe.Capabilities: TLdCapabilities;
begin
  CheckOwner;
  Result := [capCapture, capKeyboard];
end;

procedure TDesktopProbe.Close;
begin
  CheckOwner;
  CaptureClosedOn := GetCurrentThreadID;
end;

function TDesktopProbe.CheckAccess: TLdStatus;
begin
  CheckOwner;
  Result := lsOk;
end;

function TDesktopProbe.Revision: QWord;
begin
  CheckOwner;
  Result := fRevision;
end;

function TDesktopProbe.Inject(const E: TLdInputEvent): TLdStatus;
begin
  CheckOwner;
  Result := lsOk;
end;

procedure TDesktopProbe.ReleaseAll;
begin
  CheckOwner;
end;

procedure DesktopProbeFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
var
  Probe: TDesktopProbe;
begin
  Services := Default(TLdDesktopServices);
  Probe := TDesktopProbe.Create;
  Services.Capture := Probe;
  Services.Input := Probe;
end;

procedure TestDesktopWorker;
var
  Options: TLdCaptureOptions;
  Source: ILdCapture;
  Pending: ILdCapturePending;
  Guard: ILdDesktopGuard;
  RevisionProvider: ILdDesktopRevision;
  Input: ILdInputInjector;
  LayoutProvider: ILdCaptureLayout;
  Layout: TLdDisplayLayout;
  Metrics: ILdDesktopWorkerMetrics;
  WorkerStats: TLdDesktopWorkerStats;
  Frame: TLdFrame;
  E: TLdInputEvent;
  S: TLdStatus;
  Deadline: QWord;

  function TakeFrame: TLdStatus;
  begin
    Check(Source.Next(Frame) = lsAgain, 'desktop request starts nonblocking');
    Deadline := GetTickCount64 + 3000;
    repeat
      Result := Source.Next(Frame);
      if Pending.Pending then
        Sleep(1);
    until not Pending.Pending or (GetTickCount64 >= Deadline);
    Check(not Pending.Pending, 'desktop acquisition completed');
  end;

begin
  Options := DefaultCaptureOptions;
  Options.AllowInput := True;
  Source := CreateDesktopWorker(Options, @DesktopProbeFactory, False, False);
  try
    Check(Supports(Source, ILdCapturePending, Pending) and
      Supports(Source, ILdDesktopGuard, Guard) and
      Supports(Source, ILdDesktopRevision, RevisionProvider) and
      Supports(Source, ILdInputInjector, Input) and
      Supports(Source, ILdCaptureLayout, LayoutProvider), 'desktop worker contracts');
    Require(Guard.CheckAccess, 'worker guard');
    Check(RevisionProvider.Revision = 1, 'initial revision');
    Require(TakeFrame, 'first native snapshot');
    Require(LayoutProvider.DescribeLayout(Frame.Info, Layout), 'snapshot layout');
    Check((Layout.Width = 8) and (Layout.Height = 8), 'surface fallback');
    E := Default(TLdInputEvent);
    E.Kind := ikKey;
    E.Code := 65;
    E.Down := True;
    Require(Input.Inject(E), 'worker input');
    Input.ReleaseAll;
    S := TakeFrame;
    Check((S = lsAgain) and not ValidFrame(Frame), 'discard revision-crossing capture');
    Check(Input.Inject(E) = lsAgain, 'stale revision refuses input');
    Require(Guard.CheckAccess, 'refresh revision');
    Check(RevisionProvider.Revision = 2, 'new revision observed');
    Require(TakeFrame, 'new revision snapshot');
    Require(Input.Inject(E), 'new revision input');
    Input.ReleaseAll;
    Check(Supports(Source, ILdDesktopWorkerMetrics, Metrics), 'worker metrics available');
    WorkerStats := Metrics.WorkerStats;
    Check((WorkerStats.CaptureTime.Count = 3) and
      (WorkerStats.CommandTime.Count > 0) and not WorkerStats.CapturePending,
      'worker execution timings, not Next poll timings');
    Source.Close;
    Check(Source.Next(Frame) = lsClosed, 'worker closed');
    Check((CaptureCreatedOn <> GetCurrentThreadID) and
      (CaptureReadOn = CaptureCreatedOn) and (CaptureClosedOn = CaptureCreatedOn),
      'desktop factory, acquisition, injection and cleanup thread affinity');
  finally
    Source.Close;
  end;
end;

procedure TestAsyncRecorderOverflow;
var
  Recorder: ILdSessionRecorder;
  Queue: ILdRecorderQueue;
  Reader: ILdSessionRecordingReader;
  Name: string;
  Stats: TLdRecorderQueueStats;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldo');
  try
    Recorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(Name),
      CreateEncoder(lcRaw), [], True, 1, 1);
    Check(Supports(Recorder, ILdRecorderQueue, Queue), 'queue diagnostics');
    Recorder.Notice(0, 'too large');  // even a single job exceeds 1 byte
    Check(Recorder.LastStatus = lsFull, 'overflow latches');
    Check(Recorder.Finish = lsFull, 'overflow cannot publish');
    Stats := Queue.QueueStats;
    Check((Stats.PendingJobs = 0) and (Stats.ProcessedJobs = 0), 'overflow queue drained');
    Queue := nil;
    Recorder := nil;
    Reader := OpenSessionRecording(Name);
    Check(Reader.BuildIndex <> lsOk, 'overflow leaves unfinalized LDREC');
    Reader := nil;
  finally
    Queue := nil;
    Recorder := nil;
    Reader := nil;
    DeleteFile(Name);
  end;
end;

procedure TestDesktopEpochTransfer;
var
  A, B: ILdTransport;
  Server: TLdServerSession;
  Client: TLdRemoteClient;
  Target: TPresentationSink;
  Sink: ILdFrameSink;
  Mock: TMockInput;
  Input: ILdInputInjector;
  Protocol: ILdProtocol;
  Encoder: ILdEncoder;
  Frame: TLdFrame;
  Encoded: TLdEncoded;
  E: TLdInputEvent;
  P: TLdPermissions;
  I: Integer;
begin
  CreateMemoryPair(A, B, 16);
  Target := TPresentationSink.Create;
  Sink := Target;
  Mock := TMockInput.Create;
  Input := Mock;
  Encoder := CreateEncoder(lcRaw);
  Protocol := CreateProtocol;
  P := [lpView, lpKeyboard];
  Server := TLdServerSession.Create(A, Protocol, CreateTokenAuthenticator(Token, P),
    CreateFixedAuthorization(P), lcRaw, Input);
  Client := nil;
  try
    Client := TLdRemoteClient.Create(B, Protocol, Sink, Token, lcRaw, P);
    Client.EnableDeferredPresentation;
    Server.Poll(True);
    Require(Client.Poll, 'Epoch accepted');
    Frame := NewFrame(8, 8, pfRGB24, 1, 1);
    Require(Encoder.Encode(Frame, Encoded), 'Epoch first encode');
    Require(Server.Publish(Encoded), 'Epoch first publish');
    Require(Client.Poll, 'Epoch first decode');
    Server.Poll(True);
    Require(Client.PresentPending, 'Epoch first presentation');
    E := Default(TLdInputEvent);
    E.Kind := ikKey;
    E.Code := 65;
    E.Down := True;
    Require(Client.SendInput(E), 'Epoch initial input');
    Server.Poll(True);
    Check(Mock.Count = 1, 'Initial input delivered');

    // Start a fragmented image, then change epoch while its data is in flight.
    Frame := NewFrame(2048, 1024, pfRGB24, 2, 2);
    Require(Encoder.Encode(Frame, Encoded), 'Old large encode');
    Require(Server.Publish(Encoded), 'Old large publication');
    Server.Poll(True);
    Server.BeginDesktopEpoch(3);
    // The old frame is over three fragment windows; no client credits yet.
    // Once the epoch control is flushed, the server must be ready even
    // though the old image cannot have been fully assembled.
    Server.Poll(True);
    Check(Server.ReadyForFrame, 'Epoch cancels unsent fragments without ACK');
    Check(Mock.Released > 0, 'Epoch releases held input');
    // A keyboard message queued before the marker arrives is not injected.
    Require(B.Send(Protocol.Pack(mkInput, PackAck(1) + PackInput(E))), 'Stale input');
    for I := 1 to 30 do
    begin
      Server.Poll(True);
      Require(Client.Poll, 'Drain old epoch');
      if Server.ReadyForFrame then
        Break;
    end;
    Check(Server.ReadyForFrame and (Server.LastAckSequence = 0),
      'Canceled frame never restores base');
    Check(Client.DesktopPaused and (Target.Calls = 1), 'Obsolete frame not presented');
    Check(Client.ControlEnabled, 'control intent retained during same-desktop epoch');
    Check(Client.SendInput(E) = lsDenied, 'Input denied during pause');
    Check(Mock.Count = 1, 'No stale input injection');

    Frame := NewFrame(13, 9, pfRGB24, 3, 3);
    Require(Encoder.Encode(Frame, Encoded), 'New full encode');
    Require(Server.Publish(Encoded), 'New full publication');
    Require(Client.Poll, 'New full decode');
    Server.Poll(True);
    Check((Server.LastAckSequence = 3) and Client.DesktopPaused,
      'Server ACK fresh but client still awaits presentation');
    Check(Client.SendInput(E) = lsDenied, 'Old displayed geometry cannot send input');
    Require(Client.PresentPending, 'New full presentation');
    Check(not Client.DesktopPaused and (Target.LastFrame.Info.Width = 13),
      'Resume with new geometry');
    Require(Client.SendInput(E), 'Fresh input');
    Server.Poll(True);
    Check(Mock.Count = 2, 'Input restored after full frame');
  finally
    Client.Free;
    Server.Free;
  end;
end;

type
  TChangingCapture = class(TInterfacedObject, ILdCapture, ILdCaptureLayout)
  private
    fSequence: QWord;
  public
    Width, Height: Integer;
    Status: TLdStatus;
    HasLayout: Boolean;
    LayoutOffset: Integer;
    function Next(out Frame: TLdFrame): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function TChangingCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  if Status <> lsOk then
    Exit(Status);
  Inc(fSequence);
  Frame := NewFrame(Width, Height, pfRGB24, fSequence, GetTickCount64);
  Frame.Pixels[1] := AnsiChar(fSequence and 255);
  Result := lsOk;
end;

function TChangingCapture.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  I: Integer;
begin
  Layout := SurfaceLayout(Info.Width, Info.Height);
  if HasLayout then
  begin
    Layout.Bounds.X := LayoutOffset;
    SetLength(Layout.Items, 2);
    for I := 0 to 1 do
    begin
      Layout.Items[I].Id := I + 1;
      Layout.Items[I].Name := 'Display ' + IntToStr(I + 1);
      Layout.Items[I].Bounds.X := LayoutOffset + I * (Info.Width div 2);
      Layout.Items[I].Bounds.W := Info.Width div 2;
      Layout.Items[I].Bounds.H := Info.Height;
      Layout.Items[I].PixelWidth := Info.Width div 2;
      Layout.Items[I].PixelHeight := Info.Height;
    end;
  end;
  Result := lsOk;
end;

function TChangingCapture.Backend: string;
begin
  Result := 'changing-test';
end;

function TChangingCapture.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TChangingCapture.Close;
begin
  Status := lsClosed;
end;

procedure TestDesktopRecovery;
var
  A, B: ILdTransport;
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Capture: ILdCapture;
  Source: TChangingCapture;
  Guard: ILdDesktopGuard;
  GuardObj: TTestGuard;
  I: Integer;
  F: TLdFrame;
  Deadline: QWord;
begin
  CreateMemoryPair(A, B);
  Source := TChangingCapture.Create;
  Capture := Source;
  Source.Width := 32;
  Source.Height := 24;
  Source.Status := lsOk;
  GuardObj := TTestGuard.Create;
  Guard := GuardObj;
  GuardObj.Access := lsOk;
  GuardObj.CurrentRevision := 1;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Server := TLdRemoteServer.Create(Capture, CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 60);
  Client := nil;
  try
    Server.SetDesktopGuard(Guard);
    Server.EnableAsyncEncoding;
    Server.EnableTileCache;
    Server.AddPeer(A);
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, [lpView]);
    Client.EnableAsyncDecoding;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Initial capture');
      Sleep(2);
    until Latest.Snapshot(F) or (GetTickCount64 >= Deadline);
    Check(ValidFrame(F) and (F.Info.Width = 32), 'First geometry');

    // Native revision changes even while an encode job may be in flight.
    Source.Status := lsAgain;
    Inc(GuardObj.CurrentRevision);
    Deadline := GetTickCount64 + 1000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Guard revision pause');
      Sleep(2);
    until Client.DesktopPaused or (GetTickCount64 >= Deadline);
    Check(Client.DesktopPaused and not Server.Stopped, 'Revision pauses share');
    Source.Width := 48;
    Source.Height := 36;
    Source.Status := lsOk;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Resume resized capture');
      Sleep(2);
    until (not Client.DesktopPaused and Latest.Snapshot(F) and (F.Info.Width = 48)) or
      (GetTickCount64 >= Deadline);
    Check(not Client.DesktopPaused and (F.Info.Width = 48) and not Server.Stopped,
      'Resize restores full reference');
    Check(Server.Stats.DesktopEpochs = 1, 'One epoch for the same native transition');

    // A capture outage without a new identity is recoverable as well.
    Source.Status := lsAgain;
    Deadline := GetTickCount64 + 2200;
    repeat
      Server.Step;
      Require(Client.Poll, 'Transient capture outage');
      Sleep(10);
    until Client.DesktopPaused or (GetTickCount64 >= Deadline);
    Check(Client.DesktopPaused and not Server.Stopped, 'Temporary outage stays connected');
    Source.Status := lsOk;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Resume after outage');
      Sleep(2);
    until not Client.DesktopPaused or (GetTickCount64 >= Deadline);
    Check(not Client.DesktopPaused and (Server.Stats.DesktopEpochs = 2),
      'Temporary outage recovered by another full frame');

    GuardObj.Access := lsDenied;
    Check((Server.Step = lsDenied) and Server.Stopped, 'Revocation remains terminal');
    Client.Poll;
    Check(Client.State = ssClosed, 'Revoked connection closed');
    // Even if the OS later allows access, do not resurrect that consent.
    GuardObj.Access := lsOk;
    for I := 1 to 2 do
      Check(Server.Step = lsClosed, 'Revoked share stays closed');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestDisplayLayout;
var
  O: TLdCaptureOptions;
  C: ILdCapture;
  Provider: ILdCaptureLayout;
  F: TLdFrame;
  L, D: TLdDisplayLayout;
  A, B, Clipped: TLdRect;
  Wire, Bad: RawByteString;
  NX, NY: Word;
  I: Integer;
begin
  O := DefaultCaptureOptions;
  O.Backend := 'synthetic-dual';
  C := CreateCapture(O);
  Require(C.Next(F), 'Dual source');
  Check(Supports(C, ILdCaptureLayout, Provider), 'Capture describes layout');
  Require(Provider.DescribeLayout(F.Info, L), 'Dual layout');
  Check(ValidDisplayLayout(L) and (Length(L.Items) = 2) and
    (L.Bounds.X = -640), 'Signed virtual origin');
  Wire := PackDisplayLayout(L);
  Check((Wire <> '') and UnpackDisplayLayout(Wire, D) and
    (PackDisplayLayout(D) = Wire), 'Layout wire round trip');
  Check((D.Items[0].Bounds.X = -640) and (D.Items[1].Bounds.X = 0), 'Signed item coordinates');
  Check(DisplayArea(D, 0, A) and DisplayArea(D, 1, B), 'Both display areas');
  Check((A.X = 0) and (A.W = 640) and (B.X = 640) and (B.W = 640), 'Exact viewport partition');
  Check(not IntersectArea(A, B, Clipped), 'Adjacent regions do not overlap');
  for I := 0 to B.W - 1 do
  begin
    Check(MapViewportPoint(B, D.Width, D.Height, I, 0, B.W, B.H, NX, NY), 'Map point');
    Check((Int64(NX) * (D.Width - 1) div 65535 = B.X + I) and (NY = 0),
      'Native integer denormalization preserves display boundaries');
  end;
  Check(MapViewportPoint(B, D.Width, D.Height, 319, 179, 320, 180, NX, NY) and
    (NX = 65535) and (NY = 65535), 'Scaled right/bottom viewport corner');
  Check(not MapViewportPoint(B, D.Width, D.Height, -1, 0, 320, 180, NX, NY), 'Reject outside view');
  D.Width := 639;
  D.Height := 180;
  Check(ValidDisplayLayout(D) and DisplayArea(D, 0, A) and DisplayArea(D, 1, B) and
    (A.X + A.W = B.X) and (B.X + B.W = D.Width), 'Odd scaled width, no seam gap');
  for I := 0 to Length(Wire) - 1 do
    Check(not UnpackDisplayLayout(Copy(Wire, 1, I), D), 'Reject truncated layout');
  Check(not UnpackDisplayLayout(Wire + #0, D), 'Reject trailing bytes');
  Bad := Wire;
  Bad[25] := #255;
  Check(not UnpackDisplayLayout(Bad, D), 'Reject oversized display count');
  Check(UnpackDisplayLayout(Wire, D), 'Decode for invalid fixtures');
  D.Items[1].Id := D.Items[0].Id;
  Check(PackDisplayLayout(D) = '', 'Reject duplicate display identity');
  Check(UnpackDisplayLayout(Wire, D), 'Decode for bounds fixture');
  Inc(D.Items[0].Bounds.W, D.Bounds.W);
  Check(PackDisplayLayout(D) = '', 'Reject display outside authorized bounds');
  Check(UnpackDisplayLayout(Wire, D), 'Decode for name fixture');
  D.Items[0].Name := 'bad' + #10 + 'name';
  Check(PackDisplayLayout(D) = '', 'Reject control bytes in display name');
  D := SurfaceLayout(640, 360);
  Check(UnpackDisplayLayout(PackDisplayLayout(D), L) and (Length(L.Items) = 0),
    'Opaque source does not invent monitors');
  C.Close;
end;

procedure TestDisplaySession;
var
  A, B: ILdTransport;
  Source: TChangingCapture;
  Capture: ILdCapture;
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Target: TPresentationSink;
  Sink: ILdFrameSink;
  Mock: TMockInput;
  Input: ILdInputInjector;
  P: TLdPermissions;
  L: TLdDisplayLayout;
  Area: TLdRect;
  E: TLdInputEvent;
  Deadline: QWord;
begin
  Source := TChangingCapture.Create;
  Capture := Source;
  Source.Width := 64;
  Source.Height := 24;
  Source.Status := lsOk;
  Source.HasLayout := True;
  Source.LayoutOffset := -32;
  Target := TPresentationSink.Create;
  Sink := Target;
  Mock := TMockInput.Create;
  Input := Mock;
  P := [lpView, lpMouse];
  CreateMemoryPair(A, B, 2);  // metadata and video may fill the transport
  Server := TLdRemoteServer.Create(Capture, CreateEncoder(lcRaw),
    CreateTokenAuthenticator(Token, P), CreateFixedAuthorization(P), 60, Input);
  Client := nil;
  try
    Server.AddPeer(A);
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, P);
    Client.EnableDeferredPresentation;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Initial display session');
      Sleep(2);
    until (Client.PresentationStats.Submitted > 0) or (GetTickCount64 >= Deadline);
    Check(not Client.DisplayLayout(L), 'No layout for unpresented initial image');
    Require(Client.PresentPending, 'First layout frame');
    Check(Client.DisplayLayout(L) and (L.Bounds.X = -32) and (Length(L.Items) = 2),
      'Layout available with matching presentation');
    Check(DisplayArea(L, 1, Area), 'Right monitor');
    E := Default(TLdInputEvent);
    E.Kind := ikMove;
    Check(MapViewportPoint(Area, L.Width, L.Height, 0, 0, Area.W, Area.H, E.X, E.Y),
      'Right monitor input mapping');
    Require(Client.SendInput(E), 'Mapped input');
    Server.Step;
    Check((Mock.Count = 1) and (Mock.Last.X = E.X), 'Full desktop coordinates injected');
    // Native logical origin changes while the transmitted dimensions do not.
    Source.LayoutOffset := -64;
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Layout transition');
      if Client.DesktopPaused then
        Break;
      Client.PresentPending;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(Client.DesktopPaused and not Client.DisplayLayout(L), 'Old layout revoked');
    Check(Client.SendInput(E) = lsDenied, 'Input suspended during layout transition');
    Deadline := GetTickCount64 + 3000;
    repeat
      Server.Step;
      Require(Client.Poll, 'New layout');
      Client.PresentPending;
      if Client.DisplayLayout(L) and (L.Bounds.X = -64) then
        Break;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(Client.DisplayLayout(L) and (L.Bounds.X = -64) and not Client.DesktopPaused and
      (Server.Stats.DesktopEpochs = 1) and not Server.Stopped, 'Same size new layout resumes');
    // Returned dynamic arrays must not let an integrator mutate client state.
    L.Items[0].Name := 'changed';
    Check(Client.DisplayLayout(L) and (L.Items[0].Name = 'Display 1'), 'Independent layout snapshot');
  finally
    Client.Free;
    Server.Free;
  end;
end;

procedure TestDisplayMismatch;
var
  A, B: ILdTransport;
  Client: TLdRemoteClient;
  Protocol: ILdProtocol;
  Sink: ILdFrameSink;
  Encoder: ILdEncoder;
  F: TLdFrame;
  E: TLdEncoded;
  L: TLdDisplayLayout;
  Raw: RawByteString;
begin
  CreateMemoryPair(A, B);
  Protocol := CreateProtocol;
  Sink := TLdLatestFrame.Create;
  Client := TLdRemoteClient.Create(B, Protocol, Sink, Token, lcRaw, [lpView]);
  try
    Require(A.Receive(Raw), 'Receive Hello');
    Require(A.Send(Protocol.Pack(mkAccepted, AnsiChar(Ord(lcRaw)) + #1)), 'Accept');
    L := SurfaceLayout(16, 16);
    Require(A.Send(Protocol.Pack(mkDisplayLayout, PackAck(1) + PackDisplayLayout(L))), 'Layout');
    F := NewFrame(8, 8, pfRGB24, 1, 1);
    Encoder := CreateEncoder(lcRaw);
    Require(Encoder.Encode(F, E), 'Encode wrong geometry');
    Require(A.Send(Protocol.Pack(mkFrame, PackEncoded(E))), 'Wrong geometry frame');
    Client.Poll;
    Check((Client.State = ssClosed) and (Pos('display layout', Client.LastError) > 0),
      'Reject image inconsistent with layout');
  finally
    Client.Free;
  end;
end;

type
  TRecordingSource = class(TChangingCapture, ILdDesktopGuard, ILdDesktopRevision)
  public
    Access: TLdStatus;
    CurrentRevision: QWord;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
  end;

  TRecordingCursor = class(TInterfacedObject, ILdCursorProvider)
  public
    NX: Word;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
  end;

function TRecordingSource.CheckAccess: TLdStatus;
begin
  Result := Access;
end;

function TRecordingSource.Revision: QWord;
begin
  Result := CurrentRevision;
end;

function TRecordingCursor.ReadCursor(out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  Cursor.PositionKnown := True;
  Cursor.VisibilityKnown := True;
  Cursor.Visible := True;
  Cursor.X := NX;
  Cursor.Width := 1;
  Cursor.Height := 1;
  Cursor.ShapeRevision := 1;
  Cursor.PremultipliedBGRA := #0#0#255#255;
  Result := lsOk;
end;

procedure TestCaptureRecorder;
var
  Name: string;
  Source: TRecordingSource;
  CursorSource: TRecordingCursor;
  Capture: ILdCapture;
  Provider: ILdCursorProvider;
  Writer: ILdSessionRecordingWriter;
  Reader: ILdSessionRecordingReader;
  Recorder: TLdCaptureRecorder;
  Timeline: TLdRecordingTimeline;
  Frame: TLdFrame;
  Event: TLdRecordEvent;
  Counts: array[TLdRecordKind] of Integer;
  S: TLdStatus;
  FirstSequence, LastBlocks: QWord;
  SawDelta, SawNewGeometry: Boolean;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldc');
  Source := TRecordingSource.Create;
  Capture := Source;
  Source.Width := 512;
  Source.Height := 256;
  Source.Status := lsOk;
  Source.Access := lsUnsupported;
  Source.CurrentRevision := 1;
  CursorSource := TRecordingCursor.Create;
  Provider := CursorSource;
  Recorder := nil;
  Timeline := nil;
  try
    Writer := CreateSessionRecordingWriter(Name);
    Recorder := TLdCaptureRecorder.Create(Capture, CreateEncoder(lcRaw),
      Writer, Provider, True, False);
    Check(Recorder.CaptureFrame(Frame) = lsDenied, 'strict recorder guard');
    Check(Recorder.Blocks = 0, 'denied capture has no blocks');
    FreeAndNil(Recorder);
    Recorder := TLdCaptureRecorder.Create(Capture, CreateEncoder(lcRaw),
      Writer, Provider, True, True);
    Check(Recorder.SampleCursor = lsAgain, 'no cursor before frame');
    Require(Recorder.CaptureFrame(Frame), 'record native-style full');
    FirstSequence := Frame.Info.Sequence;
    Require(Recorder.SampleCursor, 'record independent cursor');
    Check(Recorder.SampleCursor = lsAgain, 'unchanged cursor suppressed');
    Source.Status := lsAgain;
    Check(Recorder.CaptureFrame(Frame) = lsAgain, 'no fresh video');
    CursorSource.NX := 32000;
    Require(Recorder.SampleCursor, 'cursor without fresh video');
    Source.Status := lsOk;
    Require(Recorder.CaptureFrame(Frame), 'record delta');
    Source.Width := 640;
    Inc(Source.CurrentRevision);
    Check(Recorder.SampleCursor = lsAgain, 'old geometry cursor blocked');
    Require(Recorder.CaptureFrame(Frame), 'record new epoch');
    Require(Recorder.SampleCursor, 'new epoch cursor');
    Require(Recorder.AddMarker('demo marker'), 'record explicit marker');
    LastBlocks := Recorder.Blocks;
    Source.Access := lsDenied;
    Check(Recorder.CaptureFrame(Frame) = lsDenied, 'revocation blocks frames');
    Check(Recorder.SampleCursor = lsDenied, 'revocation blocks cursor');
    Check(Recorder.AddMarker('not written') = lsDenied, 'revocation blocks marker');
    Check(Recorder.Blocks = LastBlocks, 'no writes after refusal');
    Check((Recorder.Captured = 3) and (Recorder.VideoUpdates = 3), 'recording counts');
    FreeAndNil(Recorder);
    Require(Writer.Finish, 'finish capture recording');
    Writer := nil;
    Reader := OpenSessionRecording(Name);
    Require(Reader.BuildIndex, 'index capture recording');
    FillChar(Counts, SizeOf(Counts), 0);
    SawDelta := False;
    SawNewGeometry := False;
    repeat
      S := Reader.NextEvent(Event);
      if S <> lsOk then
        Break;
      Inc(Counts[Event.Kind]);
      if Event.Kind = rkDelta then
        SawDelta := Event.Delta.BaseSequence = FirstSequence;
      if Event.Kind = rkLayout then
        if Event.Layout.Width = 640 then
          SawNewGeometry := True;
    until False;
    Check(S = lsClosed, 'read capture recording end');
    Check((Counts[rkEpoch] = 2) and (Counts[rkLayout] = 2) and
      (Counts[rkFrame] = 2) and (Counts[rkDelta] = 1) and
      (Counts[rkCursor] = 3) and (Counts[rkMarker] = 1) and
      (Counts[rkInput] = 0) and (Counts[rkTextReceipt] = 0), 'real capture tracks');
    Check(SawDelta and SawNewGeometry, 'capture delta and epoch reference');
    Timeline := TLdRecordingTimeline.Create;
    Require(Timeline.Build(Reader), 'capture timeline');
    Check(Timeline.Count = 11, 'capture timeline event count');
  finally
    Timeline.Free;
    Recorder.Free;
    Reader := nil;
    Writer := nil;
    Provider := nil;
    Capture.Close;
    Capture := nil;
    DeleteFile(Name);
  end;
end;

procedure TestP1RemoteRecordingAndClipboard;
const
  P: TLdPermissions = [lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite];
var
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Sync: TLdClipboardSync;
  A, B: ILdTransport;
  Input: ILdInputInjector;
  Mock: TMockInput;
  Local, Remote: ILdClipboard;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  ServerRecorder, ClientRecorder: ILdSessionRecorder;
  ServerFile, ClientFile: string;
  F: TLdFrame;
  E: TLdInputEvent;
  Receipt: TLdTextReceipt;
  Deadline: QWord;
  Value: RawByteString;
  ServerStats: TLdServerStats;
  ClientStats: TLdClientStats;
  SyncStats: TLdClipboardSyncStats;

  procedure Pump(Ms: Cardinal);
  var
    UntilMs: QWord;
  begin
    UntilMs := GetTickCount64 + Ms;
    repeat
      Server.Step;
      Require(Client.Poll, 'P1 client poll');
      Sync.Step;
      Sleep(5);
    until GetTickCount64 >= UntilMs;
  end;

  procedure Inspect(const Name: string; Peer: QWord);
  var
    Reader: ILdSessionRecordingReader;
    Event: TLdRecordEvent;
    Status: TLdStatus;
    Video, Keys, Texts, Receipts, Attribution: Integer;
    LastMarker: RawByteString;
  begin
    Reader := OpenSessionRecording(Name);
    Require(Reader.BuildIndex, 'P1 index recording');
    Video := 0;
    Keys := 0;
    Texts := 0;
    Receipts := 0;
    Attribution := 0;
    repeat
      Status := Reader.NextEvent(Event);
      if Status <> lsOk then
        Break;
      case Event.Kind of
        rkFrame, rkDelta: Inc(Video);
        rkMarker: LastMarker := Event.Marker;
        rkInput:
          begin
            if Event.Input.Kind = ikKey then
              Inc(Keys);
            if Event.Input.Kind = ikText then
              Inc(Texts);
            if Pos('peer=' + UIntToStr(Peer) + ' ', string(LastMarker)) = 1 then
              Inc(Attribution);
          end;
        rkTextReceipt: Inc(Receipts);
      end;
    until False;
    Check(Status = lsClosed, 'P1 recording closed');
    Check((Video > 0) and (Keys = 0) and (Texts = 1) and (Receipts = 1) and
      (Attribution = 1), 'P1 recordings and opt-in tracks');
  end;

begin
  Server := nil;
  Client := nil;
  Sync := nil;
  ServerFile := GetTempFileName(GetTempDir(False), 'lds');
  ClientFile := GetTempFileName(GetTempDir(False), 'ldc');
  try
    Mock := TMockInput.Create;
    Input := Mock;
    Local := CreateMemoryClipboard;
    Remote := CreateMemoryClipboard;
    Require(Local.WriteText('initial local'), 'local seed');
    Require(Remote.WriteText('initial remote'), 'remote seed');
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    CreateMemoryPair(A, B);
    ServerRecorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(ServerFile, [rtText]),
      CreateEncoder(lcRaw), [rtText]);
    ClientRecorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(ClientFile, [rtText]),
      CreateEncoder(lcRaw), [rtText]);
    Server := TLdRemoteServer.Create(CreateSyntheticCapture(32, 24), CreateEncoder(lcRaw),
      CreateTokenAuthenticator(Token, P), CreateFixedAuthorization(P), 10, Input, Remote);
    Server.AddPeer(A);
    Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token, lcRaw, P);
    Sync := TLdClipboardSync.Create(Client, Local, [csToRemote, csFromRemote], 250);
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(25);
      SyncStats := Sync.Stats;
      if Latest.Snapshot(F) and (SyncStats.Reads > 0) then
        Break;
    until GetTickCount64 >= Deadline;
    Check(Latest.Snapshot(F) and (SyncStats.Reads > 0), 'P1 initial baseline');
    Require(Local.ReadText(Value), 'local initial read');
    Check(Value = 'initial local', 'initial remote clipboard is not applied');
    Require(Remote.ReadText(Value), 'remote initial read');
    Check(Value = 'initial remote', 'initial local clipboard is not sent');
    Server.SetRecorder(ServerRecorder);
    Client.SetRecorder(ClientRecorder);
    E := Default(TLdInputEvent);
    E.Kind := ikKey;
    E.Code := 65;
    E.Down := True;
    Require(Client.SendInput(E), 'P1 key down');
    E.Down := False;
    Require(Client.SendInput(E), 'P1 key up');
    Require(Client.SendText('@'), 'P1 Unicode');
    Pump(100);
    Check(Client.TakeTextReceipt(Receipt) and (Receipt.Status = lsOk), 'P1 receipt');
    Check(Mock.Count >= 3, 'P1 injection');
    Require(Local.WriteText('local change'), 'local change');
    Pump(1200);
    Require(Remote.ReadText(Value), 'remote after local change');
    Check(Value = 'local change', 'automatic send');
    Require(Remote.WriteText('remote change'), 'remote change');
    Pump(1200);
    Require(Local.ReadText(Value), 'local after remote change');
    Check(Value = 'remote change', 'automatic receive');
    SyncStats := Sync.Stats;
    Check((SyncStats.Writes = 1) and (SyncStats.Applied = 1), 'no clipboard echo');
    ServerStats := Server.Stats;
    ClientStats := Client.Stats;
    Check((ServerStats.CaptureTime.Count > 0) and (ServerStats.EncodeTime.Count > 0) and
      (ServerStats.AckTime.Count > 0) and (ClientStats.DecodedFrames > 0) and
      (ClientStats.DecodeTime.Count > 0), 'P1 timing counters');
    Server.SetRecorder(nil);
    Client.SetRecorder(nil);
    Require(ServerRecorder.Finish, 'server recording finish');
    Require(ClientRecorder.Finish, 'viewer recording finish');
    Pump(50);
    Check(Client.State = ssActive, 'recording detach preserves session');
    FreeAndNil(Sync);
    FreeAndNil(Client);
    FreeAndNil(Server);
    Inspect(ServerFile, 1);
    Inspect(ClientFile, 0);
  finally
    Sync.Free;
    Client.Free;
    Server.Free;
    ServerRecorder := nil;
    ClientRecorder := nil;
    DeleteFile(ServerFile);
    DeleteFile(ClientFile);
  end;
end;

procedure TestGroupedDamage;
var
  A, B: TLdFrame;
  D: ILdDamageDetector;
  Regions: TLdRects;
  I: Integer;
begin
  A := NewFrame(64, 32, pfRGB24, 1, 0);
  B := A;
  UniqueString(B.Pixels);
  B.Info.Sequence := 2;
  for I := 0 to 31 do
    FillChar(B.Pixels[I * B.Info.Stride + 1], 32 * 3, 42);
  D := CreateDamageDetector(16);
  Require(D.Compare(B, A, Regions), 'group damage');
  Check((Length(Regions) = 2) and (Regions[0].W = 32) and
    (Regions[1].W = 32), 'horizontal grouping exact area');
end;


procedure TestCaptureFeedAndSelection;
var
  O: TLdCaptureOptions;
  Source, A, B, Selected: ILdCapture;
  Feed: ILdCaptureFeed;
  Sample, Other: TLdCaptureSample;
  Options: TLdShareOptions;
  S: ILdCaptureSelection;
  G: ILdSelectionGeometry;
  Geometry: TLdSelectionGeometry;
  Rev: ILdShareRevision;
  Epoch, FirstID: QWord;
  X, Y: Word;
  Cursor, Mapped: TLdCursor;
  Guarded: TRecordingSource;
  Access: TLdDesktopAccessInfo;
  Pipe: TLdPipeline;
  Sink: ILdSampleSink;
begin
  O := DefaultCaptureOptions;
  O.Backend := 'synthetic-dual';
  Source := CreateCapture(O);
  Feed := CreateCaptureFeed(Source);
  A := Feed.NewReader;
  B := Feed.NewReader;
  Require(Feed.Pump, 'feed pump');
  Require(AcquireSample(A, Sample), 'reader A');
  Check(AcquireSample(A, Other) = lsAgain, 'reader A sees publication once');
  Require(AcquireSample(B, Other), 'reader B independent');
  Check(Sample.Frame.Info.Sequence = Other.Frame.Info.Sequence, 'same physical acquisition');
  FirstID := Sample.Layout.Items[0].Id;
  Sample.Layout.Items[0].Id := 999;
  Require(Feed.Snapshot(Sample), 'feed snapshot');
  Check(Sample.Layout.Items[0].Id = FirstID, 'snapshot layout is detached');
  A.Close;
  Require(Feed.Pump, 'feed after reader close');
  Require(AcquireSample(B, Other), 'reader B after A closes');

  Options := Default(TLdShareOptions);
  Options.Kind := skDisplay;
  Options.DisplayID := Other.Layout.Items[0].Id;
  Selected := CreateSelectedCapture(Feed, Options);
  S := Selected as ILdCaptureSelection;
  Rev := Selected as ILdShareRevision;
  G := Selected as ILdSelectionGeometry;
  Require(AcquireSample(Selected, Sample), 'selected first display');
  Check((Length(Sample.Layout.Items) = 1) and (Sample.Layout.Bounds.X < 0), 'signed selected layout');
  Epoch := Rev.ShareRevision;
  Options.DisplayID := Other.Layout.Items[1].Id;
  Options.MaxWidth := 320;
  Require(S.ApplyOptions(Options), 'select second display and resize');
  Check(Rev.ShareRevision > Epoch, 'share revision changed');
  Require(AcquireSample(Selected, Sample), 'selected second display');
  Check((Sample.Frame.Info.Width = 320) and (Sample.Layout.Items[0].Id = Options.DisplayID), 'resize preserves selected display');
  Require(G.Geometry(Geometry), 'selection geometry');
  Check(MapSelectedPoint(Geometry, 0, 0, X, Y) and (X >= 32768) and (Y = 0), 'mouse maps to second monitor');
  Cursor := Default(TLdCursor);
  Cursor.PositionKnown := True;
  Cursor.VisibilityKnown := True;
  Cursor.Visible := True;
  Cursor.Width := 2;
  Cursor.Height := 2;
  Cursor.PremultipliedBGRA := StringOfChar(#0, 16);
  Require(MapSelectedCursor(Geometry, Cursor, Mapped), 'cursor outside selection');
  Check(not Mapped.Visible, 'outside cursor hidden');
  Cursor.X := 65535;
  Require(MapSelectedCursor(Geometry, Cursor, Mapped), 'cursor inside selection');
  Check(Mapped.Visible and (Mapped.X = 65535) and (Mapped.Width = 1), 'scaled cursor');
  Options.DisplayID := High(QWord);
  Check(S.ApplyOptions(Options) = lsAgain, 'missing display is not silently replaced');
  Check(S.Options.DisplayID = Other.Layout.Items[1].Id, 'failed apply preserves previous options');
  Selected.Close;
  Feed.Close;
  Check(AcquireSample(B, Sample) = lsDenied, 'closed feed cannot publish');
  Source.Close;

  Guarded := TRecordingSource.Create;
  Source := Guarded;
  Guarded.Access := lsOk;
  Guarded.Width := 32;
  Guarded.Height := 24;
  Guarded.HasLayout := True;
  Feed := CreateCaptureFeed(Source);
  Pipe := TLdPipeline.Create(Source);
  try
    Sink := Feed as ILdSampleSink;
    Pipe.AddSampleSink(Sink);
    Require(Pipe.Step, 'sample pipeline');
    Require(Feed.Snapshot(Sample), 'guarded sample');
    Check(Pipe.RemoveSampleSink(Sink), 'remove sample sink');
    Check(not Pipe.RemoveSampleSink(Sink), 'remove absent sample sink');
    Guarded.Access := lsDenied;
    Access := QueryDesktopAccess(Guarded as ILdDesktopGuard);
    Check((Access.Status = lsDenied) and (Access.Reason = darDenied), 'guard diagnostic status');
    Check(Feed.Snapshot(Sample) = lsDenied, 'revocation invalidates retained sample');
    Guarded.Access := lsOk;
    Check(Feed.Snapshot(Sample) = lsDenied, 'revocation is terminal');
  finally
    Pipe.Free;
    Feed.Close;
    Source.Close;
  end;
end;

begin
  TestFrames;
  TestCaptureFeedAndSelection;
  TestGroupedDamage;
  TestP1RemoteRecordingAndClipboard;
  TestSurfacePool;
  TestPooledCompositor;
  TestPresentationQueue;
  TestDeferredSession;
  TestDesktopEpochTransfer;
  TestDesktopRecovery;
  TestDisplayLayout;
  TestDisplaySession;
  TestDisplayMismatch;
  TestCaptureWorker;
  TestDesktopWorker;
  TestAsyncRecorderOverflow;
  TestWire;
  TestUnicodeInput;
  TestMemory;
  TestRecording;
  TestPipeline;
  TestSession;
  TestSharedInput;
  TestSharedSession;
  TestCursorInvert;
  TestDeltaAndCursor;
  TestSessionRecording;
  TestCaptureRecorder;
  TestMouseTimeline;
  TestRecordingDiagnostics;
  if ParamCount > 0 then
    TestIndependentRecordingFixture(ParamStr(1));
  TestDeltaSession;
  TestUnverifiedSession;
  TestSessionDiagnostics;
  TestControlBackpressure;
  TestFlow;
  TestAltGrState;
  TestReliableClientAndText;
  TestVideoRecovery;
  TestVideoWorkers;
  TestAsyncSession;
  TestVersionedTiles;
  TestVideoFragments;
  TestLargeVideoSession;
  WriteLn('PASS: signed display layout, viewport mapping, layout epoch and mismatch rejection');
  WriteLn('PASS: versioned cache, bounded fragment credits, large RAW round trip');
  WriteLn('PASS: AltGr, client congestion, partial/deduplicated text receipts, clipboard retry, NACK and video workers');
  WriteLn('PASS: portable core, codecs, pipeline, recording, protocol, sessions, delta, cursor, guard, flow, Unicode and control backpressure');
end.
