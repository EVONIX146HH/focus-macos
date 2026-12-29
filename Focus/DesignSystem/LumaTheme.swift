import AppKit
import SwiftUI

struct LumaPalette {
    let focus: Color
    let rest: Color
    let ink: Color
    let background: Color
    let surface: Color
    let sidebar: Color
    let border: Color
    let timerFocus: [Color]
    let timerBreak: [Color]

    func accent(for phase: TimerPhase) -> Color { phase == .focus ? focus : rest }
    func timerColors(for phase: TimerPhase) -> [Color] { phase == .focus ? timerFocus : timerBreak }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension LumaTheme {
    func palette(dark: Bool) -> LumaPalette {
        let values: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, [UInt32], [UInt32])
        switch (self, dark) {
        case (.solar, true):
            values = (0xFFBD83, 0x74D7B0, 0xFFF5E9, 0x211B2B, 0x302938, 0x221C2A, 0x463A48, [0x5E3B40, 0x211A2D], [0x285A4B, 0x182B33])
        case (.solar, false):
            values = (0x9E512E, 0x28775F, 0x3C292E, 0xF5ECE6, 0xFFFAF6, 0xF2E7E2, 0xE4D7D0, [0xFFF1D9, 0xE8C1BE], [0xE7F5E9, 0xBCDCCF])
        case (.prism, true):
            values = (0xB3B0FF, 0x7EE1CF, 0xF1F0FF, 0x1C2033, 0x282B40, 0x1D2032, 0x41445F, [0x44427D, 0x172438], [0x225C5A, 0x172A3B])
        case (.prism, false):
            values = (0x5E54BA, 0x217B6C, 0x2C2D4D, 0xEBEDF9, 0xFAFAFF, 0xE8EAF5, 0xD8D9EB, [0xE1DDFF, 0xC8DDE9], [0xE2F8F3, 0xB8DEDE])
        case (.beam, true):
            values = (0x82DDFF, 0x96D6AE, 0xEAF1F5, 0x1D252B, 0x252D34, 0x1B2228, 0x39434A, [0x2B3841, 0x171F26], [0x2C4539, 0x192829])
        case (.beam, false):
            values = (0x1B729A, 0x397D59, 0x23333D, 0xEAF0F3, 0xFAFCFD, 0xE1E9ED, 0xD3DCE2, [0xF4F8FA, 0xD6E5EC], [0xEEF5EF, 0xD3E5D9])
        }
        return LumaPalette(focus: Color(rgb: values.0), rest: Color(rgb: values.1), ink: Color(rgb: values.2),
                           background: Color(rgb: values.3), surface: Color(rgb: values.4), sidebar: Color(rgb: values.5),
                           border: Color(rgb: values.6), timerFocus: values.7.map(Color.init(rgb:)),
                           timerBreak: values.8.map(Color.init(rgb:)))
    }

    func statusColor(phase: TimerPhase, state: TimerRunState) -> NSColor {
        if state == .paused { return NSColor(rgb: 0x555861) }
        switch (self, phase) {
        case (.solar, .focus): return NSColor(rgb: 0x965039)
        case (.solar, _): return NSColor(rgb: 0x32634F)
        case (.prism, .focus): return NSColor(rgb: 0x5549A5)
        case (.prism, _): return NSColor(rgb: 0x24665B)
        case (.beam, .focus): return NSColor(rgb: 0x275972)
        case (.beam, _): return NSColor(rgb: 0x3B644A)
        }
    }


}

private struct LumaThemeKey: EnvironmentKey {
    static let defaultValue = LumaTheme.solar
}

extension EnvironmentValues {
    var lumaTheme: LumaTheme {
        get { self[LumaThemeKey.self] }
        set { self[LumaThemeKey.self] = newValue }
    }
}

struct LumaThemeHost<Content: View>: View {
    let preferences: PreferencesStore
    let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(preferences: PreferencesStore, @ViewBuilder content: () -> Content) {
        self.preferences = preferences
        self.content = content()
    }

    var body: some View {
        let theme = preferences.value.theme
        content
            .environment(\.lumaTheme, theme)
            .tint(theme.palette(dark: colorScheme == .dark).focus)
    }
}

/// Align labels and values without relying on the system Form's gray background.
struct LumaLabelStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 14) {
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 10)
            configuration.content
        }
    }
}

/// The Solar mark is shared by every theme. The icon generator uses the same normalized geometry.
struct LumaMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.5, 0.05))
        path.addQuadCurve(to: point(0.95, 0.5), control: point(0.58, 0.4))
        path.addQuadCurve(to: point(0.5, 0.95), control: point(0.58, 0.6))
        path.addQuadCurve(to: point(0.05, 0.5), control: point(0.42, 0.6))
        path.addQuadCurve(to: point(0.5, 0.05), control: point(0.42, 0.4))
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: rect.minX + 0.73 * rect.width, y: rect.minY + 0.17 * rect.height,
                                   width: 0.1 * rect.width, height: 0.1 * rect.height))
        return path
    }
}

struct ThemePreview: View {
    let theme: LumaTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        HStack(spacing: 8) {
            LumaMark().fill(palette.focus).padding(5)
                .frame(width: 29, height: 29)
                .background(LinearGradient(colors: palette.timerFocus, startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8))
            Text(theme.title).font(.subheadline.weight(.medium))
            Spacer(minLength: 4)
            Circle().fill(palette.focus).frame(width: 9, height: 9)
            Circle().fill(palette.rest).frame(width: 9, height: 9)
        }
    }
}
