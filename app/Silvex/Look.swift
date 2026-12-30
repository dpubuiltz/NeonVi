// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The app's own looks: four places and hours in the south, each with a pair of colours. All of it is drawn by the code below.
enum Look: String, CaseIterable, Identifiable {
    case sunset = "Ocean Sunset", midnight = "Neon Midnight", keys = "Coral Keys", swamp = "Swamp Morning"
    static let key = "look"
    static var now: Look {
        let name = ProcessInfo.processInfo.environment["SILVEX_LOOK"] ?? UserDefaults.standard.string(forKey:key) ?? ""
        return Look(rawValue:name) ?? .sunset
    }
    var id: String { rawValue }
    private func pick<T>(_ a:T,_ b:T,_ c:T,_ d:T) -> T {
        switch self {
        case .sunset: return a
        case .midnight: return b
        case .keys: return c
        case .swamp: return d
        }
    }
    private func tones(_ a:[UInt32],_ b:[UInt32],_ c:[UInt32],_ d:[UInt32]) -> [Color] { pick(a,b,c,d).map { Color(rgb:$0) } }
    var symbol: String { pick("sun.horizon.fill","moon.stars.fill","water.waves","leaf.fill") }
    var sky: [Color] { tones([0x140A33,0x4A1A78,0xC72E86,0xFF7A4D],[0x04030D,0x0C0A2E,0x2B1266,0x7A2AA0],[0x04263F,0x0A5E80,0x2FB9B4,0xFFD59A],[0x05150F,0x0F3D2C,0x4C8A4E,0xE6DC7A]) }
    var sun: [Color] { tones([0xFFE96B,0xFF8A4C,0xFF2E7E],[0xE8FBFF,0x8FB6FF,0x7A4DFF],[0xFFF6C2,0xFFC061,0xFF7E5F],[0xFBFFB0,0xD9E85A,0x7CC64B]) }
    var water: [Color] { tones([0x7A1F66,0x0E0619],[0x2A1160,0x04030D],[0x0B7C86,0x03202E],[0x1B5A3A,0x03110C]) }
    var city: Color { tones([0x150827],[0x07051C],[0x052B3D],[0x061D14])[0] }
    /// The two colours of everything that is chosen, filled or pressed, and what is written on them.
    var pair: [Color] { tones([0xFF3D8B,0xFF9142],[0x9B5CFF,0x2FD6FF],[0x12C9B7,0x3F9BFF],[0x2FCB74,0xB9E04A]) }
    var ink: Color { pick(Color.white,Color.white,Color(rgb:0x03202E),Color(rgb:0x04160D)) }
    var go: Color { tones([0x3DF5B0],[0x3DF5D8],[0x9BFFD9],[0xC6F56A])[0] }
    var stars: Int { pick(46,140,0,14) }
    var blend: LinearGradient { LinearGradient(colors:pair,startPoint:.topLeading,endPoint:.bottomTrailing) }
}

private struct Seeded {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) % 10_000)/10_000
    }
}

/// The mark: a setting sun with sunglasses. Drawn in a square of 100, the sun reaches 34 to each side of its middle.
enum CoolSun {
    static func draw(_ context: inout GraphicsContext,_ u: CGFloat,_ origin: CGPoint,_ look: Look) {
        func at(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:origin.x+x*u,y:origin.y+y*u) }
        let r:CGFloat = 34
        context.fill(Path(ellipseIn:CGRect(origin:at(-20,-20),size:CGSize(width:140*u,height:140*u))),
                     with:.radialGradient(Gradient(colors:[look.sun[2].opacity(0.60),look.sun[2].opacity(0)]),center:at(50,50),startRadius:26*u,endRadius:70*u))
        // Waves cut the lower half, the gaps wider towards the water.
        func wave(_ y:CGFloat) -> [CGPoint] { stride(from:CGFloat(12),through:88,by:2).map { x in at(x,y+1.2*sin(x/19*2*CGFloat.pi)) } }
        var cut = Path()
        cut.addLines([at(12,12),at(88,12)] + wave(58).reversed())
        cut.closeSubpath()
        var y:CGFloat = 58
        for i in 0..<5 {
            let top = y+1.6+0.65*CGFloat(i), bottom = top+4.6-0.5*CGFloat(i)
            cut.addLines(wave(top) + wave(bottom).reversed())
            cut.closeSubpath()
            y = bottom
        }
        context.drawLayer { layer in
            layer.clip(to:cut)
            layer.fill(Path(ellipseIn:CGRect(origin:at(50-r,50-r),size:CGSize(width:2*r*u,height:2*r*u))),
                       with:.linearGradient(Gradient(colors:look.sun),startPoint:at(50,16),endPoint:at(50,84)))
        }
        // Sunglasses, with the evening in their lenses.
        let frame = Color(rgb:0x12061F)
        func rim(_ width:CGFloat) -> StrokeStyle { StrokeStyle(lineWidth:width*u,lineCap:.round,lineJoin:.round) }
        for side in [CGFloat(-1),1] {
            func lens(_ x:CGFloat,_ y:CGFloat) -> CGPoint { at(50+side*x,y) }
            var glass = Path()
            glass.move(to:lens(29.5,34))
            glass.addQuadCurve(to:lens(5.5,36.5),control:lens(17,33.5))
            glass.addQuadCurve(to:lens(8,49),control:lens(4.2,44))
            glass.addQuadCurve(to:lens(17,53.5),control:lens(10.5,53.5))
            glass.addQuadCurve(to:lens(27.5,47.5),control:lens(25,53.5))
            glass.addQuadCurve(to:lens(29.5,34),control:lens(30.5,41))
            glass.closeSubpath()
            context.fill(glass,with:.linearGradient(Gradient(stops:[.init(color:Color(rgb:0x1A0B33),location:0),.init(color:Color(rgb:0x2C1150),location:0.38),
                                                                    .init(color:look.pair[0],location:0.80),.init(color:look.pair[1],location:1)]),startPoint:at(50,33),endPoint:at(50,54)))
            context.drawLayer { layer in
                layer.clip(to:glass)
                for (x,width,strength) in [(CGFloat(0),CGFloat(5),0.42),(8,2.2,0.26)] {
                    var shine = Path()
                    let left = 50+side*17-6+x
                    shine.addLines([at(left+4,32),at(left+4+width,32),at(left-4+width,56),at(left-4,56)])
                    shine.closeSubpath()
                    layer.fill(shine,with:.color(.white.opacity(strength)))
                }
            }
            context.stroke(glass,with:.color(frame),style:rim(3.4))
            var arm = Path()
            arm.addLines([lens(29.5,35.5),lens(33.5,38.5)])
            context.stroke(arm,with:.color(frame),style:rim(3.6))
        }
        var bridge = Path()
        bridge.move(to:at(44.5,38))
        bridge.addQuadCurve(to:at(55.5,38),control:at(50,34.6))
        context.stroke(bridge,with:.color(frame),style:rim(3.6))
    }
}

/// A place at its hour: sky, the sun, a skyline with lit windows, water and palms.
struct Scenery: View {
    var look: Look
    /// Behind the settings: only the light of the place, so that small text stays easy to read.
    var quiet = false
    static func palm(_ context: inout GraphicsContext,_ foot: CGPoint,_ height: CGFloat,_ lean: CGFloat,_ crown: CGFloat,_ color: Color) {
        let top = CGPoint(x:foot.x+lean*height,y:foot.y-height), w = crown*0.022
        var trunk = Path()
        trunk.move(to:CGPoint(x:foot.x-w*1.5,y:foot.y))
        trunk.addQuadCurve(to:CGPoint(x:top.x-w*0.6,y:top.y),control:CGPoint(x:foot.x-w*1.2,y:foot.y-height*0.55))
        trunk.addLine(to:CGPoint(x:top.x+w*0.6,y:top.y))
        trunk.addQuadCurve(to:CGPoint(x:foot.x+w*1.5,y:foot.y),control:CGPoint(x:foot.x+w*1.2,y:foot.y-height*0.55))
        context.fill(trunk,with:.color(color))
        let leaves:[(CGFloat,CGFloat)] = [(-0.40,0.04),(-0.33,0.20),(-0.17,0.29),(0.15,0.30),(0.32,0.19),(0.41,0.02),(-0.27,-0.13),(0.26,-0.15),(0.02,-0.20)]
        for (dx,dy) in leaves {
            let arch = CGPoint(x:top.x+dx*crown*0.52,y:top.y+min(dy,0)*crown*0.6-crown*0.13)
            var leaf = Path()
            leaf.move(to:top)
            leaf.addQuadCurve(to:CGPoint(x:top.x+dx*crown,y:top.y+dy*crown),control:arch)
            leaf.addQuadCurve(to:top,control:CGPoint(x:arch.x,y:arch.y+crown*0.085))
            context.fill(leaf,with:.color(color))
        }
    }
    var body: some View {
        Canvas { context,size in
            let w = size.width, h = size.height, all = Path(CGRect(origin:.zero,size:size))
            func light(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:Color,_ strength:Double) {
                let centre = CGPoint(x:x*w,y:y*h)
                context.fill(all,with:.radialGradient(Gradient(colors:[color.opacity(strength),color.opacity(0)]),center:centre,startRadius:0,endRadius:r*w))
            }
            if quiet {
                context.fill(all,with:.linearGradient(Gradient(colors:[look.sky[0],Color(rgb:0x07050C)]),startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
                light(0.98,-0.05,0.62,look.pair[0],0.50)
                light(0.45,1.12,0.52,look.pair[1],0.26)
                light(0.0,0.35,0.42,look.sky[1],0.60)
                return
            }
            var random = Seeded(state:11)
            let stage = Stage(w:w,h:h), horizon = stage.horizon, r = stage.r, sun = stage.sun
            context.fill(all,with:.linearGradient(Gradient(colors:look.sky),startPoint:.zero,endPoint:CGPoint(x:0,y:horizon)))
            for _ in 0..<look.stars {
                let p = CGPoint(x:random.next()*w,y:random.next()*horizon*0.62), d = 0.8+random.next()*1.6
                context.fill(Path(ellipseIn:CGRect(x:p.x,y:p.y,width:d,height:d)),with:.color(.white.opacity(0.25+0.6*Double(random.next()))))
            }
            CoolSun.draw(&context,r/34,CGPoint(x:sun.x-50*r/34,y:sun.y-50*r/34),look)
            // The city stands lower in front of the sun, so that its face stays free.
            var x:CGFloat = -12
            while x < w {
                let width = 22+random.next()*44, away = min(1,abs(x+width/2-sun.x)/(r*1.5))
                let height = h*(0.018+0.115*random.next()*away)+8
                context.fill(Path(CGRect(x:x,y:horizon-height,width:width+0.5,height:height+1)),with:.color(look.city))
                var wy = horizon-height+7
                while wy < horizon-6 {
                    var wx = x+5
                    while wx < x+width-6 {
                        if random.next() > 0.66 { context.fill(Path(CGRect(x:wx,y:wy,width:2.4,height:3.2)),with:.color((random.next() > 0.5 ? look.pair[1]:look.go).opacity(0.75))) }
                        wx += 6.5
                    }
                    wy += 8.5
                }
                x += width
            }
            Waterfront.draw(&context,stage,look)
            let shore = horizon+stage.road
            context.fill(Path(CGRect(x:0,y:shore,width:w,height:h-shore)),with:.linearGradient(Gradient(colors:look.water),startPoint:CGPoint(x:0,y:horizon),endPoint:CGPoint(x:0,y:h*0.92)))
            for i in 0..<40 {
                let t = CGFloat(i)/40, y = shore+5+t*t*h*0.32, width = r*(0.35+1.5*random.next())*(1-t*0.35)
                context.fill(Path(roundedRect:CGRect(x:sun.x-width/2+(random.next()-0.5)*r*0.7,y:y,width:width,height:1.6+3*t),cornerRadius:2),with:.color(look.sun[1].opacity(0.62*Double(1-t))))
            }
            context.fill(all,with:.linearGradient(Gradient(colors:[.black.opacity(0.66),.black.opacity(0.30),.black.opacity(0)]),startPoint:CGPoint(x:w*0.05,y:0),endPoint:CGPoint(x:w*0.64,y:0)))
            context.fill(all,with:.linearGradient(Gradient(colors:[.black.opacity(0),.black.opacity(0.55)]),startPoint:CGPoint(x:0,y:h*0.55),endPoint:CGPoint(x:0,y:h)))
        }.accessibilityHidden(true)
    }
}

/// The palms in front of everything that moves.
struct Palms: View {
    var look: Look
    var body: some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            Scenery.palm(&context,CGPoint(x:w*0.988,y:h*1.04),h*0.94,-0.055,h*0.56,look.city)
            Scenery.palm(&context,CGPoint(x:w*0.952,y:h*1.04),h*0.72,0.03,h*0.36,look.city)
        }.accessibilityHidden(true)
    }
}

/// The sign of a page, beside its title.
struct PageMark: View {
    let title:String
    var body: some View {
        let shape = RoundedRectangle(cornerRadius:18,style:.continuous)
        Image(systemName:Page.allCases.first { $0.rawValue == title }?.icon ?? "sparkles").font(.system(size:24,weight:.bold)).foregroundStyle(Look.now.ink)
            .frame(width:58,height:58).background(shape.fill(Look.now.blend).shadow(color:Look.now.pair[0].opacity(0.55),radius:16,y:4)).accessibilityHidden(true)
    }
}
