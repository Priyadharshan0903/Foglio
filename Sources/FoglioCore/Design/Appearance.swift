import AppKit
import Observation

/// A font choice. It is stored by name, so a font that is later removed from
/// the Mac falls back to the system font and returns when it is installed again.
struct Typeface: Codable, Hashable {
    let id: String
    init(id: String) { self.id = id }
    init(family: String) { id = "family:" + family }
    init(from decoder: Decoder) throws { id = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws { var container = encoder.singleValueContainer(); try container.encode(id) }

    /// Inter Tight for titles and Geist for everything smaller, where Inter
    /// Tight is too narrow to read comfortably.
    static let foglio = Typeface(id: "foglio")
    static let interTight = Typeface(id: "inter-tight")
    static let geist = Typeface(id: "geist")
    static let geistMono = Typeface(id: "geist-mono")
    static let system = Typeface(id: "system")
    static let serif = Typeface(id: "system-serif")
    static let systemMono = Typeface(id: "system-mono")

    var family: String? { id.hasPrefix("family:") ? String(id.dropFirst(7)) : nil }
    var label: String {
        switch self {
        case .foglio: "Foglio"
        case .interTight: "Inter Tight"
        case .geist: "Geist"
        case .geistMono: "Geist Mono"
        case .system: "San Francisco"
        case .serif: "New York"
        case .systemMono: "SF Mono"
        default: family ?? "San Francisco"
        }
    }

    /// Fonts for text: the ones that come with the app or macOS, then everything
    /// installed that has letters.
    static let text = [foglio, interTight, geist, system, serif] + installed { font in font.coveredCharacterSet.contains("a") && font.coveredCharacterSet.contains("R") }
    /// Fonts whose letters all have the same width.
    static let code = [geistMono, systemMono] + installed { $0.isFixedPitch }

    private static func installed(where suitable: (NSFont) -> Bool) -> [Typeface] {
        NSFontManager.shared.availableFontFamilies.filter { name in
            !name.hasPrefix(".") && !name.hasPrefix("Geist") && name != "Inter Tight"
                && NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: name]), size: 13).map { suitable($0) && !$0.fontDescriptor.symbolicTraits.contains(.classSymbolic) } == true
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(Typeface.init(family:))
    }
}

private extension NSFontDescriptor.SymbolicTraits {
    /// Fonts of pictures, such as Webdings.
    static let classSymbolic = NSFontDescriptor.SymbolicTraits(rawValue: 12 << 28)
}

/// Everything about the look that is chosen in Settings, apart from the theme
/// and accent.
struct Appearance: Codable, Equatable {
    var interfaceFont = Typeface.foglio
    /// Nil follows the interface font.
    var noteFont: Typeface?
    var codeFont = Typeface.geistMono
    /// Text, icons and the controls around them grow together.
    var textScale = 1.0
    var noteSize = 14.0
    var noteLineSpacing = 5.0
    /// The longest line in a note, in points. The largest value has no limit.
    var noteWidth = 720.0
    /// 0xRRGGBB, in place of the nine accents.
    var customAccent: UInt32?
    /// Theme name, then color role. Each theme keeps its own changes.
    var colors: [String: [String: UInt32]] = [:]
    /// The corner of a button, in points. Other corners keep their proportion.
    var cornerRadius = 9.0
    /// Heights and padding, apart from the text itself.
    var spacing = 1.0
    var lineStrength = 1.0
    /// The wash of the status color behind each board lane.
    var laneTint = 0.1
    var transparency = true
    /// How clearly the page shows through glass, from frosted to clear.
    var glassClarity = 0.5
    var shadows = true
    var animations = true

    static let textScales = 0.9...1.3
    static let noteSizes = 12.0...22.0
    static let lineSpacings = 0.0...14.0
    static let noteWidths = 520.0...1000.0
    static let cornerRadii = 0.0...14.0
    static let spacings = 0.85...1.25
    static let lineStrengths = 0.0...3.0
    static let laneTints = 0.0...0.2
    static let glassClarities = 0.0...1.0

    init() {}

    /// Unknown or missing values keep their defaults, so preferences written by
    /// another version still open.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            min(max(value(key, fallback), range.lowerBound), range.upperBound)
        }
        interfaceFont = value(.interfaceFont, interfaceFont)
        noteFont = value(.noteFont, noteFont)
        codeFont = value(.codeFont, codeFont)
        textScale = number(.textScale, Self.textScales, textScale)
        noteSize = number(.noteSize, Self.noteSizes, noteSize)
        noteLineSpacing = number(.noteLineSpacing, Self.lineSpacings, noteLineSpacing)
        noteWidth = number(.noteWidth, Self.noteWidths, noteWidth)
        customAccent = value(.customAccent, customAccent).map { $0 & 0xFFFFFF }
        colors = value(.colors, colors).mapValues { $0.mapValues { $0 & 0xFFFFFF } }
        cornerRadius = number(.cornerRadius, Self.cornerRadii, cornerRadius)
        spacing = number(.spacing, Self.spacings, spacing)
        lineStrength = number(.lineStrength, Self.lineStrengths, lineStrength)
        laneTint = number(.laneTint, Self.laneTints, laneTint)
        transparency = value(.transparency, transparency)
        glassClarity = number(.glassClarity, Self.glassClarities, glassClarity)
        shadows = value(.shadows, shadows)
        animations = value(.animations, animations)
    }

    /// This look with the default fonts and text sizes.
    var withStandardText: Appearance {
        var look = self
        let standard = Appearance()
        look.interfaceFont = standard.interfaceFont; look.noteFont = standard.noteFont; look.codeFont = standard.codeFont
        look.textScale = standard.textScale; look.noteSize = standard.noteSize; look.noteLineSpacing = standard.noteLineSpacing
        look.noteWidth = standard.noteWidth
        return look
    }

    /// This look with everything except the fonts and text sizes at its default.
    var withStandardStyle: Appearance {
        var look = Appearance()
        look.interfaceFont = interfaceFont; look.noteFont = noteFont; look.codeFont = codeFont
        look.textScale = textScale; look.noteSize = noteSize; look.noteLineSpacing = noteLineSpacing
        look.noteWidth = noteWidth
        return look
    }

    /// The space beside the text of a note, which centers it in a wide page.
    func noteInset(in width: CGFloat) -> CGFloat {
        let least = 24.0
        guard noteWidth < Self.noteWidths.upperBound else { return least }
        return max(least, ((width - noteWidth * textScale) / 2).rounded(.down))
    }

    /// The choices in use. `Theme` reads them for every font and size, and views
    /// redraw when they change because this is observed.
    static var current: Appearance {
        get { Current.shared.value }
        set { if Current.shared.value != newValue { Current.shared.value = newValue } }
    }

    @Observable
    final class Current {
        static let shared = Current()
        var value = Appearance()
    }
}
