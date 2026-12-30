// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The mark without its plate.
struct SilvexStrip: View {
    var body:some View {
        Canvas { context,size in
            let u = min(size.width,size.height)/100
            CoolSun.draw(&context,u,CGPoint(x:size.width/2-50*u,y:size.height/2-50*u),.now)
        }
    }
}

// The mark on its plate: the app's icon.
struct SilvexMark: View {
    var body: some View {
        Canvas { context,size in
            let u = size.width/100, look = Look.now
            let plate = Path(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:23*u,style:.continuous)
            context.fill(plate,with:.linearGradient(Gradient(colors:[look.sky[0],look.sky[1],look.sky[2]]),startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
            context.drawLayer { layer in
                layer.clip(to:plate)
                CoolSun.draw(&layer,u*1.20,CGPoint(x:-10*u,y:-10.5*u),look)
            }
            context.stroke(plate,with:.color(.white.opacity(0.18)),lineWidth:1.2*u)
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}
