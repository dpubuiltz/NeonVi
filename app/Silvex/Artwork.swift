// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The mark without its plate: one star.
struct SilvexStrip: View {
    var body:some View {
        Canvas { context,size in
            let u = min(size.width,size.height)/100, middle = CGPoint(x:size.width/2,y:size.height/2+2*u)
            NeonStar.draw(&context,middle,31*u,1,.now,haze:1.55)
        }
    }
}

// The mark on its plate: the app's icon.
struct SilvexMark: View {
    var body: some View {
        Canvas { context,size in
            let u = size.width/100, look = Look.now
            func at(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:x*u,y:y*u) }
            let plate = Path(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:23*u,style:.continuous)
            context.drawLayer { layer in
                layer.clip(to:plate)
                // Dark glass: lighter at the top, and the star throws its light on it.
                layer.fill(plate,with:.linearGradient(Gradient(colors:look == .stars ? [Color(rgb:0x33333E),Color(rgb:0x1A1A23),Color(rgb:0x0E0E14)]:[look.sky[1],look.sky[0]]),startPoint:at(30,0),endPoint:at(66,100)))
                layer.fill(plate,with:.radialGradient(Gradient(colors:[look.pair[0].opacity(0.36),look.pair[0].opacity(0.10),look.pair[0].opacity(0)]),center:at(50,53),startRadius:10*u,endRadius:64*u))
                NeonStar.draw(&layer,at(50,53),35*u,1,look)
                // A gloss over the upper left, as on polished glass.
                var gloss = Path()
                gloss.move(to:at(0,0)); gloss.addLine(to:at(100,0)); gloss.addQuadCurve(to:at(0,52),control:at(50,10)); gloss.closeSubpath()
                layer.fill(gloss,with:.linearGradient(Gradient(colors:[.white.opacity(0.15),.white.opacity(0.015)]),startPoint:at(10,0),endPoint:at(36,42)))
            }
            context.stroke(Path(roundedRect:CGRect(x:0.7*u,y:0.7*u,width:98.6*u,height:98.6*u),cornerRadius:22.4*u,style:.continuous),
                           with:.linearGradient(Gradient(colors:[.white.opacity(0.50),.white.opacity(0.06),look.pair[0].opacity(0.65)]),startPoint:at(20,0),endPoint:at(80,100)),lineWidth:1.3*u)
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}
