import Foundation
import UnderwayCore

/// Deliver assets independently so a screenshot never delays a question or answer.
/// References in the last successfully published desk determine which assets live.
@MainActor
final class GalleryDelivery {
    private var uploaded = Set<String>()
    private var desired: [Work.Screenshot] = []
    private(set) var pending: Task<Void, Never>?

    func observe(_ letter: Letter) {
        if letter.name.hasPrefix("result-"), UUID(uuidString: String(letter.name.dropFirst(7))) != nil,
           letter.file != nil { uploaded.insert(letter.name) }
    }

    func sync(_ rows: [Work], store: Store, mail: any Mailbox) {
        desired = rows.flatMap(\.gallery)
        guard pending == nil, Set(desired.map(\.key)) != uploaded else { return }
        pending = Task {
            defer { pending = nil }
            var attempted = Set<String>()
            while let shot = desired.first(where: { !uploaded.contains($0.key) && !attempted.contains($0.key) }) {
                attempted.insert(shot.key)
                let file = store.imageFile(shot)
                guard FileManager.default.fileExists(atPath: file.path) else { continue }
                do {
                    try await mail.leave(Letter(shot.key, file: file))
                    uploaded.insert(shot.key)
                } catch { phoneLog.error("Screenshot delivery will retry.") }
            }
            let old = uploaded.subtracting(desired.map(\.key))
            guard !old.isEmpty else { return }
            do {
                try await mail.remove(Array(old))
                uploaded.subtract(old)
            } catch { phoneLog.error("Screenshot cleanup will retry.") }
        }
    }
}
