program encrypted_recording;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.recording;

// A fresh random key per recording; do not pass it in command line arguments.
// This helper decodes hexadecimal, it is NOT a password derivation function.
function HexBytes(const Hex: RawByteString): RawByteString;
var
  I: Integer;
  N: LongInt;
begin
  if (Length(Hex) = 0) or Odd(Length(Hex)) then
    raise ELazDesk.Create('Expected hexadecimal bytes');
  for I := 1 to Length(Hex) do
    if not (Hex[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      raise ELazDesk.Create('Invalid hexadecimal bytes');
  SetLength(Result, Length(Hex) div 2);
  for I := 1 to Length(Result) do
  begin
    N := StrToInt('$' + Copy(Hex, 2 * I - 1, 2));
    Result[I] := AnsiChar(N);
  end;
end;

procedure WriteRecording(const FileName: string; const Protector: ILdProtector);
var
  Capture: ILdCapture;
  Encoder: ILdEncoder;
  Writer: ILdRecordingWriter;
  Frame: TLdFrame;
  Encoded: TLdEncoded;
  Context: RawByteString;
  I: Integer;
begin
  if FileExists(FileName) then
    raise ELazDesk.Create('Output already exists; choose a fresh file/key');
  Context := HexBytes(Copy(RandomToken, 1, 32));  // unique 16-byte context
  Capture := CreateSyntheticCapture(320, 200);
  try
    Encoder := CreateEncoder(lcRle);
    Writer := CreateRecordingWriter(FileName, Protector, Context);
    for I := 1 to 10 do
    begin
      Require(Capture.Next(Frame), 'capture');
      Require(Encoder.Encode(Frame, Encoded), 'encode');
      Require(Writer.ConsumeEncoded(Encoded), 'seal and store');
    end;
    Require(Writer.Finish, 'finish encrypted recording');
    Writer := nil;
    WriteLn('Encrypted recording written: ', ExpandFileName(FileName));
  finally
    Capture.Close;
  end;
end;

procedure ReadRecording(const FileName: string; const Protector: ILdProtector);
var
  Player: ILdCapture;
  Frame: TLdFrame;
  Status: TLdStatus;
  Count: Integer;
begin
  Player := CreateRecordingCapture(OpenRecording(FileName, Protector));
  try
    Count := 0;
    repeat
      Status := Player.Next(Frame);
      if Status = lsClosed then
        Break;
      Require(Status, 'authenticated read');
      Inc(Count);
    until False;
    WriteLn('Authenticated and decoded ', Count, ' frames, including end marker.');
  finally
    Player.Close;
  end;
end;

procedure Run;
var
  Mode, FileName: string;
  KeyHex, Key: RawByteString;
  Protector: ILdProtector;
begin
  Mode := ParamStr(1);
  if Mode = '--generate-key' then
  begin
    WriteLn(RandomToken);
    Exit;
  end;
  if not ((Mode = 'write') or (Mode = 'read') or (Mode = 'roundtrip')) then
  begin
    WriteLn('encrypted_recording --generate-key');
    WriteLn('encrypted_recording write|read|roundtrip [encrypted.ldrec]');
    WriteLn('Set LAZDESK_RECORD_KEY to a fresh 64-character random hex key.');
    Exit;
  end;
  FileName := 'encrypted.ldrec';
  if ParamCount >= 2 then
    FileName := ParamStr(2);
  KeyHex := RawByteString(GetEnvironmentVariable('LAZDESK_RECORD_KEY'));
  if Length(KeyHex) <> 64 then
    raise ELazDesk.Create('Set LAZDESK_RECORD_KEY (64 hex characters)');
  Key := HexBytes(KeyHex);
  Protector := CreateAesGcmProtector(Key);
  // The protector owns its key. Avoid retaining the extra local raw copy.
  UniqueString(Key);
  FillChar(Key[1], Length(Key), 0);
  Key := '';
  KeyHex := '';
  if Mode <> 'read' then
    WriteRecording(FileName, Protector);
  if Mode <> 'write' then
    ReadRecording(FileName, Protector);
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.
