// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The app's own looks. Six Stars is the first: dark ink, and one colour that glows. The others are places and hours in the south.
/// All of it is drawn by the code below.
enum Look: String, CaseIterable, Identifiable {
    case stars = "Six Stars", sunset = "Ocean Sunset", midnight = "Neon Midnight", keys = "Coral Keys", swamp = "Swamp Morning"
    static let key = "look"
    /// Whether the looks take turns by themselves, and how long each stays.
    static let turns = "looksChange"
    static let stay = 45.0
    var next: Look { let all = Self.allCases; return all[(all.firstIndex(of:self)!+1)%all.count] }
    static var now: Look {
        let name = ProcessInfo.processInfo.environment["SILVEX_LOOK"] ?? UserDefaults.standard.string(forKey:key) ?? ""
        return Look(rawValue:name) ?? .stars
    }
    var id: String { rawValue }
    private func pick<T>(_ s:T,_ a:T,_ b:T,_ c:T,_ d:T) -> T {
        switch self {
        case .stars: return s
        case .sunset: return a
        case .midnight: return b
        case .keys: return c
        case .swamp: return d
        }
    }
    private func tones(_ s:[UInt32],_ a:[UInt32],_ b:[UInt32],_ c:[UInt32],_ d:[UInt32]) -> [Color] { pick(s,a,b,c,d).map { Color(rgb:$0) } }
    var symbol: String { pick("star.fill","sun.horizon.fill","moon.stars.fill","water.waves","leaf.fill") }
    var sky: [Color] { tones([0x000000,0x040406,0x0A0A0E,0x15151B],[0x140A33,0x4A1A78,0xC72E86,0xFF7A4D],[0x04030D,0x0C0A2E,0x2B1266,0x7A2AA0],[0x04263F,0x0A5E80,0x2FB9B4,0xFFD59A],[0x05150F,0x0F3D2C,0x4C8A4E,0xE6DC7A]) }
    var sun: [Color] { tones([0xFFF6FB,0xFFA9D6,0xFF2F92],[0xFFE96B,0xFF8A4C,0xFF2E7E],[0xE8FBFF,0x8FB6FF,0x7A4DFF],[0xFFF6C2,0xFFC061,0xFF7E5F],[0xFBFFB0,0xD9E85A,0x7CC64B]) }
    var water: [Color] { tones([0x0C0C10,0x000000],[0x7A1F66,0x0E0619],[0x2A1160,0x04030D],[0x0B7C86,0x03202E],[0x1B5A3A,0x03110C]) }
    var city: Color { tones([0x111119],[0x150827],[0x07051C],[0x052B3D],[0x061D14])[0] }
    /// The walls of the hotels, top and bottom.
    var wall: [Color] { tones([0x34343F,0x15151C],[0x3A2358,0x170C28],[0x3A2358,0x170C28],[0x3A2358,0x170C28],[0x3A2358,0x170C28]) }
    /// The two colours of everything that is chosen, filled or pressed, and what is written on them.
    var pair: [Color] { tones([0xFF2F92,0xFF86C6],[0xFF3D8B,0xFF9142],[0x9B5CFF,0x2FD6FF],[0x12C9B7,0x3F9BFF],[0x2FCB74,0xB9E04A]) }
    /// The same two colours for the counter in the game.
    var numbers: String { pick("FF2F92 FF86C6","FF3D8B FF9142","9B5CFF 2FD6FF","12C9B7 3F9BFF","2FCB74 B9E04A") }
    var ink: Color { pick(Color.white,Color.white,Color.white,Color(rgb:0x03202E),Color(rgb:0x04160D)) }
    var go: Color { tones([0xFFC4E2],[0x3DF5B0],[0x3DF5D8],[0x9BFFD9],[0xC6F56A])[0] }
    /// The two lamps of a police car.
    var lamps: [Color] { tones([0xFF2F92,0xDDD8FF],[0xFF2338,0x2F6BFF],[0xFF2338,0x2F6BFF],[0xFF2338,0x2F6BFF],[0xFF2338,0x2F6BFF]) }
    /// The traffic.
    var paints: [Color] { tones([0x6D6D80,0xC9C9D8,0x4A4A5C,0x8E8EA3,0x34343F],[0x2FB9C8,0xD9D3E6,0xE8A33A,0x7A56D8,0x4C5570],[0x2FB9C8,0xD9D3E6,0xE8A33A,0x7A56D8,0x4C5570],[0x2FB9C8,0xD9D3E6,0xE8A33A,0x7A56D8,0x4C5570],[0x2FB9C8,0xD9D3E6,0xE8A33A,0x7A56D8,0x4C5570]) }
    /// The air far away, and the houses: roofs, walls that face us, walls that do not.
    var haze: UInt32 { pick(0x17171E,0x7A2C6E,0x35206B,0x1C6E80,0x3E6B45) }
    var stone: (UInt32,UInt32,UInt32) { pick((0x33333D,0x22222A,0x0E0E13),(0x4B2E66,0x35204F,0x1B0F2E),(0x2C2A63,0x1E1C49,0x0E0D28),(0x1F5C6E,0x164555,0x0A2733),(0x2D5A41,0x1F4531,0x0D241A)) }
    /// The neon as numbers, for what is mixed with it.
    var tint: (Double,Double,Double) { pick((1,0.45,0.72),(1,0.52,0.56),(0.68,0.58,1),(0.42,0.90,0.90),(0.56,0.92,0.55)) }
    /// How much of the neon lies in the air. Little of it on black, or the black turns dark red.
    var wash: Double { pick(0.22,0.70,0.70,0.70,0.70) }
    var dots: Int { pick(60,46,140,0,14) }
    var blend: LinearGradient { LinearGradient(colors:pair,startPoint:.topLeading,endPoint:.bottomTrailing) }
}

struct Seeded {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) % 10_000)/10_000
    }
}

/// Our star: five points, plain white, straight edges, a thick black rim, and neon light around that. It is a path, so it is as sharp on a 4K screen as in
/// the menu bar.
enum NeonStar {
    static func path(_ c: CGPoint,_ r: CGFloat,round: CGFloat = 0.012) -> Path {
        let points = (0..<10).map { i -> CGPoint in
            let a = CGFloat(i)*CGFloat.pi/5-CGFloat.pi/2, reach = i%2 == 0 ? r:r*0.382
            return CGPoint(x:c.x+reach*cos(a),y:c.y+reach*sin(a))
        }
        var path = Path()
        path.move(to:CGPoint(x:(points[9].x+points[0].x)/2,y:(points[9].y+points[0].y)/2))
        for i in 0..<10 { path.addArc(tangent1End:points[i],tangent2End:points[(i+1)%10],radius:i%2 == 0 ? r*round:0) }
        path.closeSubpath()
        return path
    }
    /// `power` 0 is a dark star, 1 burns with full light. `haze`: how far its light reaches, in radii.
    static func draw(_ context: inout GraphicsContext,_ c: CGPoint,_ r: CGFloat,_ power: Double,_ look: Look,haze: CGFloat = 0) {
        let star = path(c,r)
        let rim = StrokeStyle(lineWidth:r*0.24,lineJoin:.miter,miterLimit:8)
        guard power > 0 else {
            context.stroke(star,with:.color(.black),style:rim)
            context.fill(star,with:.color(Color(rgb:0x3C3B4A)))
            return
        }
        if haze > 0 {
            context.fill(Path(ellipseIn:CGRect(x:c.x-r*haze,y:c.y-r*haze,width:2*r*haze,height:2*r*haze)),
                         with:.radialGradient(Gradient(colors:[look.pair[0].opacity(0.26*power),look.pair[0].opacity(0.05*power),look.pair[0].opacity(0)]),center:c,startRadius:r*0.25,endRadius:r*haze))
        }
        for (blur,grown,strength) in [(CGFloat(0.26),CGFloat(1.40),0.80),(0.12,1.40,1),(0.04,1.37,1)] {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius:r*blur))
                layer.fill(path(c,r*grown),with:.color(look.pair[0].opacity(strength*power)))
            }
        }
        context.stroke(star,with:.color(.black),style:rim)
        context.fill(star,with:.color(Color(rgb:0x3C3B4A)))
        context.fill(star,with:.linearGradient(Gradient(colors:[Color.white.opacity(power),Color(rgb:0xF7F2FA).opacity(power)]),startPoint:CGPoint(x:c.x,y:c.y-r),endPoint:CGPoint(x:c.x,y:c.y+r)))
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
                context.fill(all,with:.linearGradient(Gradient(colors:[look.sky[0],Color(rgb:0x020204)]),startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
                light(0.98,-0.05,0.62,look.pair[0],0.50*look.wash)
                light(0.45,1.12,0.52,look.pair[1],0.26*look.wash)
                light(0.0,0.35,0.42,look.sky[1],0.60*look.wash)
                return
            }
            var random = Seeded(state:11)
            let stage = Stage(w:w,h:h), horizon = stage.horizon
            context.fill(all,with:.linearGradient(Gradient(colors:look.sky),startPoint:.zero,endPoint:CGPoint(x:0,y:BirdView(stage:stage).horizon+30)))
            for _ in 0..<look.dots {
                let p = CGPoint(x:random.next()*w,y:random.next()*BirdView(stage:stage).horizon), d = 0.8+random.next()*1.6
                context.fill(Path(ellipseIn:CGRect(x:p.x,y:p.y,width:d,height:d)),with:.color(.white.opacity(0.25+0.6*Double(random.next()))))
            }
            light(0.90,0.05,0.30,look.pair[0],0.34*look.wash)
            light(0.60,0.18,0.42,look.pair[0],0.16*look.wash)
            light(0.30,0.16,0.40,look.pair[1],0.10*look.wash)
            let bird = BirdView(stage:stage)
            bird.ground(&context,look)
            let shore = horizon+stage.road
            context.fill(Path(CGRect(x:0,y:shore,width:w,height:h-shore)),with:.linearGradient(Gradient(colors:look.water),startPoint:CGPoint(x:0,y:horizon),endPoint:CGPoint(x:0,y:h*0.92)))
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
