import AppKit
import SwiftUI

@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private var settingsWindow: NSWindow?
    private var detailsWindow: NSWindow?

    func settings(_ model: DashboardModel) {
        let window = settingsWindow ?? makeWindow(SettingsView(model: model), size: NSSize(width: 570, height: 570))
        settingsWindow = window
        show(window, title: model.t("ModelBar 設定", "ModelBar Settings"))
    }

    func details(_ model: DashboardModel) {
        let window = detailsWindow ?? makeWindow(DetailsView(model: model), size: NSSize(width: 1080, height: 630))
        detailsWindow = window
        show(window, title: model.t("ModelBar 詳細監控", "ModelBar Details"))
    }

    private func makeWindow(_ content: some View, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: content)
        window.center()
        return window
    }

    private func show(_ window: NSWindow, title: String) {
        window.title = title
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === detailsWindow { detailsWindow = nil }
        if window === settingsWindow { settingsWindow = nil }
    }
}
