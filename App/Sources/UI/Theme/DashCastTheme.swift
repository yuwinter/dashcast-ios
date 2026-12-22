import SwiftUI

/// DashCast 深色液态玻璃 + 翠绿光晕视觉系统
enum DashCastTheme {
    static let backgroundTop = Color(red: 0.03, green: 0.05, blue: 0.08)
    static let backgroundBottom = Color(red: 0.05, green: 0.07, blue: 0.11)
    static let cardSurface = Color(red: 0.075, green: 0.095, blue: 0.135)
    static let innerSurface = Color(red: 0.11, green: 0.135, blue: 0.18)
    static let borderStroke = Color.white.opacity(0.085)

    static let emerald = Color(red: 0.08, green: 0.87, blue: 0.61)
    static let emeraldSoft = Color(red: 0.08, green: 0.87, blue: 0.61).opacity(0.14)
    static let emeraldBorder = Color(red: 0.08, green: 0.87, blue: 0.61).opacity(0.55)

    static let browserBlue = Color(red: 0.24, green: 0.54, blue: 0.98)
    static let browserBlueFill = Color(red: 0.08, green: 0.16, blue: 0.30).opacity(0.65)

    static let textPrimary = Color.white
    static let textSecondary = Color(white: 0.56)
    static let textTertiary = Color(white: 0.44)

    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [backgroundTop, backgroundBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// 统一深色微光卡片容器修饰符
struct DashCastCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(DashCastTheme.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(DashCastTheme.borderStroke, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func dashCastCard(cornerRadius: CGFloat = 24, padding: CGFloat = 18) -> some View {
        modifier(DashCastCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}
