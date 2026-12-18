program test_portal_link;

{$mode objfpc}{$H+}
{$IFNDEF KVM_STATIC_PORTAL}{$FATAL Requires built-in portal}{$ENDIF}

uses cthreads, SysUtils, kvm_portal_static, lazdesk.platform.native;

function SessionVersion: Cardinal; cdecl; external name 'lazdesk_session_abi';

begin
  if (KvmPortalAbi <> 1) or (SessionVersion <> $00090001) then
    raise Exception.Create('Incompatible portal or session ABI');
  WriteLn('PASS: static portal and session ABIs');
end.
