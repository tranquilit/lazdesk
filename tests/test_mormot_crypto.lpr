program test_mormot_crypto;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  Classes,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.recording,
  lazdesk.core,
  lazdesk.security,
  lazdesk.security.mormot;

procedure TestRecording(const Protector: ILdProtector);
var
  W: ILdSessionRecordingWriter;
  R: ILdSessionRecordingReader;
  E: TLdRecordEvent;
  F: TLdFrame;
  C: ILdCapture;
  Player: TLdRecordingPlayback;
  Name: string;
  Stream: TFileStream;
  B: Byte;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldc');
  Player := nil;
  try
    // Deterministic test key/context only; applications must generate fresh values.
    W := CreateSessionRecordingWriter(Name, [], Protector, StringOfChar('c', 16));
    E := Default(TLdRecordEvent);
    E.Kind := rkMarker;
    E.Marker := 'authenticated marker';
    Require(W.WriteEvent(E), 'encrypted marker');
    C := CreateSyntheticCapture(16, 16);
    Require(C.Next(F), 'encrypted capture');
    E := Default(TLdRecordEvent);
    E.Kind := rkFrame;
    E.TimeMs := 10;
    Require(CreateEncoder(lcRaw).Encode(F, E.Encoded), 'encrypted encode');
    Require(W.WriteEvent(E), 'encrypted frame');
    Require(W.Finish, 'encrypted finish');
    W := nil;
    R := OpenSessionRecording(Name, Protector);
    Require(R.BuildIndex, 'authenticated index');
    Player := TLdRecordingPlayback.Create(R);
    if not (Player.Seek(10) in [lsOk, lsClosed]) then
      raise Exception.Create('encrypted seek');
    if Player.Frame.Pixels <> F.Pixels then
      raise Exception.Create('encrypted seek pixels');
    FreeAndNil(Player);
    R := nil;
    Stream := TFileStream.Create(Name, fmOpenReadWrite);
    try
      Stream.Position := 29;
      Stream.ReadBuffer(B, 1);
      B := B xor 1;
      Stream.Position := 29;
      Stream.WriteBuffer(B, 1);
    finally
      Stream.Free;
    end;
    R := OpenSessionRecording(Name, Protector);
    if R.BuildIndex = lsOk then
      raise Exception.Create('tampered recording accepted');
  finally
    Player.Free;
    W := nil;
    R := nil;
    DeleteFile(Name);
  end;
end;

var
  P: ILdProtector;
  B, C: RawByteString;
begin
  P := CreateAesGcmProtector(StringOfChar('k', 32));
  Require(P.Seal('hello', 'context', B), 'encrypt');
  Require(P.Open(B, 'context', C), 'decrypt');
  if C <> 'hello' then
    raise Exception.Create('round trip');
  if P.Open(B, 'wrong context', C) = lsOk then
    raise Exception.Create('bad AAD accepted');
  B[Length(B)] := AnsiChar(Ord(B[Length(B)]) xor 1);
  if P.Open(B, 'context', C) = lsOk then
    raise Exception.Create('bad tag accepted');
  TestRecording(P);
  WriteLn('PASS: GCM round trip, recording index/seek and tampering');
end.
