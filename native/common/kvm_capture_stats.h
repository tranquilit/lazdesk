#ifndef KVM_CAPTURE_STATS_H
#define KVM_CAPTURE_STATS_H
#include <stdint.h>
typedef struct {
  uint64_t id;
  uint32_t width,height;
  uint64_t observations,converted,skipped,time_ns,flags;
} KvmCaptureSourceMetrics;
#if defined(__cplusplus)
static_assert(sizeof(KvmCaptureSourceMetrics)==56,"capture source metrics ABI");
#else
_Static_assert(sizeof(KvmCaptureSourceMetrics)==56,"capture source metrics ABI");
#endif
#endif
