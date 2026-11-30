import AppKit
import SwiftUI

/// Liquid Glass for SwiftUI, backed by AppKit's `NSGlassEffectView`.
///
/// Using the AppKit view rather than the SwiftUI modifier keeps one glass
/// implementation for both the floating panel and the settings window, and
/// gives us the macOS 27 interactive behaviour (`effectIsInteractive`).
struct GlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 0
    var interactive: Bool = false

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = cornerRadius
        if #available(macOS 27.0, *) {
            view.effectIsInteractive = interactive
        }
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = cornerRadius
        if #available(macOS 27.0, *) {
            view.effectIsInteractive = interactive
        }
    }
}

extension View {
    /// Unrounded fallback used where a view needs a solid-enough backdrop.
    func glintSurface(cornerRadius: CGFloat = 18) -> some View {
        background(GlassBackground(cornerRadius: cornerRadius))
    }
}

/// A measured height preference, so the panel can size itself to its content
/// instead of guessing or clipping long translations.
struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Height of the whole panel, measured by SwiftUI. The window sizes itself from
/// this instead of asking NSHostingView, whose Auto Layout size is unreliable
/// when the content lives in a manually framed panel.
struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
