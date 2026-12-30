// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Where things stand in the scene. The page is laid out from its bottom edge, so the road is measured from there as well.
struct Stage {
    let w: CGFloat, h: CGFloat
    var road: CGFloat { 28 }
    var horizon: CGFloat { max(h*0.40,h-392) }
    /// The hotels at the waterfront: left edge, width, height, which colour of the look, sign, and whether it stands upright.
    static let houses:[(x:CGFloat,w:CGFloat,h:CGFloat,tone:Int,sign:String,upright:Bool)] = [
        (0.405,0.078,104,0,"HOTEL",true),(0.488,0.086,70,1,"DINER",false),(0.580,0.066,92,2,"MOTEL",true),(0.651,0.084,52,0,"BAR",false),
        (0.741,0.092,46,1,"ARCADE",false),(0.838,0.076,66,2,"CLUB VI",false),(0.918,0.092,96,0,"HOTEL",true)]
    func tone(_ i:Int,_ look:Look) -> Color { [look.pair[0],look.go,look.pair[1]][i] }
}

func glow(_ context: inout GraphicsContext,_ p: CGPoint,_ r: CGFloat,_ color: Color,_ strength: Double) {
    context.fill(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r)),with:.radialGradient(Gradient(colors:[color.opacity(strength),color.opacity(0)]),center:p,startRadius:0,endRadius:r))
}

/// The waterfront that stands still: hotels with neon trims and lit rooms, the wet road and its lamps.
enum Waterfront {
    static func draw(_ context: inout GraphicsContext,_ stage: Stage,_ look: Look) {
        let base = stage.horizon
        for (n,house) in Stage.houses.enumerated() {
            let x = house.x*stage.w, width = house.w*stage.w, top = base-house.h, tone = stage.tone(house.tone,look), trim = stage.tone((house.tone+1)%3,look)
            let body = CGRect(x:x,y:top,width:width,height:house.h)
            let crown = CGRect(x:x+width*0.28,y:top-9,width:width*0.44,height:9.5), tip = CGRect(x:x+width*0.40,y:top-15,width:width*0.20,height:6.5)
            for part in [body,crown,tip] {
                context.fill(Path(part),with:.linearGradient(Gradient(colors:look.wall),startPoint:CGPoint(x:x,y:top-15),endPoint:CGPoint(x:x,y:base)))
                context.fill(Path(part),with:.color(look.city.opacity(0.35)))
            }
            // Light of its own sign on the wall.
            glow(&context,CGPoint(x:body.midX,y:top+6),width*0.62,tone,0.30)
            func tube(_ points:[CGPoint],_ color:Color) {
                var line = Path()
                line.addLines(points)
                for (width,strength) in [(CGFloat(7),0.13),(4,0.24),(1.5,1)] { context.stroke(line,with:.color(color.opacity(strength)),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round)) }
            }
            tube([CGPoint(x:x,y:top),CGPoint(x:crown.minX,y:top),CGPoint(x:crown.minX,y:crown.minY),CGPoint(x:tip.minX,y:crown.minY),CGPoint(x:tip.minX,y:tip.minY),
                  CGPoint(x:tip.maxX,y:tip.minY),CGPoint(x:tip.maxX,y:crown.minY),CGPoint(x:crown.maxX,y:crown.minY),CGPoint(x:crown.maxX,y:top),CGPoint(x:body.maxX,y:top)],trim)
            tube([CGPoint(x:x+3,y:base-17),CGPoint(x:body.maxX-3,y:base-17)],tone)
            let signs = house.upright ? body.midX-9...body.midX+9 : -1 ... -1
            var y = top+(house.upright ? 9:24), row = 0
            while y < base-24 {
                var wx = x+6, column = 0
                while wx < body.maxX-11 {
                    let hash = (n*37+row*17+column*53)%10
                    if !(signs.lowerBound < wx+8 && wx < signs.upperBound) {
                        let lit = hash < (look == .stars ? 4:6), color = hash < 3 ? (look == .stars ? Color(rgb:0xFFE3F1):Color(rgb:0xFFD48A)):hash < 5 ? Color(rgb:look == .stars ? 0xFF9ACD:0xFFB3C9):look.go
                        context.fill(Path(roundedRect:CGRect(x:wx,y:y,width:8,height:6),cornerRadius:1),with:.color(lit ? color.opacity(0.86):Color(rgb:0x0E0718)))
                    }
                    wx += 12.5; column += 1
                }
                y += 11.5; row += 1
            }
            // The entrance under its canopy.
            let door = CGRect(x:body.midX-8,y:base-13,width:16,height:13)
            context.fill(Path(door),with:.color(Color(rgb:0xFFE3AE).opacity(0.92)))
            context.fill(Path(CGRect(x:door.midX-0.6,y:door.minY,width:1.2,height:13)),with:.color(Color(rgb:0x6B3A1E)))
            glow(&context,CGPoint(x:door.midX,y:base),26,Color(rgb:0xFFD48A),0.38)
        }
        let deck = CGRect(x:0,y:base,width:stage.w,height:stage.road)
        context.fill(Path(deck),with:.linearGradient(Gradient(colors:[Color(rgb:0x2A2138),Color(rgb:0x0D0914)]),startPoint:CGPoint(x:0,y:base),endPoint:CGPoint(x:0,y:base+stage.road)))
        // The wet road gives the neon back.
        for house in Stage.houses {
            let x = (house.x+house.w/2)*stage.w
            context.fill(Path(CGRect(x:x-house.w*stage.w*0.42,y:base,width:house.w*stage.w*0.84,height:stage.road)),
                         with:.linearGradient(Gradient(colors:[stage.tone(house.tone,look).opacity(0.34),stage.tone(house.tone,look).opacity(0.05)]),startPoint:CGPoint(x:x,y:base),endPoint:CGPoint(x:x,y:base+stage.road)))
        }
        context.fill(Path(CGRect(x:0,y:base,width:stage.w,height:1.2)),with:.color(.white.opacity(0.20)))
        var dash:CGFloat = 0
        while dash < stage.w { context.fill(Path(CGRect(x:dash,y:base+stage.road*0.52,width:16,height:1.1)),with:.color(Color(rgb:0xFFE7A8).opacity(0.42))); dash += 38 }
        context.fill(Path(CGRect(x:0,y:base+stage.road-2.2,width:stage.w,height:2.2)),with:.color(Color(rgb:0x4A3D60)))
        context.fill(Path(CGRect(x:0,y:base+stage.road,width:stage.w,height:15)),with:.linearGradient(Gradient(colors:[BirdView.mix(look.haze,0x8A7F92,0.42),BirdView.mix(look.haze,0x0A0A10,0.62)]),startPoint:CGPoint(x:0,y:base+stage.road),endPoint:CGPoint(x:0,y:base+stage.road+15)))
        context.fill(Path(CGRect(x:0,y:base+stage.road+14,width:stage.w,height:1.2)),with:.color(.white.opacity(0.26)))
        var lamp = stage.w*0.37
        while lamp < stage.w {
            context.fill(Path(CGRect(x:lamp,y:base-31,width:1.4,height:32)),with:.color(Color(rgb:0x0B0612)))
            context.fill(Path(CGRect(x:lamp-6,y:base-32,width:13,height:1.6)),with:.color(Color(rgb:0x0B0612)))
            glow(&context,CGPoint(x:lamp-4,y:base-30),11,Color(rgb:0xFFE9BE),0.55)
            lamp += 118
        }
    }
}

/// What moves: traffic, a chase with flashing lights, a helicopter with a searchlight, neon signs. A picture of one moment.
struct Street: View {
    var look: Look
    var time: Double
    private enum Kind { case sedan, sport, van, police }
    /// Which of the two lamps of a police car is lit: two short flashes of one, then two of the other.
    private static func flash(_ time: Double) -> (red:Double,blue:Double) {
        switch Int(time*10)%8 {
        case 0,2: return (1,0.08)
        case 4,6: return (0.08,1)
        default: return (0.10,0.10)
        }
    }
    private static let red = Color(rgb:0xFF2338)
    private static func car(_ context: GraphicsContext,_ foot: CGPoint,_ s: CGFloat,left: Bool,_ kind: Kind,_ paint: Color,_ time: Double,speed: Double,_ look: Look) {
        var c = context
        c.translateBy(x:foot.x,y:foot.y)
        c.scaleBy(x:left ? -s:s,y:s)
        func p(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
        func shape(_ points:[(CGFloat,CGFloat)]) -> Path { var path = Path(); path.addLines(points.map { p($0.0,$0.1) }); path.closeSubpath(); return path }
        c.fill(Path(ellipseIn:CGRect(x:-54,y:-3,width:108,height:7)),with:.color(.black.opacity(0.60)))
        c.fill(shape([(48,-14),(150,-25),(150,3),(48,-8)]),with:.linearGradient(Gradient(colors:[Color(rgb:0xFFF3CC).opacity(0.50),Color(rgb:0xFFF3CC).opacity(0)]),startPoint:p(48,0),endPoint:p(150,0)))
        if kind == .sport { glow(&c,p(0,0),62,paint,0.42) }
        let body:Path, glass:Path
        switch kind {
        case .sport:
            body = shape([(-49,-6),(-50,-14),(-45,-17.5),(-24,-19),(-8,-26),(9,-25.6),(29,-16),(47,-12.5),(50,-8),(48.5,-4.5),(-48,-4.5)])
            glass = shape([(-17,-19),(-6,-24.2),(8,-24),(23,-16.6)])
        case .van:
            body = shape([(-49,-6),(-49,-34),(-46,-36),(17,-36),(33,-23),(47,-20),(50,-15),(49.5,-6)])
            glass = shape([(6,-23),(6,-32.5),(16,-32.5),(28,-23)])
        default:
            body = shape([(-49,-6),(-50,-15),(-47,-19.5),(-29,-21),(-18,-30),(11,-30.4),(26,-21),(45,-18),(50,-13),(49,-6)])
            glass = shape([(-25,-21),(-16,-28.2),(10,-28.5),(21.5,-21)])
        }
        c.fill(body,with:.color(paint))
        c.fill(body,with:.linearGradient(Gradient(colors:[.white.opacity(0.28),.white.opacity(0),.black.opacity(0.55)]),startPoint:p(0,-30),endPoint:p(0,-4)))
        c.stroke(body,with:.color(.black.opacity(0.55)),lineWidth:1)
        if kind == .police {
            c.fill(shape([(-19,-20.5),(14,-20.8),(14,-7),(-19,-7)]),with:.color(Color(rgb:0xF2F4FA)))
            c.draw(c.resolve(Text(verbatim:"POLICE").font(.system(size:6.6,weight:.black)).foregroundStyle(Color(rgb:0x15224A))),at:p(-2.5,-13.6))
            c.fill(Path(CGRect(x:47.5,y:-17,width:4,height:12)),with:.color(Color(rgb:0x15151C)))
        }
        c.fill(glass,with:.linearGradient(Gradient(colors:[Color(rgb:0x9FC4FF).opacity(0.85),Color(rgb:0x111A33)]),startPoint:p(0,-29),endPoint:p(0,-19)))
        if kind != .sport && kind != .van { c.fill(Path(CGRect(x:-4,y:-28.5,width:2,height:8)),with:.color(paint)) }
        c.stroke(Path { $0.addLines([p(-47,-16.5),p(46,-14.5)]) },with:.color(.white.opacity(0.30)),lineWidth:0.9)
        for x in [CGFloat(-30),30] {
            c.fill(Path(ellipseIn:CGRect(x:x-8.2,y:-15.4,width:16.4,height:16.4)),with:.color(Color(rgb:0x08070B)))
            c.fill(Path(ellipseIn:CGRect(x:x-4.8,y:-12,width:9.6,height:9.6)),with:.color(Color(rgb:0xB9BECC)))
            var spokes = Path()
            for i in 0..<5 {
                let a = time*speed+Double(i)*2 * .pi/5
                spokes.addLines([p(x,-7.2),p(x+4.4*CGFloat(cos(a)),-7.2+4.4*CGFloat(sin(a)))])
            }
            c.stroke(spokes,with:.color(Color(rgb:0x3A3D49)),lineWidth:1.3)
        }
        glow(&c,p(49,-13.5),11,Color(rgb:0xFFF6DA),0.95)
        glow(&c,p(-49,-14.5),9,look == .stars ? look.pair[0]:red,0.90)
        if kind == .police {
            let on = flash(time), red = look.lamps[0], blue = look.lamps[1]
            c.fill(Path(roundedRect:CGRect(x:-13,y:-34.2,width:10.5,height:4),cornerRadius:1.4),with:.color(red.opacity(0.30+0.70*on.red)))
            c.fill(Path(roundedRect:CGRect(x:-2.5,y:-34.2,width:10.5,height:4),cornerRadius:1.4),with:.color(blue.opacity(0.30+0.70*on.blue)))
            glow(&c,p(-8,-32),74,red,0.62*on.red); glow(&c,p(3,-32),74,blue,0.72*on.blue)
            glow(&c,p(-8,-32),13,.white,0.90*on.red); glow(&c,p(3,-32),13,.white,0.90*on.blue)
        }
    }
    private static func helicopter(_ context: GraphicsContext,_ at: CGPoint,_ s: CGFloat,_ target: CGPoint,_ time: Double) {
        var beam = Path()
        let from = CGPoint(x:at.x+7*s,y:at.y+9*s), dx = target.x-from.x, dy = target.y-from.y, length = max(1,sqrt(dx*dx+dy*dy)), nx = -dy/length, ny = dx/length
        beam.addLines([CGPoint(x:from.x+nx*2,y:from.y+ny*2),CGPoint(x:target.x+nx*36,y:target.y+ny*36),CGPoint(x:target.x-nx*36,y:target.y-ny*36),CGPoint(x:from.x-nx*2,y:from.y-ny*2)])
        beam.closeSubpath()
        context.fill(beam,with:.linearGradient(Gradient(colors:[Color(rgb:0xF4F8FF).opacity(0.52),Color(rgb:0xF4F8FF).opacity(0.05)]),startPoint:from,endPoint:target))
        var c = context
        c.translateBy(x:at.x,y:at.y)
        c.scaleBy(x:s,y:s)
        let dark = Color(rgb:0x0B0714)
        func shape(_ points:[(CGFloat,CGFloat)]) -> Path { var path = Path(); path.addLines(points.map { CGPoint(x:$0.0,y:$0.1) }); path.closeSubpath(); return path }
        c.fill(shape([(-12,-5),(-50,-9),(-50,-6),(-12,4)]),with:.color(dark))
        c.fill(shape([(-52,-19),(-47,-19),(-45,-6),(-52,-5)]),with:.color(dark))
        c.fill(Path(ellipseIn:CGRect(x:-19,y:-10,width:42,height:19)),with:.color(dark))
        c.fill(shape([(6,-8),(16,-6),(22,0),(7,1)]),with:.color(Color(rgb:0x8FB8FF).opacity(0.80)))
        c.stroke(Path { $0.addLines([CGPoint(x:-13,y:13),CGPoint(x:17,y:13)]); $0.addLines([CGPoint(x:-7,y:8),CGPoint(x:-9,y:13)]); $0.addLines([CGPoint(x:10,y:8),CGPoint(x:12,y:13)]) },with:.color(dark),lineWidth:1.8)
        c.fill(Path(CGRect(x:0,y:-15,width:2.6,height:6)),with:.color(dark))
        c.fill(Path(ellipseIn:CGRect(x:-46,y:-16.6,width:95,height:3)),with:.color(dark.opacity(0.42)))
        let blade = 46*abs(CGFloat(cos(time*31)))+4
        c.fill(Path(CGRect(x:1.3-blade,y:-15.8,width:2*blade,height:1.5)),with:.color(dark))
        c.stroke(Path(ellipseIn:CGRect(x:-56,y:-17,width:13,height:13)),with:.color(dark.opacity(0.6)),lineWidth:1.4)
        if Int(time*2)%2 == 0 { glow(&c,CGPoint(x:-49,y:-19),9,red,0.95) }
        glow(&c,CGPoint(x:7,y:9),11,.white,0.95)
    }
    /// Neon now and then fails for a moment. `n` gives every sign its own hour for it.
    private func power(_ n: Int) -> Double {
        let cycle = (time/11+Double(n)*0.37).truncatingRemainder(dividingBy:1)
        guard cycle > 0.88 else { return 1 }
        let noise = sin(floor(time*17)*12.9898+Double(n)*78.233)*43758.5453
        return noise-floor(noise) > 0.45 ? 1:0.16
    }
    private static func neon(_ context: GraphicsContext,_ text: String,_ at: CGPoint,_ size: CGFloat,_ color: Color,_ power: Double) {
        let font = Font.system(size:size,weight:.heavy).width(.expanded)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius:size*0.42))
            layer.opacity = power
            let light = layer.resolve(Text(verbatim:text).font(font).foregroundStyle(color))
            layer.draw(light,at:at); layer.draw(light,at:at)
        }
        var c = context
        c.opacity = 0.25+0.75*power
        c.draw(c.resolve(Text(verbatim:text).font(font).foregroundStyle(color)),at:at)
        c.opacity = 0.80*power
        c.draw(c.resolve(Text(verbatim:text).font(.system(size:size,weight:.regular).width(.expanded)).foregroundStyle(.white)),at:at)
    }
    var body: some View {
        Canvas { context,size in
            let stage = Stage(w:size.width,h:size.height), w = stage.w, base = stage.horizon, s = w/1200
            for (n,house) in Stage.houses.enumerated() {
                let x = (house.x+house.w/2)*w, top = base-house.h, tone = stage.tone(house.tone,look), p = power(n)
                if house.upright {
                    context.fill(Path(roundedRect:CGRect(x:x-8,y:top+4,width:16,height:12.4*CGFloat(house.sign.count)+4),cornerRadius:4),with:.color(Color(rgb:0x0D0618).opacity(0.92)))
                    for (i,letter) in house.sign.enumerated() { Self.neon(context,String(letter),CGPoint(x:x,y:top+12.5+12.4*CGFloat(i)),10.5,tone,p) }
                } else { Self.neon(context,house.sign,CGPoint(x:x,y:top+12),13,tone,p) }
            }
            // The far lane drives to the left, the near one to the right.
            let paints = look.paints, lamps = look.lamps
            func loop(_ speed: Double,_ offset: Double) -> CGFloat { CGFloat((time*speed+offset).truncatingRemainder(dividingBy:Double(w)+260))-130 }
            for i in 0..<4 { Self.car(context,CGPoint(x:w-loop(52,Double(i)*365+40),y:base+11),0.50*s,left:true,i == 2 ? .van:.sedan,paints[i],time,speed:6,look) }
            for i in 0..<3 { Self.car(context,CGPoint(x:loop(74,Double(i)*480+210),y:base+20),0.56*s,left:false,i == 1 ? .sport:.sedan,paints[(i+3)%5],time,speed:8,look) }
            // Every fifteen seconds somebody is in a hurry.
            let hunt = CGFloat(time.truncatingRemainder(dividingBy:15))*300*s-240*s, on = Self.flash(time)
            let police = [hunt-150*s-12*s*CGFloat(sin(time*1.7)),hunt-268*s+10*s*CGFloat(sin(time*1.3))]
            for x in police where x > -120 && x < w+120 {
                let lamp = CGPoint(x:x,y:base+4)
                glow(&context,lamp,190*s,lamps[0],0.30*on.red); glow(&context,lamp,190*s,lamps[1],0.38*on.blue)
                for k in 0..<9 {
                    let width = (64-CGFloat(k)*4+14*CGFloat(sin(time*3+Double(k)*1.9)))*s, y = base+stage.road+20+CGFloat(k)*7
                    context.fill(Path(roundedRect:CGRect(x:x-width/2+5*CGFloat(sin(time*2.2+Double(k))),y:y,width:width,height:2.2),cornerRadius:1),
                                 with:.color((on.red > on.blue ? lamps[0]:lamps[1]).opacity(0.55*max(on.red,on.blue)*(1-Double(k)/9))))
                }
            }
            for x in police where x > -120 && x < w+260 { Self.car(context,CGPoint(x:x,y:base+stage.road-0.5),0.84*s,left:false,.police,Color(rgb:0x14161F),time,speed:26,look) }
            if hunt < w+160 { Self.car(context,CGPoint(x:hunt,y:base+stage.road-0.5+0.6*CGFloat(sin(time*19))),0.84*s,left:false,.sport,look.pair[0],time,speed:28,look) }
            // The light of the six stars on the water.
            let shore = base+stage.road
            for i in 0..<6 {
                let power = StarRow.power(i,time).0, x = StarRow.place(i,w).x
                guard power > 0 else { continue }
                for k in 0..<14 {
                    let width = 34-CGFloat(k)*1.8+7*CGFloat(sin(time*2.4+Double(k)*1.3+Double(i)))
                    context.fill(Path(roundedRect:CGRect(x:x-width/2+4*CGFloat(sin(time*1.6+Double(k)*0.9)),y:shore+21+CGFloat(k*k)*0.55+CGFloat(k)*4.2,width:max(4,width),height:2.4),cornerRadius:1.2),
                                 with:.color((k%3 == 0 ? look.sun[1]:look.pair[0]).opacity(0.46*power*(1-Double(k)/14))))
                }
            }
            let hover = CGPoint(x:w*(0.50+0.07*CGFloat(sin(time*0.23))),y:max(104,size.height*0.30)+6*CGFloat(sin(time*0.9)))
            let chased = hunt > w*0.30 && hunt < w*1.02
            Self.helicopter(context,hover,0.86*s,CGPoint(x:chased ? hunt:hover.x+150*s*CGFloat(sin(time*0.55)),y:base+stage.road*0.7),time)
        }.accessibilityHidden(true)
    }
}

/// Six stars in the upper right corner, in front of everything: one more with every stretch of the chase. When it is over they blink,
/// and go out one after the other.
struct StarRow: View {
    var look: Look
    var time: Double
    static func place(_ i: Int,_ w: CGFloat) -> CGPoint { CGPoint(x:w-42-CGFloat(5-i)*39,y:38) }
    /// How strongly star `i` burns, and how far it has just jumped.
    static func power(_ i: Int,_ time: Double) -> (Double,CGFloat) {
        let clock = time.truncatingRemainder(dividingBy:15), rise = (clock-0.35-Double(i)*0.72)*2.6, fall = (clock-9.6-Double(5-i)*0.34)*2.2
        var power = max(0,min(1,rise))*(1-max(0,min(1,fall)))
        if clock > 6.6 && clock < 9.6 { power *= Int(clock*3.4)%2 == 0 ? 1:0.42 }
        return (power,CGFloat(max(0,1-abs(rise-1)*0.9)))
    }
    var body: some View {
        Canvas { context,size in
            for i in 0..<6 {
                let (power,pop) = Self.power(i,time)
                NeonStar.draw(&context,Self.place(i,size.width),(16+5*pop)*(1+0.018*CGFloat(sin(time*2.1+Double(i)*0.8))),power,look,haze:2.7)
            }
        }.accessibilityHidden(true)
    }
}

/// The whole scene with its own clock. It stands still while a game runs, in the background, and for those who prefer less motion.
struct StreetLife: View {
    var look: Look
    var still: Bool
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.controlActiveState) private var window
    private static let moment = ProcessInfo.processInfo.environment["SILVEX_MOMENT"].flatMap(Double.init)
    @ViewBuilder private func clock<Moving:View>(_ rate: Double,@ViewBuilder _ content: @escaping (Double) -> Moving) -> some View {
        if let moment = Self.moment { content(moment) }
        else { TimelineView(.animation(minimumInterval:1/rate,paused:still || calm || window == .inactive)) { content($0.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:7200)) } }
    }
    var body: some View {
        ZStack {
            Scenery(look:look)
            clock(20) { Avenues(look:look,time:$0) }
            Houses(look:look)
            clock(30) { Street(look:look,time:$0) }
            Palms(look:look)
            clock(30) { StarRow(look:look,time:$0) }
        }
    }
}
