import AppKit
import SwiftUI

@main
@MainActor
final class CodexQuotaMonitorApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let store = QuotaMonitorStore()
    private lazy var details = NSHostingController(rootView: panel())

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = CodexQuotaMonitorApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 纯菜单栏应用没有默认编辑菜单，给安全输入框提供粘贴和全选快捷键。
        let mainMenu = NSMenu()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        mainMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = mainMenu

        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggleDetails(_:))
        statusItem.button?.imageScaling = .scaleNone
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = details
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wokeUp(_:)), name: NSWorkspace.didWakeNotification, object: nil
        )
        store.onUpdate = { [weak self] in self?.renderStatus() }
        store.start()
    }

    private func panel() -> QuotaDetailsView {
        QuotaDetailsView(store: store) { [weak self] size in
            guard let self, size.width > 0, size.height > 0 else { return }
            if self.popover.contentSize != size { self.popover.contentSize = size }
        }
    }

    @objc private func toggleDetails(_ button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(button)
        } else {
            store.checkIntegrations()
            popover.contentSize = details.view.fittingSize
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let window = details.view.window {
                window.makeKey()
                window.makeFirstResponder(nil)
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // 丢弃设置页面的临时输入和上次浏览的平台。
        details = NSHostingController(rootView: panel())
        popover.contentViewController = details
    }

    @objc private func wokeUp(_ notification: Notification) {
        store.start()
    }

    private func renderStatus() {
        guard let button = statusItem.button else { return }
        let id = store.pinned
        let state = store.state(id)
        let group = store.group(id)
        let label = id == .antigravity ? [id.rawValue, group?.name].compactMap { $0 }.joined(separator: " · ") : id.rawValue
        let display = store.display(id)
        let value: String
        if id.showsMoney {
            let wallet = state.snapshot?.wallet
            let amount = state.snapshot?.aliyunBalance?.displayAvailable ?? wallet?.primary?.displayTotal ?? "—"
            let hint = state.needsKey ? "请添加 API Key" : state.error
            button.image = nil
            button.imagePosition = .noImage
            button.title = state.error == nil ? amount : "\(amount) !"
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            statusItem.length = NSStatusItem.variableLength
            let availability = id == .qwen ? "阿里云账户可用额度" : wallet.map { $0.isAvailable ? "可用" : "余额不足" }
            value = [amount, hint ?? availability, display.spokenRemark].compactMap { $0 }.joined(separator: "，")
        } else {
            statusItem.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = DualSignalIcon.image(for: display)
            if let connection = state.snapshot?.claudeState, connection != .ready {
                value = connection.message
            } else {
                value = display.accessibilityValue
            }
        }
        button.setAccessibilityLabel(label)
        button.setAccessibilityValue(value)
        button.toolTip = label + "\n" + value
    }
}
