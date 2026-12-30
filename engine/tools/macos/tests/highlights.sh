#!/bin/sh
# The detail step after MetalFX (tools/metal/bridge/silvex-detail.h) must not make sun glints brighter: how much light small bright
# points over dark cloth have after it, beside the plain sharpening. No game.
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/highlights.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/test.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <unistd.h>
#include <stdatomic.h>
typedef uint64_t u64;
static id<MTLDevice> device; static id<MTLCommandQueue> q;
static void make_resident(id<MTLAllocation> a){(void)a;} static void defer_unresident(id<MTLAllocation> a){(void)a;}
static id<MTLTexture> mfx_ensure_private_tex(__strong id<MTLTexture>*t,u64*w,u64*h,u64*f,u64*u,NSUInteger tw,NSUInteger th,MTLPixelFormat pf,MTLTextureUsage us,NSMutableArray*r){
 if(*t&&(*t).width==tw&&(*t).height==th&&(*t).pixelFormat==pf)return *t; MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:tw height:th mipmapped:NO]; d.usage=us;d.storageMode=MTLStorageModePrivate; return *t=[device newTextureWithDescriptor:d];}
#include "silvex-live.h"
#include "silvex-upscale.h"
static NSString *const GL = @"#include <metal_stdlib>\nusing namespace metal;\n"
"static float h(float2 p){return fract(sin(dot(floor(p),float2(12.9898,78.233)))*43758.5453);}\n"
"static float3 at(float2 p,float peak){ float2 c=floor(p/7.0); float r=h(c+3.0); float2 o=(float2(h(c+11.0),h(c+29.0))-0.5)*2.0; float d=length(p-(c+0.5)*7.0-o);\n"
" float3 cloth=float3(0.30,0.18,0.12)*(0.6+0.8*h(c+50.0)); return cloth+(r>0.75?peak*exp2(-d*d/2.2):0.0)*float3(1,0.95,0.85);}\n"
"kernel void glint(constant float&peak[[buffer(0)]],texture2d<float,access::write>o[[texture(0)]],uint2 g[[thread_position_in_grid]]){float3 v=0;for(int y=0;y<4;y++)for(int x=0;x<4;x++)v+=at(float2(g)+(float2(x,y)+0.5)/4.0,peak);o.write(float4(v/16.0,1),g);}\n";
enum { W = 512, H = 512 };
static id<MTLTexture> tex(void){MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:W height:H mipmapped:NO];d.usage=3;d.storageMode=MTLStorageModeShared;return [device newTextureWithDescriptor:d];}
static int bad; static double over_white, all_light;
static void look(const char*n,float pk,id<MTLTexture> t,double*base){
 static _Float16 px[W*H*4]; [t getBytes:px bytesPerRow:W*8 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
 double sum=0,over=0,top=0; int nov=0; for(int y=8;y<H-8;y++)for(int x=8;x<W-8;x++){_Float16*p=px+(y*W+x)*4;double l=.2126*p[0]+.7152*p[1]+.0722*p[2];sum+=l;if(l>1){over+=l;nov++;}if(l>top)top=l;}
 if(base[0]==0){base[0]=sum;base[1]=over;base[2]=top;}
 all_light=100*(sum/base[0]-1); over_white=100*(over/fmax(base[1],1e-9)-1);
 printf("peak %4.0f  %-22s light %+6.1f%%  light over white %+6.1f%%  brightest %+6.1f%%  white pixels %d\n",pk,n,100*(sum/base[0]-1),100*(over/fmax(base[1],1e-9)-1),100*(top/base[2]-1),nov);}
static void play(struct up_plan*p){id<MTLCommandBuffer> cb=[q commandBuffer]; id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder]; for(int i=0;i<p->n;i++){struct up_pass*s=&p->pass[i];[e setComputePipelineState:up_pso[s->k]];[e setBytes:&p->a length:sizeof p->a atIndex:0];for(int k=0;k<9;k++)[e setTexture:s->tex[k] atIndex:(NSUInteger)k];[e dispatchThreadgroups:s->groups threadsPerThreadgroup:s->threads];}[e endEncoding]; [cb commit];[cb waitUntilCompleted];}
int main(void){@autoreleasepool{device=MTLCreateSystemDefaultDevice();q=[device newCommandQueue];
 for(int i=0;i<2000&&!up_ready();i++)usleep(10000);
 NSError*e=nil; id<MTLLibrary> l=[device newLibraryWithSource:GL options:nil error:&e]; if(!l){NSLog(@"%@",e);return 1;}
 id<MTLComputePipelineState> gl=[device newComputePipelineStateWithFunction:[l newFunctionWithName:@"glint"] error:&e];
 for(int k=0;k<4;k++){float pk=(float[]){1.5f,4,12,40}[k]; id<MTLTexture> in=tex(),a=tex(),b=tex();
  id<MTLCommandBuffer> cb=[q commandBuffer];id<MTLComputeCommandEncoder> c=[cb computeCommandEncoder];[c setComputePipelineState:gl];[c setBytes:&pk length:4 atIndex:0];[c setTexture:in atIndex:0];[c dispatchThreads:MTLSizeMake(W,H,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];[c endEncoding];[cb commit];[cb waitUntilCompleted];
  double base[3]={0}; look("before",pk,in,base); struct up_plan p;
  memset(&p,0,sizeof p); p.a.out=(vector_float2){W,H}; p.a.sharp=0.2f; up_finish_add(&p,UP_FINISH,in,a); up_fill(&p); play(&p); look("plain sharpening 20",pk,a,base); double was=over_white;
  up_after_plan(&p,NO,in,b,nil,W,H,0.2f); play(&p); look("fine detail 20",pk,b,base);
  if(pk>=4&&(over_white>was+1.5||fabs(all_light)>2)){bad=1;fprintf(stderr,"highlights: glints of %.0f gain light\n",pk);}
 } if(!bad)puts("highlights: ok"); return bad;}}
OBJC
xcrun clang -fobjc-arc -O1 -w -I"$ROOT/tools/metal/bridge" "$TMP/test.m" -o "$TMP/test" -framework Foundation -framework Metal
"$TMP/test"
