import SwiftUI

// Liquid Glass on iPhone, iPad and Mac. Liquid Glass isn't on visionOS, where windows are
// already glass, so there the same calls draw the native materials and bordered buttons.
// The shared views call these instead of the SwiftUI glass APIs so one codebase builds for all.

struct GlassStyle {
    var tintColor: Color?
    var isInteractive = false
    static var regular: GlassStyle { GlassStyle() }
    func tint(_ color: Color?) -> GlassStyle { var g = self; g.tintColor = color; return g }
    func interactive(_ on: Bool = true) -> GlassStyle { var g = self; g.isInteractive = on; return g }

    #if !os(visionOS)
    var native: Glass {
        var g = Glass.regular
        if let tintColor { g = g.tint(tintColor) }
        if isInteractive { g = g.interactive() }
        return g
    }
    #endif
}

extension View {
    @ViewBuilder
    func liquidGlass<S: Shape>(_ style: GlassStyle = .regular, in shape: S) -> some View {
        #if os(visionOS)
        background {
            ZStack {
                shape.fill(.regularMaterial)
                if let t = style.tintColor { shape.fill(t) }
            }
        }
        #else
        glassEffect(style.native, in: shape)
        #endif
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat?
    var content: Content
    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }
    var body: some View {
        #if os(visionOS)
        content
        #else
        GlassEffectContainer(spacing: spacing) { content }
        #endif
    }
}

#if os(visionOS)
extension PrimitiveButtonStyle where Self == BorderedButtonStyle {
    static var liquidGlass: BorderedButtonStyle { .bordered }
}
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle {
    static var liquidGlassProminent: BorderedProminentButtonStyle { .borderedProminent }
}
#else
extension PrimitiveButtonStyle where Self == GlassButtonStyle {
    static var liquidGlass: GlassButtonStyle { .glass }
}
extension PrimitiveButtonStyle where Self == GlassProminentButtonStyle {
    static var liquidGlassProminent: GlassProminentButtonStyle { .glassProminent }
}
#endif
