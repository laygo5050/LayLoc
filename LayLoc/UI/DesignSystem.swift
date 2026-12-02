// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public enum LayLocDesign {
    public static let cornerRadiusCard: CGFloat = 26
    public static let cornerRadiusControl: CGFloat = 18
    public static let cornerRadiusPill: CGFloat = 999
    public static let cardPadding: CGFloat = 16

    public static func statusColor(for state: EngineRunState) -> Color {
        switch state {
        case .idle: return .secondary
        case .starting, .reconnecting, .stopping: return .orange
        case .active: return .green
        case .failed: return .red
        }
    }
}

public struct LiquidGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = LayLocDesign.cornerRadiusCard, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let sheen = LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.12 : 0.26),
                Color.clear,
                Color.white.opacity(colorScheme == .dark ? 0.03 : 0.08),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let rim = LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.32 : 0.72),
                Color.white.opacity(0.08),
                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.34),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        if isCapsule {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().fill(sheen).allowsHitTesting(false))
                .overlay(Capsule().strokeBorder(rim, lineWidth: 1).allowsHitTesting(false))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 18, x: 0, y: 8)
                .shadow(color: .black.opacity(0.05), radius: 3, x: 0, y: 1)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.fill(sheen).allowsHitTesting(false))
                .overlay(shape.strokeBorder(rim, lineWidth: 1).allowsHitTesting(false))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 18, x: 0, y: 8)
                .shadow(color: .black.opacity(0.05), radius: 3, x: 0, y: 1)
        }
    }
}

extension View {
    public func liquidGlass(cornerRadius: CGFloat = LayLocDesign.cornerRadiusCard) -> some View {
        modifier(LiquidGlassModifier(cornerRadius: cornerRadius, isCapsule: false))
    }

    public func liquidGlassCapsule() -> some View {
        modifier(LiquidGlassModifier(cornerRadius: LayLocDesign.cornerRadiusPill, isCapsule: true))
    }
}

public struct StatusPill: View {
    public let title: String
    public let systemImage: String
    public let color: Color

    public init(title: String, systemImage: String, color: Color) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.6), radius: 4, x: 0, y: 0)
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlassCapsule()
    }
}

public struct GlassCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(LayLocDesign.cardPadding)
            .liquidGlass(cornerRadius: LayLocDesign.cornerRadiusCard)
    }
}

public struct GlassCircleIcon: View {
    public let systemName: String
    public var tint: Color = .primary

    public init(systemName: String, tint: Color = .primary) {
        self.systemName = systemName
        self.tint = tint
    }

    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .liquidGlassCapsule()
    }
}

public struct LiquidPrimaryButtonStyle: ButtonStyle {
    public let tint: Color

    public init(tint: Color = .accentColor) {
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        let sheen = LinearGradient(
            colors: [
                Color.white.opacity(0.28),
                Color.clear,
                Color.black.opacity(0.08),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        let rim = LinearGradient(
            colors: [
                Color.white.opacity(0.42),
                Color.clear,
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        return configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(tint.opacity(configuration.isPressed ? 0.86 : 0.94), in: Capsule())
            .overlay(Capsule().fill(sheen).allowsHitTesting(false))
            .overlay(Capsule().strokeBorder(rim, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: tint.opacity(0.28), radius: 12, x: 0, y: 5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.78), value: configuration.isPressed)
    }
}
