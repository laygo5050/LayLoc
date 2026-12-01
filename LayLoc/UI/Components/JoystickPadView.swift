// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public struct JoystickPadView: View {
    @ObservedObject public var controller: JoystickController
    public let onActivateMotion: () -> Void
    public let onClose: () -> Void

    @State private var knobOffset: CGSize = .zero
    private let padRadius: CGFloat = 56

    public init(
        controller: JoystickController,
        onActivateMotion: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.controller = controller
        self.onActivateMotion = onActivateMotion
        self.onClose = onClose
    }

    public var body: some View {
        GlassCard {
            VStack(spacing: 10) {
                HStack {
                    Label(L10n.tr("joystick.title"), systemImage: "gamecontroller.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(GeodesicMath.formatDistance(controller.totalDistanceMeters))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(L10n.tr("common.close"))
                }

                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .strokeBorder(.secondary.opacity(0.35), lineWidth: 2)
                            .background(Circle().fill(.thinMaterial))
                            .frame(width: padRadius * 2, height: padRadius * 2)

                        Text("N").font(.caption2.bold()).offset(y: -padRadius + 10)
                        Text("S").font(.caption2.bold()).offset(y: padRadius - 10)
                        Text("W").font(.caption2.bold()).offset(x: -padRadius + 10)
                        Text("E").font(.caption2.bold()).offset(x: padRadius - 10)

                        Circle()
                            .fill(controller.isPaused ? Color.orange : Color.accentColor)
                            .frame(width: 34, height: 34)
                            .offset(knobOffset)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let dx = value.translation.width
                                        let dy = value.translation.height
                                        let dist = min(padRadius - 17, hypot(dx, dy))
                                        let angleRad = atan2(dy, dx)
                                        knobOffset = CGSize(width: cos(angleRad) * dist, height: sin(angleRad) * dist)
                                        let mag = Double(dist / (padRadius - 17))
                                        // Screen dy points down; convert to compass bearing (0° = North, 90° = East)
                                        let bearing = (atan2(dx, -dy) * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
                                        controller.setVector(magnitude: mag, headingDegrees: bearing)
                                        onActivateMotion()
                                    }
                                    .onEnded { _ in
                                        withAnimation(.spring(response: 0.25)) {
                                            knobOffset = .zero
                                        }
                                        controller.setVector(magnitude: 0, headingDegrees: controller.headingDegrees)
                                    }
                            )
                    }
                    .accessibilityLabel(L10n.tr("joystick.pad_accessibility"))

                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(format: "%@: %.0f°", L10n.tr("joystick.heading"), controller.headingDegrees))
                            .font(.caption.monospacedDigit())
                        Text(String(format: "%@: %.1f m/s", L10n.tr("joystick.speed"), controller.maxSpeedMps))
                            .font(.caption.monospacedDigit())
                        Slider(value: $controller.maxSpeedMps, in: 0.5...30.0, step: 0.5)

                        HStack(spacing: 6) {
                            ForEach(MovementSpeedPreset.allCases) { preset in
                                Button(L10n.tr(preset.localizationKey)) {
                                    controller.maxSpeedMps = preset.defaultSpeedMps
                                }
                                .font(.caption2)
                                .buttonStyle(.bordered)
                            }
                        }

                        HStack(spacing: 8) {
                            Button(controller.isPaused ? L10n.tr("common.resume") : L10n.tr("common.pause")) {
                                controller.setPaused(!controller.isPaused)
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)

                            Button(L10n.tr("common.stop")) {
                                knobOffset = .zero
                                controller.stop()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }
}
