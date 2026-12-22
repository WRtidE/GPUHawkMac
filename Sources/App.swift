import AppKit
import SwiftUI
import UserNotifications

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private var mainWindow: NSWindow!
    private var statusItem: NSStatusItem!
    private let model = Workspace()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "GPUHawk"
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingView(rootView: MainView(model: model))
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("GPUHawk.Main")
        mainWindow = window
        buildMenus()
        show()
        model.boot()
    }

    private func buildMenus() {
        let main = NSMenu()
        func section(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            main.addItem(item)
            item.submenu = menu
            return menu
        }
        let app = section("GPUHawk")
        app.addItem(withTitle: "关于 GPUHawk", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 GPUHawk", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 GPUHawk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = section("编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = section("窗口")
        window.addItem(withTitle: "显示 GPUHawk", action: #selector(show), keyEquivalent: "1").target = self
        window.addItem(withTitle: "我的服务器", action: #selector(servers), keyEquivalent: "2").target = self
        window.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        model.statusChanged = { [weak self] in self?.updateStatus() }
        updateStatus()
    }

    private func updateStatus() {
        let menu = NSMenu()
        let status = model.original.map { "等原机 · " + $0.server.gpuText } ?? (model.running ? "\(model.status) · \(model.config.targetText) × \(model.config.count)" : "显示 GPUHawk")
        menu.addItem(withTitle: status, action: #selector(show), keyEquivalent: "").target = self
        if let wallet = model.wallet {
            menu.addItem(withTitle: "\(wallet.label)  \(yuan(wallet.assets))", action: nil, keyEquivalent: "")
            menu.addItem(withTitle: "今日花费  \(model.spendingText)", action: nil, keyEquivalent: "")
        }
        if model.running && !model.submitting {
            menu.addItem(withTitle: "停止监控", action: #selector(stop), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "我的服务器", action: #selector(servers), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开实例控制台", action: #selector(console), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 GPUHawk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.image = NSImage(systemSymbolName: model.running ? "dot.radiowaves.left.and.right" : "cpu", accessibilityDescription: "GPUHawk")
        statusItem.button?.toolTip = "GPUHawk · " + model.status
    }

    @objc func show() {
        NSApp.activate(ignoringOtherApps: true)
        mainWindow.makeKeyAndOrderFront(nil)
    }

    @objc private func stop() { model.stop() }
    @objc private func console() { NSWorkspace.shared.open(consoleURL) }
    @objc private func servers() {
        show()
        guard mainWindow.attachedSheet == nil else { return }
        if model.connected { model.showingServers = true }
        else { model.panel = .login }
    }

    func windowWillClose(_ notification: Notification) {
        model.showingServers = false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.submitting || model.serverCenter.submitting {
            show()
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.sshClipboard.clearPassword()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.show() }
        completionHandler()
    }
}
