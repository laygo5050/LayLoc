// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import MapKit
import SwiftUI

public struct FreehandDrawingOverlay: View {
    public let mapRegion: MKCoordinateRegion
    public let onCommitStroke: ([CLLocationCoordinate2D]) -> Void
    public let onCancel: () -> Void

    @State private var screenPoints: [CGPoint] = []

    public init(
        mapRegion: MKCoordinateRegion,
        onCommitStroke: @escaping ([CLLocationCoordinate2D]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.mapRegion = mapRegion
        self.onCommitStroke = onCommitStroke
        self.onCancel = onCancel
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Canvas { context, _ in
                    guard screenPoints.count >= 2 else { return }
                    var path = Path()
                    path.addLines(screenPoints)
                    context.stroke(path, with: .color(.orange), lineWidth: 4)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            screenPoints.append(value.location)
                        }
                        .onEnded { _ in
                            let coords = screenPoints.map { convertToCoordinate($0, in: geo.size) }
                            onCommitStroke(coords)
                            screenPoints.removeAll()
                        }
                )

                HStack {
                    Text(L10n.tr("trajectory.freehand_hint"))
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button(L10n.tr("common.done"), action: onCancel)
                        .buttonStyle(.borderedProminent)
                        .font(.caption)
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding()
            }
        }
    }

    private func convertToCoordinate(_ pt: CGPoint, in size: CGSize) -> CLLocationCoordinate2D {
        guard size.width > 0, size.height > 0 else { return mapRegion.center }
        let nx = Double(pt.x / size.width) - 0.5
        let ny = 0.5 - Double(pt.y / size.height)
        let lat = mapRegion.center.latitude + ny * mapRegion.span.latitudeDelta
        let lon = mapRegion.center.longitude + nx * mapRegion.span.longitudeDelta
        return CLLocationCoordinate2D(latitude: min(90, max(-90, lat)), longitude: min(180, max(-180, lon)))
    }
}
