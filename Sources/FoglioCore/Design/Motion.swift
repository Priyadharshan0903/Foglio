import SwiftUI

/// One set of timings, so movement feels the same across the app.
/// Everything here is still when Reduce Motion is on.
enum Motion {
    /// Panels, selection and anything that changes place or size.
    static let move = Animation.snappy(duration: 0.3, extraBounce: 0.02)
    /// Colour, opacity and small state changes.
    static let fade = Animation.easeOut(duration: 0.16)

    /// For changes made from an action rather than observed by a view.
    @MainActor static func perform(_ animation: Animation = move, _ change: () -> Void) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation, change)
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value
    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : animation, value: value) }
}

extension View {
    func motion<Value: Equatable>(_ animation: Animation = Motion.move, value: Value) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}
