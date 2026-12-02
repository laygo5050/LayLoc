// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import AVFoundation
import SwiftUI
import UIKit

public struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    public let onScanned: (String) -> Void

    @State private var authStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var cameraError: String?

    public init(onScanned: @escaping (String) -> Void) {
        self.onScanned = onScanned
    }

    public var body: some View {
        NavigationStack {
            Group {
                if AVCaptureDevice.default(for: .video) == nil {
                    unavailableView(message: L10n.tr("pair.qr.no_camera"))
                } else if authStatus == .denied || authStatus == .restricted {
                    unavailableView(message: L10n.tr("pair.qr.camera_denied"))
                } else if let cameraError {
                    unavailableView(message: cameraError)
                } else if authStatus == .authorized {
                    ZStack(alignment: .bottom) {
                        QRScannerRepresentable(
                            onCodeScanned: { code in
                                onScanned(code)
                                dismiss()
                            },
                            onError: { err in
                                cameraError = err
                            }
                        )
                        .ignoresSafeArea()

                        Text(L10n.tr("pair.qr.hint"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 32)
                    }
                } else {
                    ProgressView(L10n.tr("pair.qr.requesting_camera"))
                }
            }
            .navigationTitle(L10n.tr("pair.qr.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.close")) { dismiss() }
                }
            }
            .task {
                if authStatus == .notDetermined {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    authStatus = granted ? .authorized : .denied
                }
            }
        }
    }

    private func unavailableView(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCodeScanned: onCodeScanned, onError: onError)
    }

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.coordinator = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let onCodeScanned: (String) -> Void
        let onError: (String) -> Void
        private var didDeliver = false

        init(onCodeScanned: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
            self.onCodeScanned = onCodeScanned
            self.onError = onError
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  readable.type == .qr,
                  let value = readable.stringValue,
                  !value.isEmpty else {
                return
            }

            Task { @MainActor [weak self] in
                guard let self, !self.didDeliver else { return }
                self.didDeliver = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.onCodeScanned(value)
            }
        }
    }
}

private final class QRScannerViewController: UIViewController {
    weak var coordinator: QRScannerRepresentable.Coordinator?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sessionQueue = DispatchQueue(label: "dev.layloc.qrscanner.session")
    private var isConfigured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSessionIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [session] in
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [session] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configureSessionIfNeeded() {
        guard !isConfigured else { return }
        guard let device = AVCaptureDevice.default(for: .video) else {
            coordinator?.onError(L10n.tr("pair.qr.no_camera"))
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
            } else {
                coordinator?.onError(L10n.tr("pair.qr.no_camera"))
                return
            }

            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(coordinator, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)
            previewLayer = layer
            isConfigured = true
        } catch {
            coordinator?.onError(error.localizedDescription)
        }
    }
}
