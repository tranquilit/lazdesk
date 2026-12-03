unit direct_embedding;

{$mode objfpc}
{$H+}

interface

uses
  lazdesk.transport,
  mormot.net.tunnel;

// Host supplies relay, role-specific TTunnelLocal and high-entropy secret.
// See mormot.net.tunnel documentation for the two reciprocal handshake roles.
function OpenEmbeddedDirect(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawByteString): ILdTransport;

implementation

uses
  lazdesk.transport.direct,
  mormot.core.base;

function OpenEmbeddedDirect(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawByteString): ILdTransport;
begin
  Result := OpenDirectTransport(Tunnel, Sess, Relay, RawUtf8(Secret));
end;

end.
