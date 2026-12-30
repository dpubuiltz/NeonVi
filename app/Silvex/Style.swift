// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

typealias LocalState<Value> = SwiftUI.State<Value>

// Black, as the website is, and one kind of button: a round pill. The main action is the white one (`blue` in the code).
/// Our plate: two corners are cut off.
struct Cut: InsettableShape {
    var corner:CGFloat = 14
    var gap:CGFloat = 0
    func inset(by amount:CGFloat) -> Cut { var out = self; out.gap += amount; return out }
    func path(in rect:CGRect) -> Path {
        let r = rect.insetBy(dx:gap,dy:gap), k = max(0,min(corner-gap*0.59,min(r.width,r.height)/2))
        var p = Path()
        p.addLines([CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX-k,y:r.minY),CGPoint(x:r.maxX,y:r.minY+k),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX+k,y:r.maxY),CGPoint(x:r.minX,y:r.maxY-k)])
        p.closeSubpath(); return p
    }
}
/// Our button: it leans forward.
struct Slant: InsettableShape {
    var gap:CGFloat = 0
    func inset(by amount:CGFloat) -> Slant { var out = self; out.gap += amount; return out }
    func path(in rect:CGRect) -> Path {
        let r = rect.insetBy(dx:gap,dy:gap), k = min(r.height*0.30,r.width/3,16)
        var p = Path()
        p.addLines([CGPoint(x:r.minX+k,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX-k,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)])
        p.closeSubpath(); return p
    }
}
extension View {
    /// Letters that lean like the buttons. The system's widest font has no slanted cut.
    func lean(_ height:CGFloat) -> some View { transformEffect(CGAffineTransform(a:1,b:0,c:-0.17,d:1,tx:0.17*height*0.6,ty:0)) }
}
/// Three stripes before a title, brightest last.
struct Stripes: View {
    var height:CGFloat = 38
    var body:some View {
        HStack(spacing:height*0.02) { ForEach(0..<3,id:\.self) { i in Slant().fill(Look.now.blend).opacity([0.28,0.58,1][i]).frame(width:height*0.42,height:height) } }
            .shadow(color:Look.now.pair[0].opacity(0.6),radius:10).accessibilityHidden(true)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb>>16)&255)/255, green: Double((rgb>>8)&255)/255,
                  blue: Double(rgb&255)/255, opacity:1)
    }
    static let ground = Color(rgb:0x000000)
    static var well: Color { Look.now == .stars ? Color(rgb:0x0A0A0D):Color(rgb:0x08070B) }
    static let paper = Color(rgb:0xF5F5F7)
    static let soft = Color(rgb:0xA1A1A8)
    static var signal: Color { Look.now.pair[0] }
    static var accentBlue: Color { Look.now.pair[1] } // signal, light enough for small symbols on black
}

struct GlassFill<S:InsettableShape>: View {
    let shape:S
    var blue = false
    var lit = false
    /// Filled with the colours of the look: the main button, and what is chosen.
    var glow:CGFloat = 0.6
    var body:some View {
        ZStack {
            if blue {
                shape.fill(Look.now.blend).brightness(lit ? 0.08:0).shadow(color:Look.now.pair[0].opacity(glow),radius:18,y:5)
                shape.strokeBorder(.white.opacity(0.35))
            } else {
                shape.fill(Color.black.opacity(0.62)); shape.fill(Look.now.pair[0].opacity(lit ? 0.26:0.07))
                shape.strokeBorder(Look.now.pair[0].opacity(lit ? 1:0.55),lineWidth:1.3)
            }
        }.compositingGroup().shadow(color:.black.opacity(0.35),radius:4,y:2)
    }
}

struct GlassStyle: ButtonStyle {
    enum Size { case regular, large }
    var blue = false
    var size = Size.regular
    var round = false
    var wide = false // as wide as the place it stands in
    func makeBody(configuration:Configuration) -> some View { Face(configuration:configuration,blue:blue,size:size,round:round,wide:wide) }
    private struct Face: View {
        let configuration:Configuration
        let blue:Bool
        let size:Size
        let round:Bool
        let wide:Bool
        @LocalState private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body:some View {
            let height:CGFloat = size == .large ? 56:34
            configuration.label.font(size == .large ? .system(size:17,weight:.heavy).width(.expanded) : .system(size:13,weight:.semibold)).lineLimit(1)
                .foregroundStyle(blue ? Look.now.ink : Color.paper)
                .padding(.horizontal,round ? 0 : size == .large ? 38:19).frame(width:round ? height+8:nil,height:height).frame(maxWidth:wide ? .infinity:nil)
                .background(GlassFill(shape:Slant(),blue:blue,lit:hover && enabled))
                .contentShape(Slant()).fixedSize(horizontal:!wide,vertical:true)
                .opacity(enabled ? 1:0.42).brightness(configuration.isPressed ? -0.12:0)
                .onHover { hover = $0 }
        }
    }
}

struct GlassPicker<Value:Hashable>: View {
    let choices:[(Value,String)]
    @Binding var selected:Value?
    var height:CGFloat = 32
    var width:CGFloat? = nil
    var size:CGFloat = 13
    var hint:(Value) -> String = { _ in "" }
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        HStack(spacing:0) {
            ForEach(choices,id:\.0) { choice in
                let on = selected == choice.0
                Button { selected = choice.0 } label: {
                    Text(tr:choice.1).font(.system(size:size,weight:on ? .heavy:.semibold)).lineLimit(1).foregroundStyle(on ? Color.paper:Color.paper.opacity(0.55))
                        .shadow(color:on ? Look.now.pair[0]:.clear,radius:8)
                        .padding(.horizontal,width == nil ? 14:0).frame(width:width,height:height)
                        .overlay(alignment:.bottom) { if on { Slant().fill(Look.now.blend).frame(height:4).padding(.horizontal,8).shadow(color:Look.now.pair[0],radius:6) } else { Rectangle().fill(.white.opacity(0.13)).frame(height:1).padding(.bottom,1.5) } }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr(hint(choice.0))).accessibilityAddTraits(on ? .isSelected:[])
            }
        }.padding(.vertical,3)
            .fixedSize().opacity(enabled ? 1:0.42)
    }
}

extension GlassPicker {
    init(_ selected:Binding<Value>,_ choices:[(Value,String)],height:CGFloat = 26) {
        self.init(choices:choices,selected:Binding(get:{selected.wrappedValue},set:{ if let value = $0 { selected.wrappedValue = value } }),height:height)
    }
}

extension View {
    /// The flat surface everything sits on.
    func card(_ radius:CGFloat) -> some View {
        let shape = Cut(corner:radius)
        return background(Color.well.opacity(0.84),in:shape).overlay(shape.strokeBorder(.white.opacity(0.10)))
            .overlay(alignment:.leading) { Rectangle().fill(Look.now.blend).frame(width:3).padding(.bottom,radius).shadow(color:Look.now.pair[0].opacity(0.8),radius:7) }
    }
    func glassButton(blue:Bool = false) -> some View { buttonStyle(GlassStyle(blue:blue)) }
    @ViewBuilder func glassPanel(_ radius:CGFloat) -> some View {
        let shape = Cut(corner:(radius)*0.72)
        background(Color.ground,in:shape).background(GlassFill(shape:shape)).foregroundStyle(Color.paper)
    }
    /// The system's own Liquid Glass, which bends what is behind it. Before macOS 26, a blurred panel with the same rim.
    @ViewBuilder func liquidGlass(_ radius:CGFloat) -> some View {
        let shape = Cut(corner:(radius)*0.72)
        if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "--preview" {
            // A window that draws itself to a file has no glass. See App.swift.
            background(Color.well.opacity(0.78),in:shape).overlay(shape.strokeBorder(.white.opacity(0.16)))
        } else if #available(macOS 26, *) {
            glassEffect(.regular.tint(Color.well.opacity(0.35)),in:shape)
        } else {
            background(.ultraThinMaterial,in:shape).overlay(shape.strokeBorder(.white.opacity(0.16)))
        }
    }
}

/// Whether a view is one line of a card. See Cards.
private struct LineKey: ContainerValueKey { static let defaultValue = false }
extension ContainerValues { var isLine:Bool { get { self[LineKey.self] } set { self[LineKey.self] = newValue } } }

/// Lines that follow each other share one card, as in System Settings. Everything else stands alone.
struct Cards<Content:View>: View {
    @ViewBuilder var content:Content
    private struct Block: Identifiable { let id:Int; let card:Bool; var range:Range<Int> }
    private func blocks(_ all:SubviewsCollection) -> [Block] {
        var out = [Block]()
        for i in all.indices {
            let line = all[i].containerValues.isLine
            if line, let last = out.last, last.card { out[out.count-1].range = last.range.lowerBound..<(i+1) }
            else { out.append(Block(id:i,card:line,range:i..<(i+1))) }
        }
        return out
    }
    var body:some View {
        Group(subviews:content) { all in
            VStack(alignment:.leading,spacing:0) {
                ForEach(blocks(all)) { block in
                    if block.card {
                        VStack(spacing:0) {
                            ForEach(Array(block.range),id:\.self) { i in
                                if i > block.range.lowerBound { Hairline().padding(.horizontal,18) }
                                all[i].padding(.horizontal,18)
                            }
                        }.card(16).padding(.top,10)
                    } else { all[block.range.lowerBound] }
                }
            }
        }
    }
}

struct PageView<Actions:View,Content:View>: View {
    let title:String
    let detail:String
    var sticker:StickerKind? = nil
    @ViewBuilder var actions:Actions
    @ViewBuilder var content:Content
    var body:some View {
        VStack(spacing:0) {
            HStack(alignment:.center,spacing:18) {
                Stripes()
                VStack(alignment:.leading,spacing:3) {
                    Text(tr:title).textCase(.uppercase).font(.system(size:38,weight:.black).width(.expanded)).tracking(-1).lineLimit(1).minimumScaleFactor(0.6).lean(38)
                    Text(tr:detail).font(.system(size:13)).foregroundStyle(Color.soft).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:20)
                HStack(spacing:10) { actions }
            }.padding(.top,46).padding(.bottom,16)
            ScrollView {
                Cards { content }.padding(.top,2).padding(.bottom,36).padding(.trailing,14)
            }.padding(.trailing,-14)
        }.frame(maxWidth:900).frame(maxWidth:.infinity).padding(.horizontal,34)
    }
}

struct Hairline: View {
    var body:some View { Rectangle().fill(Color.paper.opacity(0.08)).frame(height:1) }
}

struct Heading: View {
    let title:String
    var symbol:String? = nil
    init(_ title:String,_ symbol:String? = nil) { self.title = title; self.symbol = symbol }
    var body:some View {
        HStack(spacing:9) {
            Canvas { context,size in NeonStar.draw(&context,CGPoint(x:size.width/2,y:size.height/2),6.5,1,.now,haze:1.4) }.frame(width:24,height:24).accessibilityHidden(true)
            Text(tr:title).textCase(.uppercase).font(.system(size:12,weight:.heavy).width(.expanded)).tracking(1.6)
            Rectangle().fill(LinearGradient(colors:[Look.now.pair[0].opacity(0.6),.clear],startPoint:.leading,endPoint:.trailing)).frame(height:1).padding(.leading,6)
        }.padding(.top,28).padding(.bottom,2).accessibilityAddTraits(.isHeader)
    }
}

/// One setting. `reset` shows a way back when the value differs from what Silvex or the preset would use.
struct Row<Control:View>: View {
    let title:String
    var detail:String? = nil
    var reset:(() -> Void)? = nil
    @ViewBuilder var control:Control
    var body:some View {
        HStack(alignment:.center,spacing:18) {
            VStack(alignment:.leading,spacing:3) {
                Text(tr:title).font(.system(size:14,weight:.medium))
                if let detail { Text(tr:detail).font(.system(size:12)).foregroundStyle(Color.soft).lineLimit(2).truncationMode(.middle).fixedSize(horizontal:false,vertical:true) }
            }
            Spacer(minLength:12)
            HStack(spacing:8) {
                if let reset {
                    Button(action:reset) { Image(systemName:"arrow.uturn.backward").font(.system(size:11,weight:.bold)).foregroundStyle(Color.accentBlue).frame(width:24,height:24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help(tr("Changed by you. Click to undo.")).accessibilityLabel(tr("Undo your change to \(title)"))
                }
                control
            }.labelsHidden().fixedSize()
        }.padding(.vertical,11).frame(minHeight:54).containerValue(\.isLine,true)
    }
}

struct Figure: View {
    let name:String
    let value:String
    var size:CGFloat = 34
    var body:some View {
        VStack(alignment:.leading,spacing:2) {
            Text(tr:value).font(.system(size:size,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(tr:name).font(.system(size:12)).foregroundStyle(Color.soft).lineLimit(1)
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityElement(children:.combine)
    }
}

struct Note: View {
    let text:String
    init(_ text:String) { self.text = text }
    var body:some View { Text(tr:text).font(.system(size:12)).foregroundStyle(Color.soft).fixedSize(horizontal:false,vertical:true).padding(.top,14) }
}

/// Keys as they look on the keyboard. "W A S D" is four keys, "Shift, Space" is two.
struct Keycaps: View {
    let text:String
    init(_ text:String) { self.text = text }
    private var keys:[String] {
        text.components(separatedBy:", ").flatMap { part -> [String] in
            let words = part.split(separator:" ").map(String.init)
            return words.allSatisfy { $0.count == 1 } || words.first == "Fn" ? words : [part]
        }
    }
    var body:some View {
        HStack(spacing:4) {
            ForEach(keys.indices,id:\.self) { i in
                let shape = Cut(corner:(6)*0.72)
                Text(verbatim:keys[i]).font(.system(size:12,weight:.medium)).lineLimit(1).padding(.horizontal,7).frame(minWidth:26,minHeight:24)
                    .background(Color.paper.opacity(0.09),in:shape).overlay(alignment:.bottom) { shape.strokeBorder(Color.paper.opacity(0.16)) }
            }
        }.fixedSize().environment(\.layoutDirection,.leftToRight).accessibilityElement(children:.ignore).accessibilityLabel(tr(text))
    }
}
