unit kvm_tls_policy;

{$mode objfpc}
{$H+}

interface

uses
  SysUtils,
  mormot.core.base,
  mormot.net.sock;

/// Prepare the mORMot2 TLS backend for an outgoing connection under the configured policy.
procedure PrepareClientTls(const CAFile: string; var Context: TNetTlsContext);

implementation

uses
  mormot.lib.openssl11;

procedure PrepareClientTls(const CAFile: string; var Context: TNetTlsContext);
begin
  if (CAFile <> '') and not FileExists(CAFile) then
    raise Exception.Create('TLS CA file not found');
  InitNetTlsContext(Context);
  Context.IgnoreCertificateErrors := False;
  if CAFile <> '' then
  begin
    {$IFDEF WINDOWS}
    // SChannel clients use Windows trust stores, not CACertificatesFile.
    // An explicit PEM CA needs the OpenSSL TLS backend. mORMot's factory
    // is process-global; select it explicitly only for this CA-file mode.
    {$IF DECLARED(NewOpenSslNetTls)}
    if not OpenSslIsAvailable then
      raise Exception.Create('Custom CA on Windows requires OpenSSL; ' +
        'or trust the CA in Windows and leave the CA field empty');
    NewNetTls := @NewOpenSslNetTls;
    {$ELSE}
    raise Exception.Create('Custom CA on Windows requires OpenSSL support; ' +
      'or trust the CA in Windows and leave the CA field empty');
    {$ENDIF}
    {$ENDIF}
    Context.CACertificatesFile := RawUtf8(CAFile);
  end;
end;

end.
