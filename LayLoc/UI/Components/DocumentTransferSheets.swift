// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct DocumentImportSheet: UIViewControllerRepresentable {
    public let contentTypes: [UTType]
    public let onPickedURL: (URL) -> Void

    public init(contentTypes: [UTType], onPickedURL: @escaping (URL) -> Void) {
        self.contentTypes = contentTypes
        self.onPickedURL = onPickedURL
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onPickedURL: onPickedURL)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPickedURL: (URL) -> Void
        init(onPickedURL: @escaping (URL) -> Void) { self.onPickedURL = onPickedURL }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPickedURL(first)
            }
        }
    }
}

public struct ShareFileSheet: UIViewControllerRepresentable {
    public let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
