/* Native-independent ROI and scaling contract tests. */
#include "../native/common/kvm_rgb_scale.h"
#include "../native/common/kvm_capture_stats.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void) {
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
