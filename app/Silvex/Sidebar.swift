// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// A slim bar of signs, so that the page behind it has the room.
struct Sidebar: View {
    static let width:CGFloat = 78
    @ObservedObject var store:Store
    @AppStorage(Look.key) private var look = Look.stars.rawValue
    @AppStorage(Look.turns) private var changing = true
    private func open(_ page:Page) {
        store.page = page
        if page == .shaders { store.scanCache() }
    }
    private func badge(_ page:Page) -> Bool {
        page == .updates && store.newer || page == .setup && (store.needsEngine || store.outdated || store.engineUpdate != nil || store.requirement != nil)
    }
    private func face(_ symbol:String,_ name:String,on:Bool = false,badge:Bool = false) -> some View {
        VStack(spacing:2) {
            Image(systemName:symbol).font(.system(size:16,weight:.semibold)).foregroundStyle(on ? Look.now.ink:Color.paper.opacity(0.80)).frame(width:46,height:29)
                .background { if on { RoundedRectangle(cornerRadius:12,style:.continuous).fill(Look.now.blend).shadow(color:Look.now.pair[0].opacity(0.70),radius:9) } }
                .overlay(alignment:.topTrailing) { if badge { Circle().fill(Look.now.go).frame(width:8,height:8).accessibilityLabel(tr("Needs attention")) } }
            Text(tr:name).font(.system(size:10,weight:on ? .bold:.medium)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(on ? Color.paper:Color.paper.opacity(0.66))
        }.frame(width:Self.width-8,height:46).contentShape(Rectangle())
    }
    var body:some View {
        VStack(spacing:0) {
            SilvexMark().frame(width:46,height:46).padding(.top,42).padding(.bottom,8)
            Button { store.searching = true } label: { face("magnifyingglass","Search") }.buttonStyle(.plain).help(tr("Search settings and actions") + " ⌘K")
            ForEach(Page.allCases,id:\.self) { page in
                let on = store.page == page
                Button { open(page) } label: { face(page.icon,page.rawValue,on:on,badge:badge(page)) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected:[])
            }
            Spacer(minLength:2)
            Menu {
                Button { changing.toggle() } label: { Label(tr("Changes by Itself"),systemImage:changing ? "checkmark":"arrow.triangle.2.circlepath") }
                Divider()
                ForEach(Look.allCases) { item in
                    Button { changing = false; look = item.rawValue } label: { Label(tr(item.rawValue),systemImage:!changing && look == item.rawValue ? "checkmark":item.symbol) }
                }
            } label: { face("paintpalette.fill","Look") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(tr("Choose a look"))
            Button { Links.open(Links.help) } label: { face("questionmark.bubble.fill","Help") }.buttonStyle(.plain).help(tr("Ask on our GitHub page"))
            if let page = Links.coffee {
                Button { Links.open(page) } label: { face("cup.and.saucer.fill","Coffee") }.buttonStyle(.plain).help(page.absoluteString)
            }
        }.padding(.bottom,8).frame(width:Self.width).frame(maxHeight:.infinity)
            // Black, whatever lies behind it.
            .background(Color.black.opacity(0.90),in:RoundedRectangle(cornerRadius:26,style:.continuous))
    }
}

/// How the Mac is doing: graphics, memory and heat.
struct Meters: View {
    @ObservedObject var store:Store
    private func part(_ symbol:String,_ name:String,_ value:String,warn:Bool = false) -> some View {
        HStack(spacing:6) {
            Image(systemName:symbol).font(.system(size:12,weight:.bold)).foregroundStyle(warn ? Color.orange:Look.now.go)
            Text(tr:value).font(.system(size:12,weight:.semibold)).monospacedDigit()
        }.accessibilityElement(children:.ignore).accessibilityLabel(tr(name)).accessibilityValue(tr(value))
    }
    var body:some View {
        let word:String = switch store.heat {
        case .nominal: "Cool"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Too hot"
        @unknown default: "–"
        }
        return HStack(spacing:16) {
            part("cpu.fill","Graphics",store.gpu.map { "\($0)%" } ?? "–")
            part("memorychip.fill","Memory",store.ram.map { String(format:"%.1f of %d GB",$0,Hardware.memory) } ?? "–")
            part("thermometer.medium","Heat",word,warn:store.heat == .serious || store.heat == .critical)
        }.padding(.horizontal,16).frame(height:36).background(Color.well.opacity(0.62),in:Capsule(style:.circular)).overlay(Capsule(style:.circular).strokeBorder(.white.opacity(0.16)))
    }
}

/// The games to choose from, above the title of the one that is chosen.
struct GameBar: View {
    @ObservedObject var store:Store
    var body:some View {
        HStack(spacing:8) {
            if store.library.games.count > 1 {
                ForEach(store.library.games.prefix(5)) { game in
                    let on = game.id == store.game?.id
                    Button { store.select(game) } label: { Text(verbatim:game.shownTitle).font(.system(size:12,weight:.semibold)).lineLimit(1).foregroundStyle(on ? Look.now.ink:Color.paper)
                        .padding(.horizontal,14).frame(height:36).background { if on { Capsule(style:.circular).fill(Look.now.blend) } else { Capsule(style:.circular).fill(Color.well.opacity(0.62)) } }.contentShape(Capsule(style:.circular)) }
                        .buttonStyle(.plain).disabled(store.locked).accessibilityAddTraits(on ? .isSelected:[])
                }
            }
            Button { store.add() } label: {
                HStack(spacing:7) { Image(systemName:"plus").font(.system(size:11,weight:.black)); Text(tr:"Add a Game…").font(.system(size:12,weight:.semibold)) }
                    .padding(.horizontal,14).frame(height:36).background(Color.well.opacity(0.62),in:Capsule(style:.circular)).overlay(Capsule(style:.circular).strokeBorder(.white.opacity(0.16))).contentShape(Capsule(style:.circular))
            }.buttonStyle(.plain).disabled(store.locked)
        }
    }
}
