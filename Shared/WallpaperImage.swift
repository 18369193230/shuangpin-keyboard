import ImageIO
import UIKit

/// Downsamples wallpaper images before either process decodes them
/// at full resolution. Keyboard extensions have a tight memory
/// budget: a 12MP photo decoded whole, then drawn into a renderer
/// at screen scale, can exceed it and get the extension killed.
enum WallpaperImage {
    /// Long-edge cap in pixels. The keyboard is ~430pt wide, so
    /// 1200px stays sharp without carrying a full photo around.
    static let maxPixelSize = 1200

    static func downsampledImage(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    static func normalizedJPEGData(from data: Data) -> Data? {
        downsampledImage(from: data)?
            .jpegData(compressionQuality: 0.82)
    }
}
