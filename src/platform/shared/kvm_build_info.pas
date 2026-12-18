unit kvm_build_info;

{$mode objfpc}
{$H+}
{$I kvm_build.inc}

interface

/// Return a textual description of the compiled native feature profile.
function KvmBuildDescription: string;

implementation

function KvmBuildDescription: string;
begin
  {$IFDEF KVM_STANDALONE}
  Result := 'autonome: TurboJPEG integre';
  {$IFDEF LINUX}
  Result := Result + '; built-in session guard';
  {$ENDIF}
  {$IFDEF DARWIN}
  Result := Result + '; ScreenCaptureKit integre';
  {$ENDIF}
  {$IFDEF KVM_STATIC_DXGI}
  Result := Result + '; DXGI integre';
  {$ENDIF}
  {$IFDEF KVM_STATIC_PORTAL}
  Result := Result + '; built-in portal';
  {$ENDIF}
  {$IFDEF KVM_STATIC_CODEC}
  Result := Result + '; pont H264 integre';
  {$ELSE}
  Result := Result + '; codec JPEG uniquement';
  {$ENDIF}
  Result := Result + '; dynamic system libraries';
  {$ELSE}
  Result := 'standard';
  {$IFDEF KVM_STATIC_DXGI}
  Result := Result + '; DXGI integre';
  {$ENDIF}
  {$IFDEF KVM_STATIC_PORTAL}
  Result := Result + '; portail et session integres';
  {$ENDIF}
  {$IFDEF KVM_TURBOJPEG_LINKED}
  Result := Result + '; TurboJPEG integre';
  {$ENDIF}
  {$ENDIF}
end;

end.
