// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The city behind the waterfront as a bird sees it: blocks of houses between lit streets, all the way to the horizon.
/// `x` goes along the shore, `z` away from it (1 is the edge of the road), `up` is height.
struct BirdView {
    let stage: Stage
    var horizon: CGFloat { max(96,stage.h*0.15) }
    var f: CGFloat { 500*stage.w/1200 }
    /// How far the streets lie from each other, and where the rows of houses begin.
    static let step: CGFloat = 0.46
    static let rows: [CGFloat] = [1.07,1.40,1.82,2.34,3.02,3.92,5.15,6.9,9.4,13]
    func at(_ x: CGFloat,_ up: CGFloat,_ z: CGFloat) -> CGPoint { CGPoint(x:stage.w*0.62+f*x/z,y:horizon+((stage.horizon-horizon)-f*up)/z) }
    /// The streets that can be seen at this distance.
    func streets(_ z: CGFloat) -> ClosedRange<Int> { Int((-stage.w*0.62*z/f/Self.step).rounded(.down))-1...Int((stage.w*0.38*z/f/Self.step).rounded(.up))+1 }
    static func mix(_ a: UInt32,_ b: UInt32,_ t: CGFloat) -> Color {
        func part(_ shift: UInt32) -> Double { let x = Double((a>>shift)&255), y = Double((b>>shift)&255); return (x+(y-x)*Double(max(0,min(1,t))))/255 }
        return Color(.sRGB,red:part(16),green:part(8),blue:part(0),opacity:1)
    }
    static func quad(_ points: [CGPoint]) -> Path { var path = Path(); path.addLines(points); path.closeSubpath(); return path }

    /// The ground with its streets. The traffic on them is drawn over it, and the houses over the traffic.
    func ground(_ context: inout GraphicsContext,_ look: Look) {
        let w = stage.w, base = stage.horizon
        context.fill(Path(CGRect(x:0,y:horizon,width:w,height:base-horizon+2)),with:.linearGradient(Gradient(colors:[Self.mix(look.haze,0x000000,0.10),Self.mix(look.haze,0x0B0B11,0.66),Color(rgb:0x101017)]),startPoint:CGPoint(x:0,y:horizon),endPoint:CGPoint(x:0,y:base)))
        for j in streets(13) {
            let x = CGFloat(j)*Self.step
            for (half,strength) in [(CGFloat(0.050),0.20),(0.026,0.30),(0.008,0.50)] {
                context.fill(Self.quad([at(x-half,0,1),at(x+half,0,1),at(x+half,0,14),at(x-half,0,14)]),with:.linearGradient(Gradient(colors:[look.pair[1].opacity(strength*0.55),look.pair[0].opacity(strength)]),startPoint:CGPoint(x:0,y:base),endPoint:CGPoint(x:0,y:horizon)))
            }
        }
        for z in Self.rows {
            let near = at(0,0,z-0.05).y, far = at(0,0,z+0.02).y
            context.fill(Path(CGRect(x:0,y:far,width:w,height:max(0.7,near-far))),with:.linearGradient(Gradient(colors:[look.pair[1].opacity(0.10),look.pair[1].opacity(0.34),look.pair[1].opacity(0.22)]),startPoint:.zero,endPoint:CGPoint(x:w,y:0)))
        }
    }
    /// The houses, the furthest first.
    func houses(_ context: inout GraphicsContext,_ look: Look) {
        var random = Seeded(state:29)
        for (n,z) in Self.rows.dropLast().enumerated().reversed() {
            let next = Self.rows[n+1], every = n > 5 ? 2:1, fade = min(0.86,(z-1)/8.5)
            let deep = (next-z)*0.80
            for j in streets(z) where j%every == 0 {
                let from = CGFloat(j)*Self.step+0.062, room = Self.step*CGFloat(every)-0.124, lots = n < 2 ? 3:n < 5 ? 3:2
                var x = from
                for lot in 0..<lots {
                    let wide = room/CGFloat(lots), gap = wide*0.07, tall = random.next(), tower = random.next()
                    // Towers stand in two groups, as in a real city; near the shore the houses stay low.
                    let place = (x/z+0.52)*(x/z+0.52)*9, second = (x/z-0.60)*(x/z-0.60)*16
                    let up = (0.05+0.13*tall)*(n == 0 ? 0.7:1)+(tower > 0.52 ? CGFloat(min(1.5,z*0.20))*0.34*max(exp(-place),0.85*exp(-second))*(0.4+tall):0)
                    house(&context,look,x+gap,wide-2*gap,z,deep*(lot%2 == 0 ? 1:0.86),up,fade,&random)
                    x += wide
                }
            }
        }
        // The air between: the further, the more of the city's own light.
        context.fill(Path(CGRect(x:0,y:horizon-46,width:stage.w,height:stage.horizon-horizon)),
                     with:.linearGradient(Gradient(stops:[.init(color:look.pair[0].opacity(0),location:0),.init(color:look.pair[0].opacity(0.24*look.wash),location:0.20),.init(color:look.pair[0].opacity(0.08*look.wash),location:0.52),.init(color:look.pair[0].opacity(0),location:1)]),
                                          startPoint:CGPoint(x:0,y:horizon-46),endPoint:CGPoint(x:0,y:stage.horizon-46)))
    }
    private func house(_ context: inout GraphicsContext,_ look: Look,_ x: CGFloat,_ wide: CGFloat,_ z: CGFloat,_ deep: CGFloat,_ up: CGFloat,_ fade: CGFloat,_ random: inout Seeded) {
        let a = at(x,0,z), b = at(x+wide,0,z)
        guard b.x > -40, a.x < stage.w+40 else { return }
        let c = at(x,up,z), d = at(x+wide,up,z), e = at(x,up,z+deep), g = at(x+wide,up,z+deep)
        let tone = 0.75+0.5*random.next(), haze = look.haze
        // Seen from the middle, the houses on the left show their right wall, and the other way round.
        let middle = x+wide/2
        if middle < 0 { context.fill(Self.quad([b,d,g,at(x+wide,0,z+deep)]),with:.color(Self.mix(look.stone.2,haze,fade))) }
        else { context.fill(Self.quad([a,c,e,at(x,0,z+deep)]),with:.color(Self.mix(look.stone.2,haze,fade))) }
        context.fill(Self.quad([a,b,d,c]),with:.linearGradient(Gradient(colors:[Self.mix(look.stone.1,haze,fade*0.92),Self.mix(look.stone.2,haze,fade*0.70)]),startPoint:c,endPoint:a))
        context.fill(Self.quad([c,d,g,e]),with:.color(Self.mix(look.stone.0,haze,fade*0.80).opacity(0.82+0.18*Double(tone))))
        let size = f/z
        if size > 118 {
            // Lit rooms.
            let step = max(4.6,size*0.0125), rows = Int((a.y-c.y-3)/(step*1.12)), columns = Int((b.x-a.x-3)/step)
            if rows > 0, columns > 0 {
                for row in 0..<min(rows,34) {
                    for column in 0..<columns {
                        let chance = random.next()
                        guard chance > 0.70 else { continue }
                        let color = chance > 0.93 ? look.go:chance > 0.80 ? look.pair[1]:Color(rgb:0xFFF0F7)
                        context.fill(Path(CGRect(x:a.x+2.4+CGFloat(column)*step,y:c.y+3+CGFloat(row)*step*1.12,width:step*0.52,height:step*0.50)),with:.color(color.opacity(0.30+0.55*Double(1-fade))))
                    }
                }
            }
        } else if random.next() > 0.45 {
            for _ in 0..<3 { context.fill(Path(CGRect(x:a.x+random.next()*(b.x-a.x),y:c.y+random.next()*max(1,a.y-c.y),width:1.3,height:1.3)),with:.color(look.pair[1].opacity(0.62))) }
        }
        let sign = random.next()
        if sign > 0.74 {
            // A line of neon around the roof.
            for (width,strength) in [(CGFloat(4.5),0.16),(1.1,0.92)] { context.stroke(Self.quad([c,d,g,e]),with:.color((sign > 0.90 ? look.pair[1]:look.pair[0]).opacity(strength*Double(1-fade*0.7))),style:StrokeStyle(lineWidth:width*min(1,size/260+0.4),lineJoin:.round)) }
        } else if sign < 0.13, size > 170 {
            // A pool on the roof.
            let pool = Self.quad([at(x+wide*0.25,up,z+deep*0.25),at(x+wide*0.75,up,z+deep*0.25),at(x+wide*0.75,up,z+deep*0.7),at(x+wide*0.25,up,z+deep*0.7)])
            context.fill(pool,with:.color(look.go.opacity(0.80)))
            glow(&context,CGPoint(x:(c.x+g.x)/2,y:(c.y+g.y)/2),size*0.06,look.go,0.40)
        }
        if up > 0.34 { glow(&context,CGPoint(x:(c.x+d.x)/2,y:c.y-1),5,look.pair[0],0.95) }
    }
    /// The traffic in the streets behind the shore: white lights come, coloured ones go.
    func traffic(_ context: inout GraphicsContext,_ look: Look,_ time: Double) {
        func light(_ p: CGPoint,_ size: CGFloat,_ coming: Bool) {
            guard p.x > -4, p.x < stage.w+4 else { return }
            let color = coming ? Color(rgb:0xFFF4F9):look.pair[0]
            context.fill(Path(ellipseIn:CGRect(x:p.x-size*1.9,y:p.y-size*1.4,width:size*3.8,height:size*2.8)),with:.color(color.opacity(0.24)))
            context.fill(Path(ellipseIn:CGRect(x:p.x-size*0.7,y:p.y-size*0.6,width:size*1.4,height:size*1.2)),with:.color(color.opacity(0.95)))
        }
        for j in streets(4) {
            for i in 0..<18 {
                let coming = i%2 == 0, seed = Double((j*37+i*61)&255)/255
                let way = CGFloat((time*(0.030+0.012*seed)+seed*3+Double(i)/18).truncatingRemainder(dividingBy:1)), z = 1.03+(coming ? 1-way:way)*7.2
                light(at(CGFloat(j)*Self.step+(coming ? -0.022:0.022),0.005,z),max(0.9,3.9/z),coming)
            }
        }
        for (n,z) in Self.rows.enumerated() where n < 7 {
            let span = stage.w*z/f+1
            for i in 0..<(10+5*n) {
                let right = i%2 == 0, seed = CGFloat((n*53+i*29)&255)/255
                let way = CGFloat(time*0.05)*(0.8+0.5*seed)+seed*7, x = (way.truncatingRemainder(dividingBy:1))*span-span*0.62
                light(at(right ? x:-x-span*0.24,0.005,z-(right ? 0.034:0.002)*sqrt(z)),max(0.7,2.7/z),!right)
            }
        }
    }
}

/// The traffic behind the first row, with the clock of the street.
struct Avenues: View {
    var look: Look
    var time: Double
    var body: some View { Canvas { context,size in BirdView(stage:Stage(w:size.width,h:size.height)).traffic(&context,look,time) }.accessibilityHidden(true) }
}

/// Everything that stands between the streets behind and the road in front.
struct Houses: View {
    var look: Look
    var body: some View {
        Canvas { context,size in
            let stage = Stage(w:size.width,h:size.height)
            BirdView(stage:stage).houses(&context,look)
            Waterfront.draw(&context,stage,look)
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.linearGradient(Gradient(colors:[.black.opacity(0.62),.black.opacity(0.30),.black.opacity(0)]),startPoint:CGPoint(x:size.width*0.04,y:0),endPoint:CGPoint(x:size.width*0.56,y:0)))
        }.accessibilityHidden(true)
    }
}
