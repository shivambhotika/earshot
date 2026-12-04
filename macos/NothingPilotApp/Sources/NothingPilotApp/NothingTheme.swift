import SwiftUI

/// Nothing-inspired monochrome + red-dot design tokens.
public enum NothingTheme {
    public static let obsidian = Color(red: 0.04, green: 0.04, blue: 0.04)
    public static let surface = Color(red: 0.09, green: 0.09, blue: 0.10)
    public static let surfaceElevated = Color(red: 0.14, green: 0.14, blue: 0.16)
    public static let border = Color.white.opacity(0.10)
    public static let textPrimary = Color(red: 0.96, green: 0.96, blue: 0.96)
    public static let textSecondary = Color.white.opacity(0.55)
    public static let nothingRed = Color(red: 0.843, green: 0.098, blue: 0.129) // #D71921
    public static let safeGreen = Color(red: 0.22, green: 0.82, blue: 0.48)
    public static let amber = Color(red: 0.96, green: 0.68, blue: 0.18)

    public static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    public static func dotHeader(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .monospaced)
    }
}

/// Subtle dot-matrix divider evoking Nothing OS.
public struct DotDivider: View {
    public init() {}
    public var body: some View {
        Rectangle()
            .fill(NothingTheme.border)
            .frame(height: 1)
    }
}
