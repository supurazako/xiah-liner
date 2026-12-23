import AppKit
import XiahLinerCore

public final class AppDelegate: NSObject, NSApplicationDelegate {

    private var windowController: MainWindowController?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()
        ImageCache.shared.pruneOlderThan(60 * 60 * 24 * 30)

        let workspace = loadWorkspace()
        let controller = MainWindowController(workspace: workspace)
        windowController = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        windowController?.saveAll()
    }

    // MARK: - Workspace

    private func loadWorkspace() -> Workspace {
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: "workspacePath"), FileManager.default.fileExists(atPath: path) {
            return Workspace(rootURL: URL(fileURLWithPath: path))
        }
        let workspace = Workspace.prepareDefaultWorkspace()
        defaults.set(workspace.rootURL.path, forKey: "workspacePath")
        return workspace
    }

    @objc private func openWorkspace(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "開く"
        panel.message = "XiahLiner のワークスペースにするフォルダを選択してください"
        if panel.runModal() == .OK, let url = panel.url {
            let canonical = Workspace.canonicalURL(url)
            UserDefaults.standard.set(canonical.path, forKey: "workspacePath")
            windowController?.setWorkspace(Workspace(rootURL: canonical))
        }
    }

    @objc private func showHelp(_ sender: Any?) {
        windowController?.openHelpFromMenu()
    }

    @objc private func toggleSidebar(_ sender: Any?) {
        windowController?.toggleSidebarFromMenu()
    }

    @objc private func increaseFontSize(_ sender: Any?) {
        windowController?.increaseFontSizeFromMenu()
    }

    @objc private func decreaseFontSize(_ sender: Any?) {
        windowController?.decreaseFontSizeFromMenu()
    }

    @objc private func resetFontSize(_ sender: Any?) {
        windowController?.resetFontSizeFromMenu()
    }

    // MARK: - Tabs

    @objc private func newTab(_ sender: Any?) {
        windowController?.newTabFromMenu()
    }

    @objc private func closeTab(_ sender: Any?) {
        windowController?.closeTabOrWindowFromMenu()
    }

    @objc private func nextTab(_ sender: Any?) {
        windowController?.switchTabFromMenu(offset: 1)
    }

    @objc private func previousTab(_ sender: Any?) {
        windowController?.switchTabFromMenu(offset: -1)
    }

    @objc private func selectTab(_ sender: NSMenuItem) {
        windowController?.selectTabFromMenu(index: sender.tag - 1)
    }

    // MARK: - Menu

    private func buildMenu() {
        let mainMenu = NSMenu()

        // Application menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "XiahLiner について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "XiahLiner を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "ほかを隠す", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "すべてを表示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "XiahLiner を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File menu
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "ファイル")
        fileItem.submenu = fileMenu
        let openWorkspaceItem = fileMenu.addItem(withTitle: "ワークスペースを開く…", action: #selector(openWorkspace(_:)), keyEquivalent: "O")
        openWorkspaceItem.keyEquivalentModifierMask = [.command, .shift]
        openWorkspaceItem.target = self
        fileMenu.addItem(.separator())
        let closeWindowItem = fileMenu.addItem(withTitle: "ウインドウを閉じる", action: Selector(("performClose:")), keyEquivalent: "W")
        closeWindowItem.keyEquivalentModifierMask = [.command, .shift]

        // Edit menu
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "編集")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "元に戻す", action: Selector(("performUndo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "やり直す", action: Selector(("performRedo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: Selector(("selectAll:")), keyEquivalent: "a")

        // Tab menu
        let tabItem = NSMenuItem()
        mainMenu.addItem(tabItem)
        let tabMenu = NSMenu(title: "タブ")
        tabItem.submenu = tabMenu
        let newTabItem = tabMenu.addItem(withTitle: "新しいタブ", action: #selector(newTab(_:)), keyEquivalent: "t")
        newTabItem.target = self
        let closeTabItem = tabMenu.addItem(withTitle: "タブを閉じる", action: #selector(closeTab(_:)), keyEquivalent: "w")
        closeTabItem.target = self
        tabMenu.addItem(.separator())
        let nextTabItem = tabMenu.addItem(withTitle: "次のタブ", action: #selector(nextTab(_:)), keyEquivalent: "]")
        nextTabItem.keyEquivalentModifierMask = [.command, .shift]
        nextTabItem.target = self
        let previousTabItem = tabMenu.addItem(withTitle: "前のタブ", action: #selector(previousTab(_:)), keyEquivalent: "[")
        previousTabItem.keyEquivalentModifierMask = [.command, .shift]
        previousTabItem.target = self
        tabMenu.addItem(.separator())
        for number in 1...9 {
            let item = tabMenu.addItem(withTitle: "タブ\(number)", action: #selector(selectTab(_:)), keyEquivalent: "\(number)")
            item.tag = number
            item.target = self
        }

        // View menu
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "表示")
        viewItem.submenu = viewMenu
        let sidebarItem = viewMenu.addItem(withTitle: "サイドバーの表示を切り替え", action: #selector(toggleSidebar(_:)), keyEquivalent: "B")
        sidebarItem.keyEquivalentModifierMask = [.command, .shift]
        sidebarItem.target = self
        viewMenu.addItem(.separator())
        let biggerFontItem = viewMenu.addItem(withTitle: "文字を大きく", action: #selector(increaseFontSize(_:)), keyEquivalent: "=")
        biggerFontItem.keyEquivalentModifierMask = [.command]
        biggerFontItem.target = self
        let smallerFontItem = viewMenu.addItem(withTitle: "文字を小さく", action: #selector(decreaseFontSize(_:)), keyEquivalent: "-")
        smallerFontItem.keyEquivalentModifierMask = [.command]
        smallerFontItem.target = self
        let resetFontItem = viewMenu.addItem(withTitle: "標準の文字サイズ", action: #selector(resetFontSize(_:)), keyEquivalent: "0")
        resetFontItem.keyEquivalentModifierMask = [.command]
        resetFontItem.target = self
        viewMenu.addItem(.separator())
        let helpItem = viewMenu.addItem(withTitle: "キー一覧（ヘルプ）", action: #selector(showHelp(_:)), keyEquivalent: "H")
        helpItem.keyEquivalentModifierMask = [.command, .shift]
        helpItem.target = self
        let fullScreenItem = viewMenu.addItem(withTitle: "フルスクリーン", action: Selector(("toggleFullScreen:")), keyEquivalent: "f")
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]

        // Window menu
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "ウインドウ")
        windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "最小化", action: Selector(("performMiniaturize:")), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "拡大/縮小", action: Selector(("performZoom:")), keyEquivalent: "")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
