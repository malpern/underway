import SwiftUI
import UnderwayCore

enum FeedbackDelivery {
    struct Envelope: Encodable, Sendable {
        var packet: Feedback
        var image: Data
        var host: String
    }

    @MainActor static func send(_ packet: Feedback, store: Store,
                                dispatch: @Sendable (Envelope) async -> FeedbackState = { envelope in
                                    await Task.detached { run(envelope) }.value
                                }) async -> FeedbackState {
        guard packet.valid, let work = store.all().first(where: { $0.id == packet.task }),
              work.session == packet.session, work.isVisible(at: Date()),
              let shot = work.gallery.first(where: { $0.id == packet.shot }),
              let host = shot.origin, ["mini", "air", "linux"].contains(host),
              let original = NSImage(contentsOf: store.imageFile(shot)) else { return .stale }
        let view = Image(nsImage: original).resizable().frame(width: original.size.width, height: original.size.height)
            .overlay { if let mark = packet.mark { FeedbackInk(mark: mark) } }
        guard let cg = ImageRenderer(content: view).cgImage,
              let image = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { return .failed }
        let envelope = Envelope(packet: packet, image: image, host: host)
        return await dispatch(envelope)
    }

    private static func run(_ envelope: Envelope) -> FeedbackState {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL.homeDirectory.appending(path: ".local/bin/underway-feedback")
        process.arguments = ["deliver"]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            let data = try JSONEncoder().encode(envelope)
            try process.run()
            defer { try? pipe.fileHandleForWriting.close() }
            try pipe.fileHandleForWriting.write(contentsOf: data)
        } catch { return .pending }
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0: return .queued
        case 75: return .pending
        case 76: return .uncertain
        default: return .failed
        }
    }
}
