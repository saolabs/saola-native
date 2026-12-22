import SwiftUI

public extension Color {
    /// Màu sRGB theo thang CSS (0–255) và alpha 0–1; compiler sinh từ `#rrggbb`, `rgb()`, `color-mix()`…
    static func sao(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }

    /// Màu đổi theo chế độ sáng/tối của hệ thống, tương đương `@media (prefers-color-scheme: dark)` của CSS.
    static func sao(light: Color, dark: Color) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light) })
        #else
        return light
        #endif
    }
}

/// `<input type="checkbox">`: ô vuông đúng cỡ CSS như web, thay cho công tắc mặc định của SwiftUI (rộng 51pt, đè lên chữ).
public struct SaolaCheckboxStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
