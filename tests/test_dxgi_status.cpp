#include "../native/windows/kvm_dxgi_status.h"
#include <cstdio>
int main()
{
  const struct { uint32_t hr; DxgiStage stage; int expected; } cases[] = {
    {0x80070005u, DxgiStage::duplicate, -4},   {0x80070005u, DxgiStage::create_device, -4},
    {0x80070005u, DxgiStage::find_output, -4}, {0x887A0004u, DxgiStage::duplicate, -3},
    {0x887A0022u, DxgiStage::duplicate, -3},   {0x80004002u, DxgiStage::duplicate, -3},
    {0x887A0026u, DxgiStage::duplicate, -2},   {0x887A0025u, DxgiStage::duplicate, -2},
    {0x887A0028u, DxgiStage::duplicate, -2},   {0x887A0005u, DxgiStage::create_device, -2},
    {0u, DxgiStage::find_output, -3},          {0x80004005u, DxgiStage::create_device, -3},
    {0x80004005u, DxgiStage::duplicate, -1}};
  for (const auto &c : cases)
    if (kvm_dxgi_open_status(c.hr, c.stage) != c.expected)
    {
      std::printf("FAIL: HRESULT %08x\n", (unsigned)c.hr);
      return 1;
    }
  std::puts("PASS: DXGI open errors, temporary loss and denied access");
}
