// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public enum LayLocDesign {
    public static let cornerRadiusCard: CGFloat = 18
    public static let cornerRadiusPill: CGFloat = 999
    public static let cardPadding: CGFloat = 14

    public static func statusColor(for state: EngineRunState) -> Color {
        switch state {
        case .idle: return .secondary
        case .starting, .reconnecting, .stopping: return .orange
        case .active: return .green
        case .failed: return .red
        }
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
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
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
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: LayLocDesign.cornerRadiusCard, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}
