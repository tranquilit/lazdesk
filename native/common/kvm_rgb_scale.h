/* Filtered BGRA desktop scaling for the Windows DXGI bridge.
 * The input is a top-down BGRA surface. Output is tightly packed RGB24.
 * There is no image scaling at native size: callers use kvm_pixels_rgb() and
 * kvm_pixels_rgb_rect() to preserve the fast dirty-rectangle path.
 */
#ifndef KVM_RGB_SCALE_H
#define KVM_RGB_SCALE_H
#include <stddef.h>
#include "kvm_pixels.h"

/* Sample source-pixel CENTRES, using 16.16 fixed point and edge clamping.
 * Mapping centre-to-centre prevents a half-pixel shift on downscaled images.
 */
static inline uint64_t kvm_rgb_sample_coord(uint32_t index, uint32_t src_length,
                                            uint32_t dst_length)
{
  uint64_t fixed = ((uint64_t)(2u * index + 1u) * src_length * 32768u) / dst_length;
  uint64_t last = ((uint64_t)(src_length - 1u)) << 16;
  fixed = fixed <= 32768u ? 0 : fixed - 32768u;
  return fixed > last ? last : fixed;
}

/* Exact incremental form of kvm_rgb_sample_coord(), without a division per
 * pixel. */
typedef struct { uint64_t at, rest, step, step_rest, last; uint32_t length; } KvmRgbAxis;
static inline KvmRgbAxis kvm_rgb_axis(uint32_t src_length, uint32_t dst_length)
{
  const uint64_t first = (uint64_t)src_length * 32768u, step = (uint64_t)src_length * 65536u;
  KvmRgbAxis a;
  a.at = first / dst_length;
  a.rest = first % dst_length;
  a.step = step / dst_length;
  a.step_rest = step % dst_length;
  a.last = ((uint64_t)(src_length - 1u)) << 16;
  a.length = dst_length;
  return a;
}
static inline uint64_t kvm_rgb_axis_next(KvmRgbAxis *a)
{
  const uint64_t value = a->at <= 32768u ? 0 : a->at - 32768u;
  a->at += a->step;
  a->rest += a->step_rest;
  if (a->rest >= a->length)
  {
    a->rest -= a->length;
    ++a->at;
  }
  return value > a->last ? a->last : value;
}

/* Blend with four weights whose sum is exactly 65536 (8 bits per axis). */
static inline void kvm_rgb_blend(uint8_t *out, const uint8_t *p00, const uint8_t *p10,
                                 const uint8_t *p01, const uint8_t *p11, uint32_t wx, uint32_t wy,
                                 unsigned red, unsigned blue)
{
  const uint32_t d = wx * wy, b = (wx << 8) - d, c = (wy << 8) - d, a = 65536u - b - c - d;
  out[0] = (uint8_t)((p00[red] * a + p10[red] * b + p01[red] * c + p11[red] * d + 32768u) >> 16);
  out[1] = (uint8_t)((p00[1] * a + p10[1] * b + p01[1] * c + p11[1] * d + 32768u) >> 16);
  out[2] = (uint8_t)((p00[blue] * a + p10[blue] * b + p01[blue] * c + p11[blue] * d + 32768u) >> 16);
}

/* Bilinear downscaling: smoother text / diagonal edges than nearest-neighbour
 * for GDI HALFTONE-like rendering. This is not bit-identical to GDI HALFTONE.
 */
static inline int kvm_rgb_bilinear_bgra(const uint8_t *src, size_t src_size, uint32_t stride,
                                        uint32_t sw, uint32_t sh, unsigned rotation, uint8_t *dst,
                                        size_t dst_capacity, uint32_t dw, uint32_t dh)
{
  uint32_t x, y, rw = (rotation & 1u) ? sh : sw, rh = (rotation & 1u) ? sw : sh;
  if (!src || !dst || !kvm_dimensions(sw, sh) || !kvm_dimensions(dw, dh) || rotation > 3 ||
      (uint64_t)stride < (uint64_t)sw * 4u ||
      (uint64_t)(sh - 1u) * stride + (uint64_t)sw * 4u > src_size ||
      (uint64_t)dw * dh * 3u > dst_capacity)
    return 0;
  /* Position in the ROTATED view = origin + x * across + y * down. */
  const ptrdiff_t line = (ptrdiff_t)stride;
  const ptrdiff_t bottom = (ptrdiff_t)(sh - 1u) * line, right = (ptrdiff_t)(sw - 1u) * 4;
  const ptrdiff_t origin = rotation == 1 ? bottom : rotation == 2 ? bottom + right
                         : rotation == 3 ? right : 0;
  const ptrdiff_t across = rotation == 1 ? -line : rotation == 2 ? -4 : rotation == 3 ? line : 4;
  const ptrdiff_t down = rotation == 1 ? 4 : rotation == 2 ? -line : rotation == 3 ? -4 : line;
  KvmRgbAxis vertical = kvm_rgb_axis(rh, dh);
  for (y = 0; y < dh; ++y)
  {
    const uint64_t fy = kvm_rgb_axis_next(&vertical);
    const uint32_t y0 = (uint32_t)(fy >> 16), y1 = (y0 + 1u < rh) ? y0 + 1u : y0;
    const uint32_t wy = (uint32_t)(fy & 65535u) >> 8;
    const uint8_t *row0 = src + origin + (ptrdiff_t)y0 * down;
    const uint8_t *row1 = src + origin + (ptrdiff_t)y1 * down;
    KvmRgbAxis horizontal = kvm_rgb_axis(rw, dw);
    for (x = 0; x < dw; ++x)
    {
      const uint64_t fx = kvm_rgb_axis_next(&horizontal);
      const uint32_t x0 = (uint32_t)(fx >> 16), x1 = (x0 + 1u < rw) ? x0 + 1u : x0;
      const ptrdiff_t left = (ptrdiff_t)x0 * across, next = (ptrdiff_t)x1 * across;
      kvm_rgb_blend(dst, row0 + left, row0 + next, row1 + left, row1 + next,
                    (uint32_t)(fx & 65535u) >> 8, wy, 2, 0);
      dst += 3;
    }
  }
  return 1;
}
/* RGB24 input/output, filtered downscaling without a BGRA intermediate. */
static inline int kvm_rgb_bilinear_rgb24(const uint8_t *src,size_t srcsize,uint32_t sw,uint32_t sh,
                                        uint8_t *dst,size_t cap,uint32_t dw,uint32_t dh)
{
  if (!src || !dst || !kvm_dimensions(sw,sh) || !kvm_dimensions(dw,dh) ||
      (uint64_t)sw*sh*3>srcsize || (uint64_t)dw*dh*3>cap) return 0;
  KvmRgbAxis vertical = kvm_rgb_axis(sh, dh);
  for (uint32_t y=0;y<dh;++y) {
    const uint64_t fy=kvm_rgb_axis_next(&vertical);
    const uint32_t y0=(uint32_t)(fy>>16), y1=y0+1<sh?y0+1:y0;
    const uint8_t *row0=src+(size_t)y0*sw*3, *row1=src+(size_t)y1*sw*3;
    KvmRgbAxis horizontal = kvm_rgb_axis(sw, dw);
    for (uint32_t x=0;x<dw;++x) {
      const uint64_t fx=kvm_rgb_axis_next(&horizontal);
      const size_t x0=(size_t)(fx>>16)*3, x1=(fx>>16)+1<sw?x0+3:x0;
      kvm_rgb_blend(dst,row0+x0,row0+x1,row1+x0,row1+x1,(uint32_t)(fx&65535u)>>8,
                    (uint32_t)(fy&65535u)>>8,0,2);
      dst+=3;
    }
  }
  return 1;
}
#endif
