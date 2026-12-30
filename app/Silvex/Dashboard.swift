// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import Combine

struct Dashboard: View {
    static let size = CGSize(width:1200,height:780)
    static let smallest = CGSize(width:1060,height:720)
    static let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    static let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
    @ObservedObject var store: Store
    @AppStorage(Look.key) private var look = Look.stars.rawValue
    @AppStorage(Look.turns) private var changing = true
    private let turn = Timer.publish(every:Look.stay,on:.main,in:.common).autoconnect()
    private let clock = Timer.publish(every:2,on:.main,in:.common).autoconnect()
    private var main: some View {
        ZStack(alignment:.leading) {
            // Behind the sidebar as well, so its glass has something to bend.
            if store.page == .play { Backdrop(store:store) } else { Scenery(look:.now,quiet:true).ignoresSafeArea() }
            Group {
                switch store.page {
                case .play: HomePage(store:store)
                case .activity: ActivityPage(store:store)
                case .graphics: GraphicsPanel(store:store)
                case .controls: ControlsPage(store:store)
                case .mods: ModsPage(store:store)
                case .saves: SavesPage(store:store)
                case .shaders: ShaderDashboard(store:store)
                case .updates: UpdatesPage(store:store)
                case .setup:
                    if store.installing { SetupLiveView(store:store) } else { SetupPage(store:store) }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(.leading,Sidebar.width+10)
            Sidebar(store:store).padding(10)
            if store.searching { SearchPanel(store:store) }
        }
    }
    var body: some View {
        Group { if let step = store.guide { GuideView(store:store,step:step) } else { main } }
        .id("\(store.language)\(look)").transition(.opacity)
        .environment(\.layoutDirection,store.language.rightToLeft ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
        .frame(minWidth:Self.smallest.width,maxWidth:.infinity,minHeight:Self.smallest.height,maxHeight:.infinity)
        .foregroundStyle(Color.paper)
        .background(Color.ground.ignoresSafeArea())
        .environment(\.colorScheme,.dark)
        .tint(Color.signal)
        .onAppear { store.loadScene() }
        .onReceive(clock) { _ in store.refresh() }
        // Only on the Play page and while nothing runs, so that nobody is disturbed while setting something, and no frame is lost.
        .onReceive(turn) { _ in
            guard changing, !store.isPreview, store.guide == nil, store.page == .play, !store.tracking, !store.locked, !store.searching, NSApp.isActive else { return }
            withAnimation(.easeInOut(duration:1.8)) { look = Look.now.next.rawValue }
        }
        .sheet(isPresented:Binding(get:{!store.openApps.isEmpty},set:{ if !$0 { store.closeApps(.cancel) } })) { OpenAppsPanel(store:store).interactiveDismissDisabled(store.quitting) }
        .sheet(isPresented:Binding(get:{!store.earlier.isEmpty},set:{ if !$0, !store.earlier.isEmpty { store.keepEarlier() } })) { EarlierPanel(store:store).interactiveDismissDisabled() }
        .sheet(isPresented:$store.spaceOpen) { SpacePanel(store:store).interactiveDismissDisabled(store.clearing) }
        .alert("Silvex",isPresented:Binding(get:{store.problem != nil},set:{if !$0 { store.problem=nil }})) {
            if let log = store.problemLog { Button(tr("Copy Details")) { store.copy(log) } }
            Button(tr("OK"),role:.cancel) {}
        } message: { Text(tr:store.problem ?? "") }
    }
}

/// The place and hour of the chosen look. The last session's own picture is on its card.
struct Backdrop: View {
    @ObservedObject var store:Store
    var body:some View {
        StreetLife(look:.now,still:store.tracking || store.locked).ignoresSafeArea()
    }
}
