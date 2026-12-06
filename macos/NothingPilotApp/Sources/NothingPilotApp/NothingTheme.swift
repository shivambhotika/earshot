import SwiftUI

/// Nothing Design System v3.0 tokens (Dark OLED + Light Printed Technical Manual).
/// Rules: No shadows, no blur, no gradients, no spring/bounce. Flat surfaces + 1px borders.
public struct NothingPalette: Sendable {
    public let isDark: Bool

    public var black: Color { isDark ? Color(hex: 0x000000) : Color(hex: 0xF5F5F5) }
    public var surface: Color { isDark ? Color(hex: 0x111111) : Color(hex: 0xFFFFFF) }
    public var surfaceRaised: Color { isDark ? Color(hex: 0x1A1A1A) : Color(hex: 0xF0F0F0) }
    public var border: Color { isDark ? Color(hex: 0x222222) : Color(hex: 0xE8E8E8) }
    public var borderVisible: Color { isDark ? Color(hex: 0x333333) : Color(hex: 0xCCCCCC) }
    public var textDisabled: Color { isDark ? Color(hex: 0x666666) : Color(hex: 0x767676) }
    public var textSecondary: Color { isDark ? Color(hex: 0x999999) : Color(hex: 0x595959) }
    public var textPrimary: Color { isDark ? Color(hex: 0xE8E8E8) : Color(hex: 0x1A1A1A) }
    public var textDisplay: Color { isDark ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000) }

    // Identical across Dark & Light modes
    public var accent: Color { Color(hex: 0xD71921) }
    public var accentSubtle: Color { Color(hex: 0xD71921).opacity(isDark ? 0.15 : 0.10) }
    public var success: Color { Color(hex: 0x4A9E5C) }
    public var warning: Color { Color(hex: 0xD4A843) }
    public var interactive: Color { isDark ? Color(hex: 0x5B9BF6) : Color(hex: 0x007AFF) }

    public init(isDark: Bool = true) {
        self.isDark = isDark
    }
}

public extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

public enum NothingType {
    /// Hero metric (Doto / Monospaced fallback)
    public static func display(_ size: CGFloat = 44) -> Font {
        .system(size: size, weight: .light, design: .monospaced)
    }

    /// Secondary UI / Body
    public static func body(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    /// Tertiary ALL CAPS instrument labels
    public static func label(_ size: CGFloat = 10, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Subtle uniform dot-matrix background motif (14px grid, 1px dots).
public struct DotMatrixBackground: View {
    let dotColor: Color

    public init(dotColor: Color) {
        self.dotColor = dotColor
    }

    public var body: some View {
        Canvas { ctx, size in
            let spacing: CGFloat = 14
            var y: CGFloat = 7
            while y < size.height {
                var x: CGFloat = 7
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)), with: .color(dotColor))
                    x += spacing
                }
                y += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

/// Mechanical segmented bar for Battery & Bass levels (Nothing Design System Section 2.9).
public struct SegmentedBar: View {
    let filledSegments: Int
    let totalSegments: Int
    let activeColor: Color
    let emptyColor: Color

    public init(filledSegments: Int, totalSegments: Int = 10, activeColor: Color, emptyColor: Color) {
        self.filledSegments = min(max(filledSegments, 0), totalSegments)
        self.totalSegments = totalSegments
        self.activeColor = activeColor
        self.emptyColor = emptyColor
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<totalSegments, id: \.self) { idx in
                Rectangle()
                    .fill(idx < filledSegments ? activeColor : emptyColor)
                    .frame(height: 5)
            }
        }
    }
}

/// Unified Nothing hardware toggle switch (Nothing Red #D71921 when ON, flat monochrome when OFF).
/// Replaces inconsistent macOS blue switches and checkboxes across Settings, Setup, and Notch.
public struct NothingToggleStyle: ToggleStyle {
    let p: NothingPalette

    public init(palette: NothingPalette) {
        self.p = palette
    }

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? p.accent : p.surfaceRaised)
                        .frame(width: 30, height: 17)
                        .overlay(
                            Capsule()
                                .stroke(configuration.isOn ? p.accent : p.borderVisible, lineWidth: 1)
                        )
                    Circle()
                        .fill(configuration.isOn ? Color.white : p.textSecondary)
                        .frame(width: 11, height: 11)
                        .padding(.horizontal, 3)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
        }
    }
}
