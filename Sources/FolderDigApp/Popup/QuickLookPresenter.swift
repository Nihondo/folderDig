// MARK: - QuickLookPresenter.swift
// Shows one file or folder in the shared Quick Look panel. The panel looks for its controller
// in the responder chain; AppDelegate answers and forwards to this object.

import AppKit
import Quartz

@MainActor
final class QuickLookPresenter: NSObject {
    static let shared = QuickLookPresenter()

    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        NSApp.activate()
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func beginControl(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.reloadData()
    }

    func endControl(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
    }
}

extension QuickLookPresenter: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        url == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        url as NSURL?
    }
}
