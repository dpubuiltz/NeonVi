// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// One version and what it brought, in the words of its release page on GitHub.
struct News: Decodable, Identifiable, Equatable {
    let tag_name: String
    let name: String?
    let body: String?
    let published_at: Date?
    let html_url: URL?
    let draft: Bool?
    var id: String { tag_name }
    var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    static func read(_ data: Data) -> [News] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? decoder.decode([News].self,from:data)) ?? []).filter { $0.draft != true }
    }
    /// The notes that come inside the app, for when GitHub cannot be asked.
    static let inside: [News] = Bundle.main.url(forResource:"News",withExtension:"json",subdirectory:"Assets").flatMap { try? Data(contentsOf:$0) }.map(read) ?? []
}

/// Markdown as release notes use it: headings, lists, and marks inside a line.
struct NoteText: View {
    let text: String
    private struct Piece: Identifiable { let id: Int; let kind: Kind; let words: AttributedString }
    private enum Kind { case big, small, point, plain }
    private var pieces: [Piece] {
        text.replacingOccurrences(of:"\r",with:"").components(separatedBy:"\n").enumerated().compactMap { n,line in
            let line = line.trimmingCharacters(in:.whitespaces)
            guard !line.isEmpty else { return nil }
            let (kind,rest):(Kind,Substring) = line.hasPrefix("### ") ? (.small,line.dropFirst(4)) : line.hasPrefix("## ") ? (.big,line.dropFirst(3)) : line.hasPrefix("# ") ? (.big,line.dropFirst(2))
                : line.hasPrefix("- ") || line.hasPrefix("* ") ? (.point,line.dropFirst(2)) : (.plain,line[...])
            let words = (try? AttributedString(markdown:String(rest),options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(String(rest))
            return Piece(id:n,kind:kind,words:words)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            ForEach(pieces) { piece in
                switch piece.kind {
                case .big: Text(piece.words).font(.system(size:14,weight:.heavy).width(.expanded)).padding(.top,8)
                case .small: Text(piece.words).font(.system(size:13,weight:.bold)).padding(.top,4)
                case .point:
                    HStack(alignment:.firstTextBaseline,spacing:10) {
                        Circle().fill(Look.now.blend).frame(width:6,height:6).offset(y:-2)
                        Text(piece.words).font(.system(size:13)).foregroundStyle(Color.paper.opacity(0.86)).fixedSize(horizontal:false,vertical:true)
                    }
                case .plain: Text(piece.words).font(.system(size:13)).foregroundStyle(Color.soft).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled).tint(Color.accentBlue)
    }
}

/// New versions, and what each of them brought.
struct UpdatesPage: View {
    @ObservedObject var store: Store
    private var line: String {
        switch store.update {
        case .idle: return "Nothing is installed without your click"
        case .checking: return "Asking GitHub…"
        case .current: return "You have the newest version"
        case .found(let r): return "Version \(r.version) is out. The download is \(ByteCountFormatter.string(fromByteCount:r.size,countStyle:.file))"
        case .loading(let r,let part): return "Downloading version \(r.version): \(Int(part*100))%"
        case .installing(let r): return "Installing version \(r.version). The app opens again by itself"
        case .failed(let why): return why
        }
    }
    private func badge(_ text: String,_ strong: Bool) -> some View {
        Text(tr:text).font(.system(size:10,weight:.heavy)).foregroundStyle(strong ? Look.now.ink:Color.paper).padding(.horizontal,9).frame(height:20)
            .background { if strong { Capsule(style:.circular).fill(Look.now.blend) } else { Capsule(style:.circular).strokeBorder(.white.opacity(0.35)) } }
    }
    private func card(_ news: News,latest: Bool) -> some View {
        HStack(alignment:.top,spacing:18) {
            VStack(spacing:0) {
                Circle().fill(latest ? AnyShapeStyle(Look.now.blend):AnyShapeStyle(Color.paper.opacity(0.35))).frame(width:12,height:12).shadow(color:latest ? Look.now.pair[0]:.clear,radius:7).padding(.top,22)
                Rectangle().fill(Color.paper.opacity(0.14)).frame(width:2).frame(maxHeight:.infinity).padding(.top,6)
            }.frame(width:12)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:10) {
                    Text(verbatim:news.name?.isEmpty == false ? news.name!:"Version " + news.version).font(.system(size:19,weight:.black).width(.expanded))
                    if latest { badge("Newest",true) }
                    if news.version == SelfUpdate.version { badge("You have this one",false) }
                    Spacer(minLength:8)
                    if let page = news.html_url { Button { Links.open(page) } label: { Image(systemName:"arrow.up.right.square").font(.system(size:14,weight:.semibold)) }.buttonStyle(.plain).foregroundStyle(Color.soft).help(tr("Open on GitHub")) }
                }
                if let day = news.published_at { Text(verbatim:day.formatted(.dateTime.day().month(.wide).year().locale(store.language.dates))).font(.system(size:12)).foregroundStyle(Color.soft) }
                NoteText(text:news.body ?? "").padding(.top,4)
            }.padding(20).card(18)
        }.padding(.top,12)
    }
    var body: some View {
        PageView(title:"Updates",detail:"New versions, and what each of them brought.") {
            switch store.update {
            case .checking, .loading, .installing: ProgressView().controlSize(.small)
            case .found(let r): Button(tr("Install Update")) { store.installUpdate(r) }.glassButton(blue:true).disabled(store.locked)
            default: Button(tr("Check for Updates")) { store.checkForUpdate(); store.readNews() }.glassButton(blue:true)
            }
        } content: {
            Row(title:"Silvex \(Dashboard.version)",detail:line) {
                if case .loading(_,let part) = store.update { ProgressView(value:part).progressViewStyle(.linear).frame(width:180) }
                else { Button(tr("All Versions on GitHub")) { Links.open(Links.releases) }.glassButton() }
            }
            ForEach(Array(store.news.enumerated()),id:\.element.id) { n,item in card(item,latest:n == 0) }
        }.onAppear { if !store.isPreview { store.readNews() } }
    }
}
