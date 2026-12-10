import UIKit

/// User-picked colors, chosen on a color wheel in settings and
/// stored as hex in UserDefaults. Letters and their alternate
/// symbols share one color; the pinyin preview and the first
/// candidate share another; other candidates have their own.
enum KeyboardColors {
    static var pinyin: UIColor {
        // Default matches the first candidate's green.
        get { migrate(); return color(forKey: "color_pinyin") ?? .systemGreen }
        set { set(newValue, forKey: "color_pinyin") }
    }

    static var letter: UIColor {
        get { migrate(); return color(forKey: "color_letter") ?? .label }
        set { set(newValue, forKey: "color_letter") }
    }

    static var candidate: UIColor {
        get { migrate(); return color(forKey: "color_candidate") ?? .label }
        set { set(newValue, forKey: "color_candidate") }
    }

    /// One-time: drop colors picked before the defaults were
    /// aligned (pinyin = candidate green, symbol = letter color).
    private static func migrate() {
        let key = "color_defaults_v2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        reset()
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: "color_pinyin")
        UserDefaults.standard.removeObject(forKey: "color_letter")
        UserDefaults.standard.removeObject(forKey: "color_candidate")
        UserDefaults.standard.removeObject(forKey: "color_symbol")
    }

    private static func color(forKey key: String) -> UIColor? {
        guard let hex = UserDefaults.standard.string(forKey: key),
              hex.count == 6, let value = UInt32(hex, radix: 16)
        else { return nil }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
    }

    private static func set(_ color: UIColor, forKey key: String) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let value = (Int(r * 255) << 16) | (Int(g * 255) << 8)
            | Int(b * 255)
        UserDefaults.standard.set(
            String(format: "%06x", value), forKey: key)
    }
}
