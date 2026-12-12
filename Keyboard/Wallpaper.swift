import UIKit
import UniformTypeIdentifiers

/// Custom keyboard background image.
///
/// App Group does not work for this user, so the image travels by
/// clipboard: pick it in the host app (or copy it anywhere), then
/// import it in keyboard settings. Both sides downsample with
/// ImageIO before decoding, and the stored file is a capped JPEG
/// in the keyboard extension's own sandbox. Decoding a full-size
/// photo in the extension gets it killed for memory.
enum WallpaperStore {
    enum ImportResult {
        case success
        case noImage
        case failed
    }

    private static var fileURL: URL {
        FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallpaper.jpg")
    }

    private static var hasWallpaperCache: Bool?
    static var hasWallpaper: Bool {
        if let hasWallpaperCache { return hasWallpaperCache }
        let value = FileManager.default.fileExists(
            atPath: fileURL.path)
        hasWallpaperCache = value
        return value
    }

    static func releaseCachedImage() {
        cached = nil
        cachedStamp = nil
    }

    /// 0...1, how strongly the image shows through.
    static var opacity: Double {
        get {
            guard UserDefaults.standard.object(
                forKey: "wallpaper_opacity") != nil else {
                return 0.9
            }
            return UserDefaults.standard.double(
                forKey: "wallpaper_opacity")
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
        // Downsample on load too: a wallpaper stored by an older
        // build may be far larger than the cap.
        guard let data = try? Data(
                contentsOf: fileURL, options: .mappedIfSafe),
              let image = WallpaperImage.downsampledImage(from: data)
        else {
            cached = nil
            cachedStamp = nil
            return nil
        }
        cached = image
        cachedStamp = stamp
        return image
    }

    /// Import from the system pasteboard. Reads the encoded bytes
    /// and downsamples them; never materializes the full-size
    /// UIImage the pasteboard would otherwise hand back.
    static func importFromPasteboard() -> ImportResult {
        let pasteboard = UIPasteboard.general
        let types: [UTType] = [.jpeg, .png, .heic, .tiff, .image]
        for type in types {
            guard let data = pasteboard.data(
                forPasteboardType: type.identifier),
                  !data.isEmpty
            else { continue }
            return save(data) ? .success : .failed
        }
        return pasteboard.hasImages ? .failed : .noImage
    }

    @discardableResult
    static func save(_ data: Data) -> Bool {
        guard let jpeg = WallpaperImage.normalizedJPEGData(from: data)
        else { return false }
        do {
            try jpeg.write(to: fileURL, options: .atomic)
        } catch {
            return false
        }
        hasWallpaperCache = true
        cached = WallpaperImage.downsampledImage(from: jpeg)
        cachedStamp = (try? FileManager.default.attributesOfItem(
            atPath: fileURL.path))?[.modificationDate] as? Date
        return true
    }

    static func remove() {
        hasWallpaperCache = false
        try? FileManager.default.removeItem(at: fileURL)
        cached = nil
        cachedStamp = nil
    }
}
