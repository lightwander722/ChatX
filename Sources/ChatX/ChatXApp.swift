import SwiftUI

@main
struct ChatXApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = ChatXApplicationDelegate()
        application.delegate = delegate
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class ChatXApplicationDelegate: NSObject, NSApplicationDelegate {
    private let store = LocalStore()
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        installEditMenu(on: NSApp)
        window.title = "ChatX"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.sharingType = .readOnly
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 980, height: 680)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(store))
        window.center()
        window.makeKeyAndOrderFront(nil)
        mainWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installEditMenu(on application: NSApplication) {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu

        for (title, action, key, modifiers) in [
            ("撤销", #selector(UndoManager.undo), "z", NSEvent.ModifierFlags.command),
            ("重做", #selector(UndoManager.redo), "z", [.command, .shift]),
            ("剪切", #selector(NSText.cut(_:)), "x", .command),
            ("复制", #selector(NSText.copy(_:)), "c", .command),
            ("粘贴", #selector(NSText.paste(_:)), "v", .command),
            ("全选", #selector(NSText.selectAll(_:)), "a", .command)
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = nil
            editMenu.addItem(item)
        }

        application.mainMenu = mainMenu
        mainMenu.addItem(editItem)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { mainWindow?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
