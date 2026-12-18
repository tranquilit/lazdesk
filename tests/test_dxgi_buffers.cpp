// Portable regression test. The static bridge cannot depend on C++ exceptions.
#include "../native/windows/kvm_dxgi_buffers.h"
#include <cassert>
#include <memory>

struct Output
{
  int &alive;
  explicit Output(int &count) : alive(count) { ++alive; }
  ~Output() { --alive; }
};

int main()
{
  DxgiBuffer<unsigned> b;
  assert(b.empty() && b.begin() == b.end());
  assert(b.resize(3));
  b[0] = 5;
  auto *original = b.data();
  b.clear();
  assert(b.empty() && b.resize(2) && b.data() == original);
  assert(b.resize(1024) && b[0] == 5);
  assert(!b.resize(static_cast<size_t>(-1)));
  assert(b.size() == 1024 && b[0] == 5);
  int alive = 0;
  {
    DxgiOutputs<std::unique_ptr<Output>> outputs;
    for (int i = 0; i < 32; ++i)
      assert(outputs.append(std::make_unique<Output>(alive)));
    assert(!outputs.append(std::make_unique<Output>(alive)));
    assert(alive == 32 && outputs.size() == 32);
    for (const auto &out : outputs) assert(out);
  }
  assert(alive == 0);
}
