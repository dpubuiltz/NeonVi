// SPDX-License-Identifier: GPL-3.0-or-later
// shapes <picture.png> <seed>: a picture of overlapping shapes, bars and letters, for train.m. Nothing but what is drawn here.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
int main(int c,char**v){int W=5800,H=3300;srand48(atoi(v[2]));CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGContextRef x=CGBitmapContextCreate(0,W,H,8,0,cs,kCGImageAlphaPremultipliedLast);
CGContextSetRGBFillColor(x,.4,.4,.35,1);CGContextFillRect(x,CGRectMake(0,0,W,H));
// Shapes that cover one another, sizes by a power law: as edges are in photographs
for(int i=0;i<160000;i++){double t=drand48(),r=1/sqrt((1-t)/9+t/360000);r*=.5;if(i<40000)r*=2;double l=.08+.8*drand48();CGContextSaveGState(x);CGContextTranslateCTM(x,drand48()*W,drand48()*H);CGContextRotateCTM(x,drand48()*6.3);CGContextSetRGBFillColor(x,fmin(1,l*(.8+.4*drand48())),fmin(1,l*(.8+.4*drand48())),fmin(1,l*(.6+.4*drand48())),1);int k=i%4;double a=.3+.7*drand48();if(k<2)CGContextFillEllipseInRect(x,CGRectMake(-r,-r*a,2*r,2*r*a));else if(k==2)CGContextFillRect(x,CGRectMake(-r,-r*a,2*r,2*r*a));else{CGContextFillRect(x,CGRectMake(-r*4,-1.2,r*8,2.4+r*.03));}
CGContextRestoreGState(x);}
for(int i=0;i<260;i++){CTFontRef f=CTFontCreateWithName(CFSTR("Helvetica"),14+drand48()*50,0);NSAttributedString*s=[[NSAttributedString alloc]initWithString:@"SHOP Open 24 Street 187" attributes:@{(id)kCTFontAttributeName:(__bridge id)f,(id)kCTForegroundColorFromContextAttributeName:@YES}];double l=drand48()>.5?.95:.05;CGContextSetRGBFillColor(x,l,l,l,1);CGContextSetTextPosition(x,drand48()*W,drand48()*H);CTLineDraw(CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s),x);}
CGImageRef m=CGBitmapContextCreateImage(x);CGImageDestinationRef d=CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(v[1])],CFSTR("public.png"),1,0);CGImageDestinationAddImage(d,m,0);CGImageDestinationFinalize(d);}
