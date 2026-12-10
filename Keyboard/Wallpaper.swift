import UIKit

/// Custom keyboard background image.
///
/// App Group does not work for this user, so the image travels by
/// clipboard: pick it in the host app (or copy it anywhere), then
/// import it in keyboard settings. It is downscaled and stored as
/// a JPEG in the keyboard extension's own sandbox.
enum WallpaperStore {
    private static var fileURL: URL {
        FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallpaper.jpg")
    }

    static var hasWallpaper: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    /// 0...1, how strongly the image shows through.
    static var opacity: Double {
        get {
            let value = UserDefaults.standard.double(
                forKey: "wallpaper_opacity")
            return (value > 0 && value != 0.55) ? value : 0.9
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "wallpaper_opacity")
        }
    }

    private static var cached: UIImage?
    private static var cachedStamp: Date?

    static func image() -> UIImage? {
        let stamp = (try? FileManager.default.attributesOfItem(
            atPath: fileURL.path))?[.modificationDate] as? Date
        if let cached, stamp == cachedStamp { return cached }
        guard let data = try? Data(contentsOf: fileURL),
              let image = UIImage(data: data)
        else {
            cached = nil
            cachedStamp = nil
            return nil
        }
        cached = image
        cachedStamp = stamp
        return image
    }

    /// Import from the system pasteboard. Returns false when the
    /// pasteboard holds no image.
    @discardableResult
    static func importFromPasteboard() -> Bool {
        guard let image = UIPasteboard.general.image else { return false }
        return save(image)
    }

    @discardableResult
    static func save(_ image: UIImage) -> Bool {
        // Cap the long edge: a full-resolution photo would bloat
        // the extension's memory for no visible gain at keyboard
        // size, and memory pressure is what kills keyboards.
        let maxEdge: CGFloat = 1200
        let scale = min(1, maxEdge / max(image.size.width,
                                         image.size.height))
        let size = CGSize(width: image.size.width * scale,
                          height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = resized.jpegData(compressionQuality: 0.82)
        else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            return false
        }
        cached = resized
        cachedStamp = (try? FileManager.default.attributesOfItem(
            atPath: fileURL.path))?[.modificationDate] as? Date
        return true
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        cached = nil
        cachedStamp = nil
    }
}
