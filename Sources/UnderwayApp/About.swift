import AppKit
import SwiftUI

@MainActor
enum About {
    private static var window: NSWindow?

    static func show() {
        let window = window ?? make()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private static func make() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = "About Underway"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentViewController?.view.fittingSize ?? .zero)
        window.center()
        return window
    }
}

private struct AboutView: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development" }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128)
                .accessibilityHidden(true)
            Text("Underway").font(.system(size: 26, weight: .bold)).tracking(-0.4).padding(.top, 10)
            Text("Version \(version)").font(.callout).foregroundStyle(.secondary).padding(.top, 2)
            Text("See what your agents are doing,\nand when they need you.")
                .multilineTextAlignment(.center).padding(.top, 16)
            HStack(spacing: 10) {
                Link(destination: URL(string: "https://x.com/malpern")!) { Text("@malpern on X").frame(minWidth: 104) }
                    .buttonStyle(.glassProminent)
                Link(destination: URL(string: "https://github.com/malpern/underway")!) { Text("GitHub").frame(minWidth: 104) }
                    .buttonStyle(.glass)
            }
            .controlSize(.large).padding(.top, 22)
            Text("Made by Micah Alpern").font(.footnote).foregroundStyle(.secondary).padding(.top, 18)
        }
        .padding(.horizontal, 44).padding(.top, 40).padding(.bottom, 26)
        .fixedSize()
        .containerBackground(.thickMaterial, for: .window)
    }
}
