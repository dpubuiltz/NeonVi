// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The mark without its plate: one star.
struct SilvexStrip: View {
    var body:some View {
        Canvas { context,size in
            let u = min(size.width,size.height)/100, middle = CGPoint(x:size.width/2,y:size.height/2+2*u)
            NeonStar.draw(&context,middle,26*u,1,.now,haze:1.85)
        }
    }
}

// The mark on its plate: the app's icon. Plain black, no frame, and the only colour is the light of the star.
struct SilvexMark: View {
    var body: some View {
        Canvas { context,size in
            let u = size.width/100
            let plate = Path(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:23*u,style:.continuous)
            context.fill(plate,with:.linearGradient(Gradient(colors:[Color(rgb:0x101014),.black]),startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
            context.drawLayer { layer in
                layer.clip(to:plate)
                NeonStar.draw(&layer,CGPoint(x:50*u,y:53*u),30*u,1,.now)
            }
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}
