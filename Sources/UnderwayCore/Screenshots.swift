import Foundation
import ImageIO
import UniformTypeIdentifiers

extension Store {
    public func imageFile(_ shot: Work.Screenshot) -> URL {
        folder.appending(path: "." + shot.key + ".jpg")
    }

    func discardGallery(_ work: Work) {
        for shot in work.gallery { try? FileManager.default.removeItem(at: imageFile(shot)) }
    }

    /// Keep a private, oriented snapshot without source paths or metadata.
    /// Decode outside the store lock. A restarted task must not inherit a late image.
    func attach(_ name: String, picture: URL, caption: String?) throws {
        let before = try find(name)
        let label = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard label.count <= 160 else { throw Problem("Keep the caption to 160 characters.") }
        let jpeg = try Self.snapshot(picture)
        try locked {
            var work = try find(name)
            guard work.started == before.started, work.session == before.session,
                  reportingSession == nil || work.session == nil || reportingSession == work.session else {
                throw Problem("That task belongs to another run.")
            }
            guard work.isVisible(at: now()) else { throw Problem("That task is no longer visible.") }
            if let latest = work.gallery.first, (try? Data(contentsOf: imageFile(latest))) == jpeg { return }
            let shot = Work.Screenshot(id: UUID(), caption: label.isEmpty ? nil : label, origin: reportingSession != nil && reportingSession == work.session ? origin : nil)
            let file = imageFile(shot)
            try jpeg.write(to: file, options: .atomic)
            work.screenshots = [shot] + work.gallery
            let time = now()
            let first = work.firstVisible == nil
            if first { work.firstVisible = time }
            do { _ = try write(work) }
            catch { try? FileManager.default.removeItem(at: file); throw error }
            if first {
                record(.visible, from: work.started, to: time)
            }
        }
    }

    private static func snapshot(_ url: URL) throws -> Data {
        let invalid = Problem("Choose a readable PNG or JPEG screenshot.")
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type),
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { throw invalid }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw invalid }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw invalid }
        return data as Data
    }
}
