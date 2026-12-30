// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

enum Links {
    static let project = URL(string:"https://github.com/dpubuiltz/silvex-m1")!
    static let guide = URL(string:"https://github.com/dpubuiltz/silvex-m1#readme")!
    static let releases = URL(string:"https://github.com/dpubuiltz/silvex-m1/releases")!
    static let help = URL(string:"https://github.com/dpubuiltz/silvex-m1/issues")!
    /// Our own page. The button stays hidden while there is none.
    static let coffee: URL? = nil
    /// The project this app is built on.
    static let base = URL(string:"https://github.com/zidhuship/silvex")!
    static let maker = URL(string:"https://github.com/dpubuiltz")!
    static func open(_ url:URL) { NSWorkspace.shared.open(url) }
}
