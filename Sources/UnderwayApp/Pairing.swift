import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// A code for the iPhone's camera. It closes itself once the phone has used it.
@MainActor
enum Pairing {
    static var link: PhoneLink?
    private static var window: NSWindow?

    static func show() {
        guard let link, let url = link.makeOffer() else { return }
        window?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: PairingView(link: link, code: code(url.absoluteString))))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = "Connect iPhone"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentViewController?.view.fittingSize ?? .zero)
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close(); window = nil }

    private static func code(_ text: String) -> NSImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let small = filter.outputImage else { return NSImage() }
        let big = NSCIImageRep(ciImage: small.transformed(by: .init(scaleX: 12, y: 12)))
        let image = NSImage(size: big.size)
        image.addRepresentation(big)
        return image
    }
}

private struct PairingView: View {
    let link: PhoneLink
    let code: NSImage
    @State private var isDone = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Connect iPhone").font(.system(size: 22, weight: .bold)).tracking(-0.3)
            Text("Point the iPhone's camera at this code.\nUnderway needs to be installed on it.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.top, 6)
            ZStack {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 220, height: 220).padding(12)
                    .background(.white, in: .rect(cornerRadius: 16, style: .continuous)).opacity(isDone ? 0 : 1)
                    .accessibilityLabel("Code for the iPhone's camera")
                if isDone { Label("Connected", systemImage: "checkmark.circle.fill").font(.title2.weight(.semibold)).foregroundStyle(Tint.green) }
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 44).padding(.top, 40).padding(.bottom, 32)
        .fixedSize().containerBackground(.thickMaterial, for: .window)
        .onChange(of: link.offer == nil) { _, isUsed in
            guard isUsed else { return }
            withAnimation(.easeOut(duration: 0.2)) { isDone = true }
            Task { try? await Task.sleep(for: .seconds(1.6)); Pairing.close() }
        }
    }
}
