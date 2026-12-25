import SwiftUI

/// Liquid Glass where macOS has it, and the palette's own surfaces elsewhere.
/// Glass is for controls and panels that float over content, never for content.
enum Glass {
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}
