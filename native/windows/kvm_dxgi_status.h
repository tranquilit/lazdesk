// Portable classification of errors that happen while OPENING a duplication.
#ifndef KVM_DXGI_STATUS_H
#define KVM_DXGI_STATUS_H
#include <cstdint>
enum class DxgiStage { find_output, create_device, duplicate };
// -1 failure; -2 temporary, retry; -3 DXGI cannot serve this output (automatic
// mode may use GDI after a new guard check); -4 access denied, never replaced.
static inline int kvm_dxgi_open_status(uint32_t hr, DxgiStage stage)
{
  switch (hr)
  {
  case 0x80070005u: // E_ACCESSDENIED
    return -4;
  case 0x887A0005u: // DXGI_ERROR_DEVICE_REMOVED
  case 0x887A0007u: // DXGI_ERROR_DEVICE_RESET
  case 0x887A0025u: // DXGI_ERROR_MODE_CHANGE_IN_PROGRESS
  case 0x887A0026u: // DXGI_ERROR_ACCESS_LOST
  case 0x887A0028u: // DXGI_ERROR_SESSION_DISCONNECTED
    return -2;
  case 0x80004002u: // E_NOINTERFACE
  case 0x887A0004u: // DXGI_ERROR_UNSUPPORTED
  case 0x887A0022u: // DXGI_ERROR_NOT_CURRENTLY_AVAILABLE: too many duplications
    return -3;
  default:
    // No matching output or no usable D3D11 device is not a capture failure.
    return stage == DxgiStage::duplicate ? -1 : -3;
  }
}
#endif
