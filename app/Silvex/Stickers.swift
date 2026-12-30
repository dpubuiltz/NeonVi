// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

enum StickerKind: CaseIterable { case pad, bolt, chip, save, puzzle, display, layers, cup, frames, star }

/// The drawing of a sticker. `flat`: all of it in black, which the cut-out rim is made of.
private struct StickerArt: View {
    let kind:StickerKind
    let size:CGFloat
    var flat = false
    private func tone(_ a:UInt32,_ b:UInt32) -> LinearGradient { LinearGradient(colors:flat ? [.black,.black]:[Color(rgb:a),Color(rgb:b)],startPoint:.top,endPoint:.bottom) }
    private func symbol(_ name:String,_ a:UInt32,_ b:UInt32,_ part:CGFloat) -> some View {
        Image(systemName:name).font(.system(size:size*part,weight:.bold)).foregroundStyle(tone(a,b))
    }
    private func word(_ text:String,_ part:CGFloat,_ color:UInt32) -> some View {
        Text(verbatim:text).font(.system(size:size*part,weight:.heavy,design:.rounded)).foregroundStyle(tone(color,color)).lineLimit(1).fixedSize()
    }
    var body:some View {
        let u = size/64
        switch kind {
        case .pad: symbol("gamecontroller.fill",0x9B7BFF,0x5B3BE0,0.78)
        case .bolt: symbol("bolt.fill",0xFFE14D,0xFF9F0A,0.84)
        case .chip:
            ZStack {
                ForEach(0..<4,id:\.self) { i in
                    let at = (CGFloat(i)-1.5)*11*u
                    Capsule().fill(tone(0xE3BE62,0xB98D33)).frame(width:4.5*u,height:60*u).offset(x:at)
                    Capsule().fill(tone(0xD6AE50,0xD6AE50)).frame(width:60*u,height:4.5*u).offset(y:at)
                }
                RoundedRectangle(cornerRadius:9*u,style:.continuous).fill(tone(0x34343A,0x0C0C0E)).frame(width:48*u,height:48*u)
                word("M",0.36,0xFFFFFF)
            }
        case .save:
            ZStack(alignment:.top) {
                RoundedRectangle(cornerRadius:7*u,style:.continuous).fill(tone(0x43C7F4,0x1583D8)).frame(width:54*u,height:54*u)
                RoundedRectangle(cornerRadius:2*u).fill(tone(0xF3F6FA,0xD5DDE7)).frame(width:28*u,height:17*u)
                    .overlay(alignment:.trailing) { RoundedRectangle(cornerRadius:1*u).fill(tone(0x1B5F9C,0x1B5F9C)).frame(width:7*u,height:11*u).padding(.trailing,4*u) }
                RoundedRectangle(cornerRadius:3*u).fill(.white).frame(width:40*u,height:26*u).overlay(word(".svx",0.22,0x1569B0)).offset(y:23*u)
            }
        case .puzzle: symbol("puzzlepiece.extension.fill",0xFF7AB6,0xE0317F,0.80)
        case .display:
            VStack(spacing:0) {
                RoundedRectangle(cornerRadius:6*u,style:.continuous).fill(tone(0x2A2A2E,0x141416)).frame(width:62*u,height:41*u)
                    .overlay(RoundedRectangle(cornerRadius:3*u,style:.continuous).fill(LinearGradient(colors:flat ? [.black]:[Color(rgb:0xFF9A5A),Color(rgb:0xE2568C),Color(rgb:0x5670FF)],startPoint:.topLeading,endPoint:.bottomTrailing)).padding(4*u))
                Rectangle().fill(tone(0x8E8E93,0xC7C7CC)).frame(width:12*u,height:8*u)
                Capsule().fill(tone(0xD1D1D6,0xAEAEB2)).frame(width:28*u,height:4*u)
            }
        case .layers:
            ZStack {
                ForEach(0..<3,id:\.self) { i in
                    RoundedRectangle(cornerRadius:7*u,style:.continuous).fill(i == 0 ? tone(0x0B7A50,0x0B7A50):i == 1 ? tone(0x1BB47A,0x1BB47A):tone(0x7CF2C4,0x3AD99E))
                        .frame(width:38*u,height:38*u).rotationEffect(.degrees(45)).scaleEffect(y:0.56).offset(y:(1-CGFloat(i))*13*u)
                }
            }.frame(width:58*u,height:58*u)
        case .cup: symbol("cup.and.saucer.fill",0xFFC36B,0xE07B2B,0.76)
        case .frames:
            HStack(spacing:4*u) {
                ForEach(0..<4,id:\.self) { i in RoundedRectangle(cornerRadius:3*u).fill(i == 0 ? tone(0x5670FF,0x3448E0):tone(0xBAC5FF,0x8B9DFF)).frame(width:11*u,height:36*u) }
            }
        case .star: symbol("star.fill",0xFF7A6B,0xE5322B,0.80)
        }
    }
}

/// Cut out like a real one: the drawing, a black rim that follows its outline, and a short shadow on what it is stuck to.
/// Drawn here, so there is no picture file, and sharp at any size. Decoration only.
struct Sticker: View {
    let kind:StickerKind
    var size:CGFloat = 64
    var turn:Double = 0
    var body:some View {
        let rim = max(2.2,size*0.06)
        ZStack {
            // A black copy at every angle makes the rim.
            ForEach(0..<24,id:\.self) { i in
                let angle = Double(i)/24*2 * .pi
                StickerArt(kind:kind,size:size,flat:true).offset(x:cos(angle)*rim,y:sin(angle)*rim)
            }
            StickerArt(kind:kind,size:size)
        }.compositingGroup().shadow(color:.black.opacity(0.42),radius:rim*0.7,y:rim*0.55)
            .rotationEffect(.degrees(turn))
            .environment(\.layoutDirection,.leftToRight).accessibilityHidden(true)
    }
}

/// The lid of a MacBook, with the mark where the apple would be and stickers around it.
struct StickerLid: View {
    var width:CGFloat = 330
    var body:some View {
        let shape = Cut(corner:26)
        Scenery(look:.now,quiet:false).frame(width:width*1.7,height:width*1.1).scaleEffect(0.62).frame(width:width,height:width*0.56)
            .overlay { Canvas { context,size in NeonStar.draw(&context,CGPoint(x:size.width/2,y:size.height/2),size.height*0.27,1,.now,haze:2) } }
            .clipShape(shape).overlay(shape.strokeBorder(Look.now.blend,lineWidth:2)).shadow(color:Look.now.pair[0].opacity(0.55),radius:14).accessibilityHidden(true)
    }
}

/// The mark on the lid: our star.
struct BrandStrip: View {
    var body:some View {
        Canvas { context,size in NeonStar.draw(&context,CGPoint(x:size.width/2,y:size.height/2+size.height*0.03),min(size.width,size.height)*0.40,1,.now,haze:1.6) }
    }
}
/// A chip with a name on it: which Macs something is made for.
struct ChipSign: View {
    let name:String
    var size:CGFloat = 26
    /// The family of this Mac's own chip, as "M1".
    static var here:String { Hardware.chip.replacingOccurrences(of:"Apple ",with:"").components(separatedBy:" ")[0] }
    var body:some View {
        Canvas { context,box in
            let u = box.width/100
            for i in 0..<5 {
                let p = (23+CGFloat(i)*13.5)*u
                for pin in [CGRect(x:p-3.4*u,y:2*u,width:6.8*u,height:96*u),CGRect(x:2*u,y:p-3.4*u,width:96*u,height:6.8*u)] { context.fill(Path(roundedRect:pin,cornerRadius:2.6*u),with:.color(Color(rgb:0xEBBB52))) }
            }
            let plate = Path(roundedRect:CGRect(x:11*u,y:11*u,width:78*u,height:78*u),cornerRadius:16*u,style:.continuous)
            context.fill(plate,with:.linearGradient(Gradient(colors:[Color(rgb:0x2E2E39),.black]),startPoint:CGPoint(x:20*u,y:10*u),endPoint:CGPoint(x:70*u,y:90*u)))
            context.stroke(plate,with:.color(Look.now.pair[0]),lineWidth:3.4*u)
            context.draw(Text(verbatim:name).font(.system(size:(name.count > 2 ? 25:35)*u,weight:.black)).foregroundStyle(.white),at:CGPoint(x:50*u,y:50*u))
        }.frame(width:size,height:size).accessibilityElement().accessibilityLabel(Text(verbatim:name))
    }
}

/// This Mac and this Silvex, at the top of Setup.
struct MacPanel: View {
    private func fact(_ name:String,_ value:String,own:Bool = false) -> some View {
        HStack(spacing:0) {
            (own ? Text(verbatim:name):Text(tr:name)).foregroundStyle(Color.soft).frame(width:88,alignment:.leading)
            Text(verbatim:value).fontWeight(.medium)
        }.font(.system(size:13)).accessibilityElement(children:.combine)
    }
    var body:some View {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        HStack(spacing:36) {
            VStack(alignment:.leading,spacing:0) {
                Text(verbatim:Hardware.model).font(.system(size:28,weight:.bold)).tracking(-0.6)
                Text(verbatim:"Silvex \(Dashboard.version)").font(.system(size:15,weight:.medium)).foregroundStyle(Color.soft).padding(.top,3).padding(.bottom,20)
                VStack(alignment:.leading,spacing:9) {
                    fact("Chip",Hardware.chip)
                    fact("Memory","\(Hardware.memory) GB")
                    fact("macOS","\(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : ""),own:true)
                }
            }
            Spacer(minLength:0)
            StickerLid(width:350)
        }.padding(.vertical,26).padding(.leading,30).padding(.trailing,26).card(22)
    }
}
