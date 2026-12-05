import SwiftUI

// MARK: - 领驭 900 (LynkPulse) · Aurora Tech Design System

enum AuroraPalette {
    static let cyan = Color(red: 0.08, green: 0.88, blue: 0.82)
    static let electricBlue = Color(red: 0.16, green: 0.62, blue: 1.00)
    static let amber = Color(red: 1.00, green: 0.62, blue: 0.16)
    static let gold = Color(red: 1.00, green: 0.80, blue: 0.28)
    static let emerald = Color(red: 0.18, green: 0.90, blue: 0.56)
    static let violet = Color(red: 0.54, green: 0.42, blue: 1.00)

    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.03, green: 0.13, blue: 0.20),
            Color(red: 0.05, green: 0.21, blue: 0.29),
            Color(red: 0.06, green: 0.11, blue: 0.22)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let evGradient = LinearGradient(
        colors: [cyan, electricBlue],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let fuelGradient = LinearGradient(
        colors: [amber, gold],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let buttonGradient = LinearGradient(
        colors: [Color(red: 0.04, green: 0.66, blue: 0.65), Color(red: 0.10, green: 0.48, blue: 0.82)],
        startPoint: .leading,
        endPoint: .trailing
    )
}

struct AuroraCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    var accent: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        (accent ?? AuroraPalette.cyan).opacity(colorScheme == .dark ? 0.09 : 0.04),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                (accent ?? AuroraPalette.cyan).opacity(colorScheme == .dark ? 0.28 : 0.14),
                                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05),
                radius: colorScheme == .dark ? 10 : 8,
                x: 0,
                y: 4
            )
    }
}

extension View {
    func auroraCard(cornerRadius: CGFloat = 18, accent: Color? = nil) -> some View {
        modifier(AuroraCardModifier(cornerRadius: cornerRadius, accent: accent))
    }
}

struct AuroraIconBadge: View {
    let systemImage: String
    let colors: [Color]
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 12

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .shadow(color: (colors.first ?? .teal).opacity(0.32), radius: 6, x: 0, y: 3)
    }
}

struct AuroraStatusPill: View {
    let text: String
    let tint: Color
    var showDot: Bool = true
    var darkSurface: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .shadow(color: tint.opacity(0.8), radius: 3)
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(darkSurface ? .white : tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            (darkSurface ? tint.opacity(0.28) : tint.opacity(0.14)),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(tint.opacity(darkSurface ? 0.55 : 0.28), lineWidth: 0.8)
        )
    }
}

/// Signature slim luminous horizon lightbar inspired by Lynk & Co 900 exterior LED signature.
struct AuroraLightbarAccent: View {
    var body: some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        AuroraPalette.cyan.opacity(0.05),
                        AuroraPalette.cyan.opacity(0.95),
                        Color.white.opacity(0.92),
                        AuroraPalette.electricBlue.opacity(0.85),
                        AuroraPalette.electricBlue.opacity(0.05)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 2.5)
            .shadow(color: AuroraPalette.cyan.opacity(0.75), radius: 6, x: 0, y: 0)
    }
}
