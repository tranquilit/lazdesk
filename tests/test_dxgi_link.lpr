program test_dxgi_link;

{$mode objfpc}{$H+}
{$IFNDEF KVM_STATIC_DXGI}{$FATAL Requires built-in DXGI}{$ENDIF}

uses SysUtils, kvm_capture_dxgi;

var
  Capture: TKvmDxgiCapture;
  Reason: string;
begin
  Capture := TKvmDxgiCapture.Create;
  try
    if not Capture.CheckDxgi(Reason) then raise Exception.Create(Reason);
    WriteLn('PASS: built-in DXGI ABI and system DLL resolution');
  finally
    Capture.Free;
  end;
end.
