// SPDX-License-Identifier: GPL-3.0-or-later
// train <picture 1> <picture 2>: the weights of silvex-detail.h, printed. Each picture is rendered small and jittered, still and moving,
// at four sizes and four exposures. MetalFX builds 1080p from it, and least squares finds, for each case, the weights that bring
// that closest to the true picture. The luma, the cases and the order of the weights are those of the shader.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
static id<MTLDevice> device; static id<MTLCommandQueue> q;
enum { IW=864, IH=486, W=1920, H=1080, SW=2940, SH=1654 };
static id<MTLTexture> tex(MTLPixelFormat f,int w,int h,BOOL sh){MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];d.usage=7;d.storageMode=sh?MTLStorageModeShared:MTLStorageModePrivate;return [device newTextureWithDescriptor:d];}
static id<MTLComputePipelineState> mkp(id<MTLLibrary> l,NSString*n){NSError*e;id p=[device newComputePipelineStateWithFunction:[l newFunctionWithName:n] error:&e];if(!p){NSLog(@"%@ %@",n,e);exit(1);}return p;}
static void run(id<MTLCommandBuffer> cb,id p,const void*b,size_t n,NSArray*t,int w,int h){id<MTLComputeCommandEncoder>e=[cb computeCommandEncoder];[e setComputePipelineState:p];if(b)[e setBytes:b length:n atIndex:0];for(int i=0;i<(int)t.count;i++)if(t[i]!=[NSNull null])[e setTexture:t[i] atIndex:i];[e dispatchThreads:MTLSizeMake(w,h,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];[e endEncoding];}
static float hal(int i,int b){float f=1,r=0;for(;i>0;i/=b){f/=b;r+=f*(i%b);}return r;}
static id<MTLTexture> photo(NSString*path){CGImageSourceRef s=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],0);CGImageRef im=CGImageSourceCreateImageAtIndex(s,0,0);if(!im)return nil;size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im);uint8_t*b=calloc(w*h,4);CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGContextRef c=CGBitmapContextCreate(b,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast);CGContextDrawImage(c,CGRectMake(0,0,w,h),im);
 MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:w height:h mipmapped:YES];id<MTLTexture>t=[device newTextureWithDescriptor:d];[t replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:b bytesPerRow:w*4];id<MTLCommandBuffer>cb=[q commandBuffer];id<MTLBlitCommandEncoder>e=[cb blitCommandEncoder];[e generateMipmapsForTexture:t];[e endEncoding];[cb commit];[cb waitUntilCompleted];free(b);return t;}

static id plow,ptr;
static NSString*const T2=@"#include <metal_stdlib>\nusing namespace metal;\nconstexpr sampler ps(filter::linear,mip_filter::linear,address::mirrored_repeat);struct P{float2 in,out,jitter;float went,turn,ppx,lod,ex;};\n"
"kernel void plow(constant P&s[[buffer(0)]],texture2d<float,access::write>c[[texture(0)]],texture2d<float,access::write>d[[texture(1)]],texture2d<float,access::write>m[[texture(2)]],texture2d<float>t[[texture(3)]],uint2 g[[thread_position_in_grid]]){ float2 p=((float2(g)+0.5-s.jitter)/s.in*float2(1920,1080)+float2(s.went,s.went*0.5))*s.ppx; float3 v=t.sample(ps,p/float2(t.get_width(),t.get_height()),level(s.lod)).rgb*s.ex; c.write(float4(v,1),g); d.write(0.0025,g); m.write(float4(float2(s.turn,s.turn*0.5)*s.in/float2(1920,1080),0,0),g);}\n"
"static float3 area(constant P&s,texture2d<float>t,uint2 g){float3 v=0; for(int y=0;y<4;y++)for(int x=0;x<4;x++){float2 p=((float2(g)+(float2(x,y)+0.5)/4)/s.out*float2(1920,1080)+float2(s.went,s.went*0.5))*s.ppx; v+=t.sample(ps,p/float2(t.get_width(),t.get_height()),level(0)).rgb;} return v/16*s.ex;}\n"
"kernel void ptrue(constant P&s[[buffer(0)]],texture2d<float,access::write>c[[texture(0)]],texture2d<float>t[[texture(3)]],uint2 g[[thread_position_in_grid]]){c.write(float4(area(s,t,g),1),g);}\n";
struct P2 { vector_float2 in,out,jitter; float went,turn,ppx,lod,ex; };
struct shot { id<MTLTexture> out,t1080; };
static void setup(void){NSError*e;device=MTLCreateSystemDefaultDevice();q=[device newCommandQueue];id<MTLLibrary>l=[device newLibraryWithSource:T2 options:nil error:&e];if(!l){NSLog(@"%@",e);exit(1);}plow=mkp(l,@"plow");ptr=mkp(l,@"ptrue");}
static int NF=44;
static struct shot take(id<MTLTexture>t,int iw,int ih,float turn,float ex,float start,float k){struct shot r;id<MTLTexture>c=tex(MTLPixelFormatRGBA16Float,iw,ih,NO),d=tex(MTLPixelFormatR32Float,iw,ih,NO),m=tex(MTLPixelFormatRG16Float,iw,ih,NO);r.out=tex(MTLPixelFormatRGBA16Float,W,H,NO);r.t1080=tex(MTLPixelFormatRGBA16Float,W,H,NO);
 MTLFXTemporalScalerDescriptor*td=[MTLFXTemporalScalerDescriptor new];td.colorTextureFormat=c.pixelFormat;td.depthTextureFormat=d.pixelFormat;td.motionTextureFormat=m.pixelFormat;td.outputTextureFormat=r.out.pixelFormat;td.inputWidth=iw;td.inputHeight=ih;td.outputWidth=W;td.outputHeight=H;id<MTLFXTemporalScaler>s=[td newTemporalScalerWithDevice:device];float went=start;int n=8.0*W/iw*W/iw;
 for(int i=0;i<NF;i++){went+=turn;vector_float2 j={hal(i%n+1,2)-.5f,hal(i%n+1,3)-.5f};id<MTLCommandBuffer>cb=[q commandBuffer];
  {struct P2 a={{iw,ih},{SW,SH},j,went,turn,k,fmaxf(0,log2f(k)),ex};run(cb,plow,&a,sizeof a,@[c,d,m,t],iw,ih);if(i==NF-1){a.out=(vector_float2){W,H};run(cb,ptr,&a,sizeof a,@[r.t1080,NSNull.null,NSNull.null,t],W,H);}}
  s.colorTexture=c;s.depthTexture=d;s.motionTexture=m;s.outputTexture=r.out;s.jitterOffsetX=j.x;s.jitterOffsetY=j.y;s.motionVectorScaleX=s.motionVectorScaleY=1;s.depthReversed=YES;s.reset=i==0;[s encodeToCommandBuffer:cb];[cb commit];[cb waitUntilCompleted];}return r;}// Learned detail filter: 5x5 luma window, class by local gradient, 12 point-symmetric weights on differences to the middle.
enum { NA=8, NS_=4, NC=3, CL=NA*NS_*NC, NW=12 };
static float TS[3]={.010f,.030f,.080f}, TC[2]={.35f,.65f};
static inline int cls(const float*w){ // w: 5x5
 float a=0,b=0,c=0;for(int y=1;y<4;y++)for(int x=1;x<4;x++){int i=y*5+x;float gx=w[i+1]-w[i-1],gy=w[i+5]-w[i-5];float k=(x==2?2:1)*(y==2?2:1);a+=k*gx*gx;b+=k*gx*gy;c+=k*gy*gy;}
 a/=16;b/=16;c/=16;float d=sqrtf((a-c)*(a-c)+4*b*b),l1=(a+c+d)*.5f,l2=fmaxf(0,(a+c-d)*.5f),s=sqrtf(l1),s2=sqrtf(l2),co=(s-s2)/(s+s2+1e-6f);
 float th=.5f*atan2f(2*b,a-c);if(th<0)th+=M_PI;int an=(int)(th/M_PI*NA+.5f)%NA;int si=(s>TS[0])+(s>TS[1])+(s>TS[2]),ci=(co>TC[0])+(co>TC[1]);return (si*NC+ci)*NA+an;}
static double A[CL][NW*NW],B[CL][NW],Cnt[CL];static float K[CL][NW];
static void gather(const float*x,const float*y,int W_,int H_){ int T=16;double(*a)[CL][NW*NW]=calloc(T,sizeof*a);double(*b)[CL][NW]=calloc(T,sizeof*b);double(*n)[CL]=calloc(T,sizeof*n);
 dispatch_apply(T,DISPATCH_APPLY_AUTO,^(size_t t){for(int yy=20+(int)(t*(H_-40)/T);yy<20+(int)((t+1)*(H_-40)/T);yy+=1)for(int xx=20+(yy%2);xx<W_-20;xx+=2){int i=yy*W_+xx;float w0[25],w[25];for(int v=0;v<5;v++)for(int u=0;u<5;u++)w0[v*5+u]=x[i+(v-2)*W_+u-2];float r=y[i]-x[i];
  for(int d=0;d<8;d++){for(int v=0;v<5;v++)for(int u=0;u<5;u++){int p=u,q=v;if(d&1)p=4-p;if(d&2)q=4-q;if(d&4){int z=p;p=q;q=z;}w[v*5+u]=w0[q*5+p];}if((d&3)==3||(d&3)==2)continue; /* point symmetric twins are the same */
   int c=cls(w);float f[NW];for(int k=0;k<NW;k++)f[k]=w[k]+w[24-k]-2*w[12];for(int p=0;p<NW;p++){b[t][c][p]+=f[p]*r;for(int q=p;q<NW;q++)a[t][c][p*NW+q]+=f[p]*f[q];}n[t][c]++;}}});
 for(int t=0;t<T;t++)for(int c=0;c<CL;c++){Cnt[c]+=n[t][c];for(int i=0;i<NW;i++)B[c][i]+=b[t][c][i];for(int i=0;i<NW*NW;i++)A[c][i]+=a[t][c][i];}free(a);free(b);free(n);}
static void solve(double lam){double GA[NW*NW]={0},GB[NW]={0};for(int c=0;c<CL;c++){for(int i=0;i<NW*NW;i++)GA[i]+=A[c][i];for(int i=0;i<NW;i++)GB[i]+=B[c][i];}
 for(int c=0;c<CL;c++){double M[NW][NW+1];double tr=0;for(int i=0;i<NW;i++)tr+=A[c][i*NW+i];tr/=NW;for(int i=0;i<NW;i++){for(int j=0;j<NW;j++)M[i][j]=i<=j?A[c][i*NW+j]:A[c][j*NW+i];M[i][i]+=lam*tr+1e-9;M[i][NW]=B[c][i];}
  for(int i=0;i<NW;i++){int p=i;for(int j=i;j<NW;j++)if(fabs(M[j][i])>fabs(M[p][i]))p=j;for(int k=0;k<=NW;k++){double z=M[i][k];M[i][k]=M[p][k];M[p][k]=z;}for(int j=0;j<NW;j++)if(j!=i){double f=M[j][i]/M[i][i];for(int k=i;k<=NW;k++)M[j][k]-=f*M[i][k];}}
  for(int i=0;i<NW;i++)K[c][i]=Cnt[c]<400?0:M[i][NW]/M[i][i];}}
static NSString*const RS=@"#include <metal_stdlib>\nusing namespace metal;\n"
"inline float lu(float3 v){return dot(v,float3(.2126,.7152,.0722));}\n"
"inline float3 to(float3 v){float3 c=max(select(float3(0),v,isfinite(v)),0);return sqrt(c/(1+lu(c)));}\n"
"kernel void luma(texture2d<float>a[[texture(0)]],texture2d<float,access::write>b[[texture(1)]],uint2 g[[thread_position_in_grid]]){b.write(lu(to(a.read(g).rgb)),g);}\n";
int main(int ac,char**av){@autoreleasepool{setup();NSError*e;
 id<MTLLibrary>l=[device newLibraryWithSource:RS options:nil error:&e];if(!l){NSLog(@"%@",e);return 1;}id lumap=mkp(l,@"luma");
 float*x=malloc(4*W*H),*y=malloc(4*W*H);id<MTLTexture>lt=tex(MTLPixelFormatR32Float,W,H,YES);
 void(^rd)(id<MTLTexture>,float*)=^(id<MTLTexture>t,float*o){id<MTLCommandBuffer>cb=[q commandBuffer];run(cb,lumap,0,0,@[t,lt],W,H);[cb commit];[cb waitUntilCompleted];[lt getBytes:o bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];};
 int IWs[4]={768,864,960,1114},IHs[4]={432,486,540,626};
 for(int f=0;f<2;f++){id<MTLTexture>t=photo(f?@(av[2]):@(av[1]));for(int r=0;r<4;r++)for(int mv=0;mv<4;mv++){@autoreleasepool{struct shot s=take(t,IWs[r],IHs[r],mv*3.1f,(float[]){1,.25,4,.6}[(mv+f+r)%4],f*300+r*77,1.0+.35*((r+mv+f)%3));rd(s.out,x);rd(s.t1080,y);gather(x,y,W,H);}}}
 solve(1e-3);
 puts("constant half DETAIL[96][12] = {");
 for(int c=0;c<CL;c++){printf("{");for(int i=0;i<NW;i++){char v[16];snprintf(v,sizeof v,"%.3f",K[c][i]);printf("%s%s",strcmp(v,"0.000")&&strcmp(v,"-0.000")?v:"0",i<NW-1?",":"");}puts(c<CL-1?"},":"}");}
 puts("};");
}return 0;}
