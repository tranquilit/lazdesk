/* Native-independent ROI and scaling contract tests. */
#include "../native/common/kvm_rgb_scale.h"
#include "../native/common/kvm_capture_stats.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* Straight 16.16 reference; the production filter uses 8-bit weights. */
static const uint8_t *view(const uint8_t *p,uint32_t sw,uint32_t sh,unsigned r,uint32_t x,uint32_t y) {
  uint32_t sx=r==1?y:r==2?sw-1-x:r==3?sw-1-y:x, sy=r==1?sh-1-x:r==2?sh-1-y:r==3?x:y;
  return p+((size_t)sy*sw+sx)*4;
}
static void check_filter(void) {
  static uint8_t bgra[17*13*4],rgb[17*13*3],out[23*23*3],out3[23*23*3];
  uint32_t seed=1;
  for (size_t i=0;i<sizeof(bgra);++i) { seed=seed*1664525u+1013904223u; bgra[i]=seed>>24; }
  for (size_t i=0;i<17*13;++i) for (int c=0;c<3;++c) rgb[i*3+c]=bgra[i*4+2-c];
  for (unsigned r=0;r<4;++r) for (uint32_t w=1;w<=23;++w) for (uint32_t h=1;h<=23;++h) {
    const uint32_t rw=r&1?13:17,rh=r&1?17:13;
    assert(kvm_rgb_bilinear_bgra(bgra,sizeof(bgra),17*4,17,13,r,out,sizeof(out),w,h));
    if (!r) assert(kvm_rgb_bilinear_rgb24(rgb,sizeof(rgb),17,13,out3,sizeof(out3),w,h) &&
                   !memcmp(out,out3,(size_t)w*h*3));
    for (uint32_t y=0;y<h;++y) for (uint32_t x=0;x<w;++x) for (int c=0;c<3;++c) {
      uint64_t fx=kvm_rgb_sample_coord(x,rw,w),fy=kvm_rgb_sample_coord(y,rh,h);
      uint32_t x0=fx>>16,y0=fy>>16,x1=x0+1<rw?x0+1:x0,y1=y0+1<rh?y0+1:y0;
      double a=(fx&65535)/65536.0,b=(fy&65535)/65536.0;
      double want=(view(bgra,17,13,r,x0,y0)[2-c]*(1-a)+view(bgra,17,13,r,x1,y0)[2-c]*a)*(1-b)+
                  (view(bgra,17,13,r,x0,y1)[2-c]*(1-a)+view(bgra,17,13,r,x1,y1)[2-c]*a)*b;
      double got=out[((size_t)y*w+x)*3+c];
      assert(got-want<3 && want-got<3);
    }
  }
}
int main(void) {
  check_filter();
  enum { SW=7,SH=5 };
  uint8_t src[SW*SH*4], full[SW*SH*3], cropped[SW*SH*3];
  for (unsigned y=0;y<SH;++y) for (unsigned x=0;x<SW;++x) {
    unsigned i=(y*SW+x)*4;
    src[i]=x*11; src[i+1]=y*13; src[i+2]=x+y*17; src[i+3]=255;
  }
  for (unsigned rot=0;rot<4;++rot) {
    uint32_t rw=(rot&1)?SH:SW,rh=(rot&1)?SW:SH;
    assert(kvm_pixels_rgb(src,sizeof(src),0,SW*4,SW,SH,0,0,SW,SH,rot,0,full,sizeof(full),rw,rh));
    for (unsigned y=0;y<rh;++y) for (unsigned x=0;x<rw;++x)
      for (unsigned h=1;h<=rh-y;++h) for (unsigned w=1;w<=rw-x;++w) {
        uint32_t cx,cy,cw,ch;
        assert(kvm_rotated_roi(SW,SH,rot,x,y,w,h,&cx,&cy,&cw,&ch));
        assert(kvm_pixels_rgb(src,sizeof(src),0,SW*4,SW,SH,cx,cy,cw,ch,rot,0,cropped,sizeof(cropped),w,h));
        for (unsigned j=0;j<h;++j)
          assert(!memcmp(cropped+j*w*3,full+((y+j)*rw+x)*3,w*3));
      }
  }
  uint32_t x,y,w,h;
  assert(kvm_logical_roi(10,10,15,15,1,1,5,5,&x,&y,&w,&h));
  assert(x==2 && y==2 && w==7 && h==7);
  assert(!kvm_logical_roi(10,10,15,15,9,0,2,2,&x,&y,&w,&h));
  assert(!kvm_rotated_roi(7,5,1,4,0,2,1,&x,&y,&w,&h));
  uint8_t rgb[]={0,0,0, 100,200,40, 100,0,40, 200,200,80}, out[3];
  assert(kvm_rgb_bilinear_rgb24(rgb,sizeof(rgb),2,2,out,sizeof(out),1,1));
  assert(out[0]==100 && out[1]==100 && out[2]==40);
  assert(!kvm_rgb_bilinear_rgb24(rgb,sizeof(rgb)-1,2,2,out,sizeof(out),1,1));
  assert(!kvm_rgb_bilinear_rgb24(rgb,sizeof(rgb),2,2,out,2,1,1));
  puts("PASS: ROI rotations, inward physical clipping and RGB filtering");
}
