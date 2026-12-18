#pragma once
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <type_traits>
#include <utility>

// Storage for trivial pixels and native rectangle metadata. No throwing
// allocation or libstdc++ exception machinery in the Free Pascal link.
// Capacity survives small frames. Failed growth preserves the old buffer.
template <class T> class DxgiBuffer
{
  static_assert(std::is_trivial<T>::value && std::is_standard_layout<T>::value,
                "DXGI scratch storage requires POD elements");
  T *items = nullptr;
  size_t used = 0, capacity = 0;

public:
  DxgiBuffer() = default;
  DxgiBuffer(const DxgiBuffer &) = delete;
  DxgiBuffer &operator=(const DxgiBuffer &) = delete;
  ~DxgiBuffer() { std::free(items); }

  // Newly grown elements must be written before being read.
  [[nodiscard]] bool resize(size_t n) noexcept
  {
    if (n > capacity)
    {
      if (n > static_cast<size_t>(-1) / sizeof(T)) return false;
      auto *next = static_cast<T *>(std::realloc(items, n * sizeof(T)));
      if (!next) return false;
      items = next;
      capacity = n;
    }
    used = n;
    return true;
  }
  void clear() { used = 0; }
  size_t size() const { return used; }
  bool empty() const { return used == 0; }
  T *data() { return items; }
  const T *data() const { return items; }
  T &operator[](size_t i) { return items[i]; }
  const T &operator[](size_t i) const { return items[i]; }
  const T *begin() const { return items; }
  const T *end() const { return used ? items + used : items; }
};

// Enumeration callbacks must not allocate or throw across the Windows ABI.
template <class T> class DxgiOutputs
{
  T items[32]{};
  size_t used = 0;
public:
  [[nodiscard]] bool append(T item) noexcept
  {
    if (used == 32) return false;
    items[used++] = std::move(item);
    return true;
  }
  size_t size() const { return used; }
  bool empty() const { return used == 0; }
  const T *begin() const { return items; }
  const T *end() const { return items + used; }
};
