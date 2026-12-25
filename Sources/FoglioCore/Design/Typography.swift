import SwiftUI
import AppKit
import CoreText

/// Titles are set in Inter Tight, the rest of the interface in Geist and code in
/// Geist Mono. Settings can replace the pair with one font for everything.
///
/// These are **variable** fonts: one file per family carrying a `wght` axis,
/// with no static `InterTight-Medium.ttf` to ask for by name. So
/// `Font.custom("InterTight-SemiBold", …)` would silently fall back to the
/// system face. Instead each weight is built as an instance of the variable
/// font, and the family names are read out of the files at registration rather
/// than guessed at.
///
/// If the files are missing the whole thing degrades to the system face, so the
/// app still builds and runs without them.
enum Typo {
    private static let files: [Typeface: String] = [.interTight: "InterTight", .geist: "Geist", .geistMono: "GeistMono"]
    private static var families: [Typeface: String] = [:]

    /// The OpenType `wght` axis, four-char code 'wght'.
    private static let weightAxis = 0x77676874 as CFNumber

    static var bundledAvailable: Bool { families.count == files.count }

    static func registerBundledFonts() {
        families = files.compactMapValues(register)
        fonts = [:]
    }

    /// Registers one font file and returns the family name it declares.
    private static func register(_ resource: String) -> String? {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "ttf") else {
            return nil
        }

        // Already-registered is fine — this can run twice in a debug relaunch.
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            let code = CFErrorGetCode(error?.takeUnretainedValue())
            let alreadyRegistered = code == CTFontManagerError.alreadyRegistered.rawValue
            if !alreadyRegistered { return nil }
        }

        guard
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
            let first = descriptors.first,
            let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String
        else { return nil }

        return family
    }

    /// What the loader actually resolved — used to confirm the bundled faces are
    /// in use rather than a silent system fallback.
    static func describeResolved() -> String {
        let names = families.values.sorted()
        let weights: [CGFloat] = [400, 500, 600]
        let postscript = families[.interTight].map { family in
            weights.map { w -> String in
                let d = CTFontDescriptorCreateWithAttributes([
                    kCTFontFamilyNameAttribute: family,
                    kCTFontVariationAttribute: [weightAxis: w as CFNumber] as CFDictionary,
                ] as CFDictionary)
                let f = CTFontCreateWithFontDescriptor(d, 13, nil)
                let traits = CTFontCopyTraits(f) as? [CFString: Any]
                let value = traits?[kCTFontWeightTrait] as? Double ?? .nan
                return "\(Int(w)):\(String(format: "%.2f", value))"
            }.joined(separator: " ")
        } ?? "—"
        return "families=\(names) wghtTrait=[\(postscript)]"
    }

    /// The interface font at the size of a title or a label.
    static func interfaceNSFont(_ size: Theme.TextSize, _ weight: Font.Weight = .regular) -> NSFont {
        let chosen = Appearance.current.interfaceFont
        return font(chosen == .foglio && size.isDisplay ? .interTight : chosen, size.points, weight)
    }
    /// The interface font chosen in Settings, for text smaller than a title.
    static func sansNSFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> NSFont { font(Appearance.current.interfaceFont, size, weight) }
    /// The code font chosen in Settings.
    static func monoNSFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> NSFont { font(Appearance.current.codeFont, size, weight) }
    /// The font of notes and task descriptions. Sizes are given for 14 point body text.
    static func noteNSFont(_ size: CGFloat = 14, _ weight: Font.Weight = .regular) -> NSFont {
        let look = Appearance.current
        return font(look.noteFont ?? look.interfaceFont, noteSize(size), weight)
    }
    static func noteCodeNSFont(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> NSFont { monoNSFont(noteSize(size), weight) }
    static func noteSize(_ size: CGFloat) -> CGFloat { (size * Appearance.current.noteSize / 14 * 2).rounded() / 2 }

    private struct Key: Hashable { let face: Typeface, size: CGFloat, weight: Font.Weight }
    private static var fonts: [Key: NSFont] = [:]

    static func font(_ face: Typeface, _ size: CGFloat, _ weight: Font.Weight = .regular) -> NSFont {
        let key = Key(face: face, size: size, weight: weight)
        if let font = fonts[key] { return font }
        let font = make(face, size, weight)
        fonts[key] = font
        return font
    }

    private static func make(_ face: Typeface, _ size: CGFloat, _ weight: Font.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: nativeWeight(weight))
        switch face {
        case .foglio: return font(.geist, size, weight)
        case .interTight, .geist: return families[face].map { bundled($0, size, weight) } ?? system
        case .geistMono: return families[face].map { bundled($0, size, weight) } ?? .monospacedSystemFont(ofSize: size, weight: nativeWeight(weight))
        case .systemMono: return .monospacedSystemFont(ofSize: size, weight: nativeWeight(weight))
        case .serif: return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        default:
            guard let family = face.family else { return system }
            let descriptor = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: nativeWeight(weight).rawValue]])
            // A missing family would otherwise give an unrelated font.
            guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return system }
            return font
        }
    }

    /// A concrete instance of a bundled variable font at a given weight.
    private static func bundled(_ family: String, _ size: CGFloat, _ weight: Font.Weight) -> NSFont {
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [weightAxis: axisValue(weight) as CFNumber] as CFDictionary,
        ] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
    }

    /// Pages only use 400, 500 and 600.
    private static func axisValue(_ weight: Font.Weight) -> CGFloat {
        switch weight {
        case .bold, .heavy, .black: 700
        case .semibold: 600
        case .medium: 500
        case .light, .thin, .ultraLight: 300
        default: 400
        }
    }

    private static func nativeWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .bold, .heavy, .black: .bold
        case .semibold: .semibold
        case .medium: .medium
        case .light, .thin, .ultraLight: .light
        default: .regular
        }
    }
}

extension Theme {
    /// The only way for a view to pick a font, so every page uses the same sizes.
    static func font(_ size: TextSize, _ weight: Font.Weight = .regular) -> Font { Font(Typo.interfaceNSFont(size, weight) as CTFont) }
    static func code(_ size: TextSize, _ weight: Font.Weight = .regular) -> Font { Font(Typo.monoNSFont(size.points, weight) as CTFont) }
}
