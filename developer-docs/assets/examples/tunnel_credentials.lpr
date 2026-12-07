program tunnel_credentials;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, mormot.core.base, mormot.crypt.factory, mormot.crypt.ecc;

// Generate one test identity on its own endpoint, never send its private key
// to the relay or the other endpoint. Use a private, non-shared directory.
procedure Run;
var
  Identity, CheckPublic: ICryptCert;
  Prefix, SignFile, VerifyFile: TFileName;
  Password: SpiUtf8;
begin
  if ParamCount <> 1 then
  begin
    WriteLn('tunnel_credentials FILE_PREFIX');
    WriteLn('Set LAZDESK_TUNNEL_KEY_PASSWORD before running.');
    WriteLn('Creates PREFIX.identity and PREFIX.public using syn-es256.');
    ExitCode := 1;
    Exit;
  end;
  Prefix := ParamStr(1);
  if Prefix = '' then
    raise Exception.Create('Missing output prefix');
  SignFile := Prefix + '.identity';
  VerifyFile := Prefix + '.public';
  if FileExists(SignFile) or FileExists(VerifyFile) then
    raise Exception.Create('Choose a new output prefix');
  Password := SpiUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_KEY_PASSWORD'));
  try
    if Password = '' then
      raise Exception.Create('Set a strong private key password');
    Identity := Cert('syn-es256').Generate([cuDigitalSignature]);
    Identity.SaveToFile(SignFile, cccCertWithPrivateKey, Password);
    Identity.SaveToFile(VerifyFile, cccCertOnly);
    // Check both files can be read using the expected content type.
    CheckPublic := Cert('syn-es256');
    if not CheckPublic.LoadFromFile(SignFile, cccCertWithPrivateKey, Password) or
       not CheckPublic.HasPrivateSecret then
      raise Exception.Create('Signing identity could not be read back');
    CheckPublic := Cert('syn-es256');
    if not CheckPublic.LoadFromFile(VerifyFile, cccCertOnly) or
       CheckPublic.HasPrivateSecret or
       (CheckPublic.GetSerial <> Identity.GetSerial) then
      raise Exception.Create('Public certificate could not be read back');
    WriteLn('Local private identity: ', ExpandFileName(SignFile));
    WriteLn('Public certificate: ', ExpandFileName(VerifyFile));
    WriteLn('Exchange only the public certificate through a trusted channel.');
  finally
    FillZero(RawByteString(Password));
  end;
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
