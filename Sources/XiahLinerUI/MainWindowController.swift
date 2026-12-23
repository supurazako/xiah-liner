import AppKit
import XiahLinerCore
import XiahLinerEditor

final class MainWindowController: NSWindowController, NSWindowDelegate, OutlineEditorDelegate, NSSplitViewDelegate {

    private var workspace: Workspace
    private var sessions: [URL: DocumentSession] = [:]

    private let rootView = NSView()
    private let rightArea = RightAreaView(frame: .zero)
    private let sidebarDivider = SidebarDividerView(frame: .zero)
    private let sidebarController = SidebarViewController()
    private let statusBar = StatusBarView()

    /// Window-level tabs. Each tab owns its own pane split view, zoom state and help pane.
    private var tabs: [TabState] = []
    private var activeTabIndex: Int = 0
    private var isSidebarCollapsed = false
    /// Width of the sidebar when it is visible (remembered across collapse / restore and drags).
    private var sidebarWidth: CGFloat = 220

    /// Persists the tab / pane / zoom / sidebar / window layout per workspace.
    private let stateStore: WorkspaceStateStore
    private var stateSaveWorkItem: DispatchWorkItem?

    private var activeTab: TabState { tabs[min(max(activeTabIndex, 0), tabs.count - 1)] }

    // The following forward to the active tab so that pane code can stay unchanged.
    private var panes: [PaneController] {
        get { activeTab.panes }
        set { activeTab.panes = newValue }
    }
    private var activePane: PaneController? {
        get { activeTab.activePane }
        set { activeTab.activePane = newValue }
    }
    private var helpPane: PaneController? {
        get { activeTab.helpPane }
        set { activeTab.helpPane = newValue }
    }
    private var paneSplitView: NSSplitView { activeTab.splitView }

    // MARK: - Init

    init(workspace: Workspace, stateStore: WorkspaceStateStore = WorkspaceStateStore()) {
        self.workspace = workspace
        self.stateStore = stateStore
        let savedState = stateStore.load(for: workspace)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "XiahLiner — \(workspace.rootURL.lastPathComponent)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 480)

        // Restore the saved window frame when it is still (mostly) on a connected screen.
        var restoredFrame = false
        if let savedFrame = savedState?.windowFrame, savedFrame.count == 4 {
            let rect = NSRect(
                x: savedFrame[0],
                y: savedFrame[1],
                width: max(savedFrame[2], 780),
                height: max(savedFrame[3], 480)
            )
            let onScreen = NSScreen.screens.contains { screen in
                let intersection = rect.intersection(screen.visibleFrame)
                return !intersection.isNull && intersection.width >= 200 && intersection.height >= 120
            }
            if onScreen {
                window.setFrame(rect, display: false)
                restoredFrame = true
            }
        }
        if !restoredFrame {
            // Center on the screen that currently contains the mouse cursor (falls back to the primary screen).
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.screens.first
            if let visible = screen?.visibleFrame {
                let size = NSSize(width: min(1240, visible.width - 40), height: min(800, visible.height - 40))
                window.setFrame(NSRect(
                    x: visible.midX - size.width / 2,
                    y: visible.midY - size.height / 2,
                    width: size.width,
                    height: size.height
                ), display: false)
            } else {
                window.center()
            }
        }

        // Sidebar layout from the saved state (applied before the first layout pass).
        if let savedWidth = savedState?.sidebarWidth, savedWidth > 0 {
            sidebarWidth = max(150, CGFloat(savedWidth))
        }
        if let savedCollapsed = savedState?.sidebarCollapsed {
            isSidebarCollapsed = savedCollapsed
        }
        // Restore the outline font size before rows are built.
        Theme.setBodyFontSize(CGFloat(savedState?.bodyFontSize ?? Double(Theme.defaultBodyFontSize)))

        super.init(window: window)
        window.delegate = self
        buildInterface()
        sidebarController.reload(workspace: workspace)
        layoutRoot()
        let restored = savedState.map { restoreState($0) } ?? false
        if !restored {
            openInitialDocument()
        }
        layoutRoot()
        if restored {
            statusBar.showMessage("前回のタブ構成を復元しました")
        }
        DispatchQueue.main.async { [weak self] in
            self?.layoutRoot()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Interface

    private func buildInterface() {
        guard let window else { return }
        rootView.frame = window.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 1240, height: 800)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView

        // The sidebar, its 1pt draggable divider and the tab/pane area are laid out manually in
        // `layoutRoot()`. (An NSSplitView for this outer split could not be collapsed reliably.)
        let sidebarView = sidebarController.view
        sidebarView.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        sidebarDivider.frame = NSRect(x: 220, y: 0, width: 1, height: 600)
        rightArea.frame = NSRect(x: 221, y: 0, width: 800, height: 600)
        rootView.addSubview(sidebarView)
        rootView.addSubview(sidebarDivider)
        rootView.addSubview(rightArea)
        rootView.addSubview(statusBar)

        sidebarDivider.currentWidth = { [weak self] in self?.sidebarWidth ?? 220 }
        sidebarDivider.onDrag = { [weak self] proposed in self?.setSidebarWidth(proposed) }
        sidebarDivider.onDoubleClick = { [weak self] in self?.toggleSidebar() }

        sidebarController.onOpenDocument = { [weak self] document in
            self?.openDocumentFromSidebar(document)
        }

        rightArea.tabBar.onSelect = { [weak self] index in
            self?.switchTab(to: index)
        }
        rightArea.tabBar.onClose = { [weak self] index in
            self?.closeTab(at: index)
        }
        rightArea.tabBar.onNew = { [weak self] in
            self?.newTab(target: nil)
        }

        statusBar.onContentHeightChange = { [weak self] in
            self?.layoutRoot()
        }
        statusBar.completionProvider = { [weak self] text in
            self?.completions(for: text) ?? []
        }
        layoutRoot()
    }

    // MARK: - Prompt completion (Tab in `:`)

    /// Completes command names (`:pw` -> `:pwd`) and FS-like paths (`:cd /wel` -> `:cd /welcome/...`).
    private func completions(for text: String) -> [String] {
        let body = text.drop(while: { $0 == " " })
        guard !body.isEmpty else { return [] }

        if !body.contains(" ") {
            let prefix = body.lowercased()
            return Keymap.commands
                .map(\.name)
                .filter { $0.hasPrefix(prefix) }
                .sorted()
        }

        let parts = body.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
        let command = parts[0].lowercased()
        let argument = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
        let lowered = argument.lowercased()
        let base = command + " "

        if command == "touch" || command == "mkdir" {
            return workspaceEntryCompletions(for: command, argument: argument).map { base + $0 }
        }

        guard ["cd", "e", "vsplit", "split", "tabnew"].contains(command) else { return [] }
        return allPathsForCompletion()
            .filter { $0.lowercased().hasPrefix(lowered) }
            .sorted()
            .map { base + $0 }
    }

    /// Completes existing folders (with a trailing `/`) and documents for `:touch` / `:mkdir`.
    private func workspaceEntryCompletions(for command: String, argument: String) -> [String] {
        let lowered = argument.lowercased()
        let wantsLeadingSlash = argument.hasPrefix("/")
        var candidates: [String] = []
        for directory in workspace.directoryPaths() where directory.lowercased().hasPrefix(lowered) {
            candidates.append(directory + "/")
        }
        if command == "touch" {
            for document in workspace.documentRefs() where document.relativePath.lowercased().hasPrefix(lowered) {
                candidates.append(document.relativePath)
            }
        }
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0).inserted }.sorted()
        if wantsLeadingSlash {
            return unique.map { "/" + $0 }
        }
        return unique
    }

    /// Every addressable path in the workspace: document paths and node paths under them.
    private func allPathsForCompletion() -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func append(_ path: String) {
            if seen.insert(path).inserted { result.append(path) }
        }
        for documentRef in workspace.documentRefs() {
            let documentPath = "/" + documentRef.relativePath
            append(documentPath)
            let text = (try? String(contentsOf: documentRef.url, encoding: .utf8)) ?? ""
            let document = MarkdownDocument.parse(text)
            func walk(_ nodes: [Node], prefix: String) {
                for node in nodes {
                    let title = PathResolver.sanitizeTitle(node.displayTitle)
                    let path = prefix + "/" + title
                    append(path)
                    walk(node.children, prefix: path)
                }
            }
            walk(document.nodes, prefix: documentPath)
        }
        return result
    }

    /// Manual frame layout for the window chrome: the status bar grows when the which-key
    /// popup or the command line is visible; the sidebar (when visible), its divider and the
    /// tab/pane area fill the remaining space.
    private func layoutRoot() {
        let width = rootView.bounds.width
        let height = rootView.bounds.height
        guard width > 0, height > 0 else { return }
        let statusHeight = min(max(statusBar.preferredHeight, 28), height * 0.6)
        statusBar.frame = NSRect(x: 0, y: 0, width: width, height: statusHeight)
        let contentHeight = max(0, height - statusHeight)
        let sidebarView = sidebarController.view
        if isSidebarCollapsed {
            sidebarView.isHidden = true
            sidebarDivider.isHidden = true
            rightArea.frame = NSRect(x: 0, y: statusHeight, width: width, height: contentHeight)
        } else {
            sidebarView.isHidden = false
            sidebarDivider.isHidden = false
            let effectiveWidth = effectiveSidebarWidth(for: width)
            sidebarView.frame = NSRect(x: 0, y: statusHeight, width: effectiveWidth, height: contentHeight)
            sidebarDivider.frame = NSRect(x: effectiveWidth, y: statusHeight, width: 1, height: contentHeight)
            rightArea.frame = NSRect(
                x: effectiveWidth + 1,
                y: statusHeight,
                width: max(0, width - effectiveWidth - 1),
                height: contentHeight
            )
        }
        // Lay out the tab bar / pane container and keep the active tab's split view filling it.
        rightArea.needsLayout = true
        rightArea.layoutSubtreeIfNeeded()
        if !tabs.isEmpty {
            activeTab.splitView.frame = rightArea.paneContainer.bounds
        }
    }

    private func effectiveSidebarWidth(for totalWidth: CGFloat) -> CGFloat {
        let maxWidth = max(150, totalWidth - 420)
        return max(150, min(sidebarWidth, maxWidth))
    }

    private func setSidebarWidth(_ proposed: CGFloat) {
        let maxWidth = max(150, rootView.bounds.width - 420)
        sidebarWidth = max(150, min(proposed, maxWidth))
        layoutRoot()
    }

    func windowDidResize(_ notification: Notification) {
        layoutRoot()
    }

    // MARK: - NSSplitViewDelegate (pane split views inside tabs)

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        260 * CGFloat(dividerIndex + 1)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let remaining = splitView.subviews.count - 1 - dividerIndex
        return splitView.bounds.width - 260 * CGFloat(max(remaining, 0))
    }

    // MARK: - Font size

    func increaseFontSizeFromMenu() {
        Theme.increaseBodyFontSize()
        applyFontSizeChange()
    }

    func decreaseFontSizeFromMenu() {
        Theme.decreaseBodyFontSize()
        applyFontSizeChange()
    }

    func resetFontSizeFromMenu() {
        Theme.resetBodyFontSize()
        applyFontSizeChange()
    }

    private func applyFontSizeChange() {
        for tab in tabs {
            for pane in tab.panes {
                pane.editor?.fontSizeDidChange()
            }
        }
        statusBar.showMessage("文字サイズ: \(Int(Theme.bodyFontSize.rounded()))pt")
        scheduleStateSave()
    }

    // MARK: - Sidebar

    func toggleSidebarFromMenu() {
        toggleSidebar()
    }

    /// Collapses or restores the left file list. The previous width is remembered.
    func toggleSidebar() {
        isSidebarCollapsed.toggle()
        layoutRoot()
    }

    // MARK: - Workspace & sessions

    func setWorkspace(_ newWorkspace: Workspace) {
        endEditingModesInActiveTab()
        saveAll()
        statusBar.dismissPromptIfNeeded()
        for tab in tabs {
            for pane in tab.panes {
                pane.view.removeFromSuperview()
            }
            tab.splitView.removeFromSuperview()
        }
        tabs.removeAll()
        activeTabIndex = 0
        sessions.removeAll()
        workspace = newWorkspace
        window?.title = "XiahLiner — \(workspace.rootURL.lastPathComponent)"
        sidebarController.reload(workspace: workspace)
        openInitialDocument()
        layoutRoot()
        statusBar.showMessage("ワークスペースを開きました: \(workspace.rootURL.path)")
    }

    func saveAll() {
        saveStateNow()
        for session in sessions.values {
            session.saveNow()
        }
    }

    private func session(for url: URL) -> DocumentSession? {
        let canonical = Workspace.canonicalURL(url)
        if let existing = sessions[canonical] { return existing }
        guard let created = try? DocumentSession(url: canonical) else { return nil }
        created.onExternalReload = { [weak self] _ in
            self?.sessionDidReloadExternally(canonical)
        }
        sessions[canonical] = created
        return created
    }

    private func sessionDidReloadExternally(_ url: URL) {
        for tab in tabs {
            for pane in tab.panes {
                if let editor = pane.editor, editor.session.url == url {
                    editor.reloadFromSession()
                    pane.updateBreadcrumb(editor.pathString)
                }
            }
        }
        refreshTabBar()
        statusBar.showMessage("外部で変更されたファイルを再読み込みしました: \(workspace.relativePath(for: url)).md")
    }

    private func openInitialDocument() {
        var docs = workspace.documentRefs()
        if docs.isEmpty {
            if let created = workspace.createDocument(relativePath: "welcome", content: "- ようこそ\n  - ここに書き始めましょう\n") {
                docs = [created]
                sidebarController.reload(workspace: workspace)
            }
        }
        guard let target = docs.first(where: { $0.name == "welcome" }) ?? docs.first else { return }
        let tab = makeTabState()
        tabs.append(tab)
        activeTabIndex = tabs.count - 1
        layoutRoot()
        installActiveTabView()
        if let pane = makeEditorPane(documentURL: target.url, nodeID: nil) {
            addPane(pane, focus: true)
        }
        refreshTabBar()
    }

    // MARK: - Tabs

    private func makeTabState() -> TabState {
        let tab = TabState()
        tab.splitView.delegate = self
        return tab
    }

    /// Installs the active tab's split view into the pane container and removes the others from the hierarchy.
    private func installActiveTabView() {
        guard !tabs.isEmpty else { return }
        for tab in tabs where tab !== activeTab {
            if tab.splitView.superview != nil {
                tab.splitView.removeFromSuperview()
            }
        }
        let splitView = activeTab.splitView
        if splitView.superview !== rightArea.paneContainer {
            splitView.removeFromSuperview()
            rightArea.paneContainer.addSubview(splitView)
        }
        splitView.frame = rightArea.paneContainer.bounds
        splitView.autoresizingMask = [.width, .height]
        splitView.adjustSubviews()
    }

    /// Title shown on a tab: the active document, plus the zoomed node when zoomed.
    private func title(for tab: TabState) -> String {
        let pane = tab.activePane ?? tab.panes.first(where: { $0.editor != nil }) ?? tab.panes.first
        guard let pane else { return "空" }
        if let editor = pane.editor {
            let documentName = editor.session.url.deletingPathExtension().lastPathComponent
            if let zoom = editor.zoomNodeID, let node = editor.session.document.node(id: zoom) {
                return "\(documentName) › \(node.displayTitle)"
            }
            return documentName
        }
        return "キー一覧"
    }

    private func refreshTabBar() {
        guard !tabs.isEmpty else {
            rightArea.tabBar.update(items: [], selectedIndex: 0)
            return
        }
        rightArea.tabBar.update(items: tabs.map { title(for: $0) }, selectedIndex: activeTabIndex)
        scheduleStateSave()
    }

    // MARK: - Workspace state persistence (tabs / panes / zoom / sidebar / window)

    private func resolveSavedNode(document: OutlineDocument, indices: [Int]?, titles: [String]?) -> UUID? {
        if let indices, let node = document.node(at: indices) {
            return node.id
        }
        if let titles, let id = PathResolver.findNode(in: document, from: nil, titles: titles) {
            return id
        }
        return nil
    }

    /// Rebuilds tabs and panes from saved state. Returns false when nothing could be restored.
    private func restoreState(_ state: WorkspaceState) -> Bool {
        var restoredTabs: [TabState] = []
        for savedTab in state.tabs {
            let tab = makeTabState()
            var editorPanes: [PaneController] = []
            for savedPane in savedTab.panes {
                guard let url = workspace.documentURL(forRelativePath: savedPane.document) else { continue }
                guard let pane = makeEditorPane(documentURL: url, nodeID: nil) else { continue }
                if let editor = pane.editor {
                    let document = editor.session.document
                    let zoomID = resolveSavedNode(document: document, indices: savedPane.zoomIndices, titles: savedPane.zoomPath)
                    let currentID = resolveSavedNode(document: document, indices: savedPane.currentIndices, titles: savedPane.currentPath)
                    editor.restorePosition(zoomNodeID: zoomID, currentNodeID: currentID)
                    pane.updateBreadcrumb(editor.pathString)
                }
                attachPane(pane, to: tab)
                editorPanes.append(pane)
            }
            guard !tab.panes.isEmpty else { continue }
            let activeIndex = min(max(savedTab.activePaneIndex, 0), max(editorPanes.count - 1, 0))
            tab.activePane = editorPanes.isEmpty ? nil : editorPanes[activeIndex]
            restoredTabs.append(tab)
        }
        guard !restoredTabs.isEmpty else { return false }
        tabs = restoredTabs
        activeTabIndex = min(max(state.activeTabIndex, 0), tabs.count - 1)
        layoutRoot()
        installActiveTabView()
        refreshTabBar()
        focusActivePane()
        return true
    }

    /// Writes the current tab / pane / zoom / sidebar / window layout for this workspace.
    func saveStateNow() {
        stateSaveWorkItem?.cancel()
        stateSaveWorkItem = nil
        guard !tabs.isEmpty else { return }

        var savedTabs: [SavedTabState] = []
        var savedActiveIndex = 0
        for (tabIndex, tab) in tabs.enumerated() {
            var panes: [SavedPaneState] = []
            var editorPanes: [PaneController] = []
            for pane in tab.panes {
                guard let editor = pane.editor else { continue }
                let document = editor.session.document
                let saved = SavedPaneState(
                    document: workspace.relativePath(for: editor.session.url),
                    zoomPath: editor.zoomNodePathTitles,
                    zoomIndices: editor.zoomNodePathIndices,
                    currentPath: editor.currentNodePathTitles,
                    currentIndices: editor.currentNodePathIndices
                )
                panes.append(saved)
                editorPanes.append(pane)
            }
            guard !panes.isEmpty else { continue }
            var activePaneIndex = 0
            if let active = tab.activePane, let index = editorPanes.firstIndex(where: { $0 === active }) {
                activePaneIndex = index
            }
            if tabIndex == activeTabIndex {
                savedActiveIndex = savedTabs.count
            }
            savedTabs.append(SavedTabState(panes: panes, activePaneIndex: activePaneIndex))
        }
        guard !savedTabs.isEmpty else { return }

        var frameValues: [Double]?
        if let frame = window?.frame {
            frameValues = [Double(frame.origin.x), Double(frame.origin.y), Double(frame.size.width), Double(frame.size.height)]
        }
        let state = WorkspaceState(
            tabs: savedTabs,
            activeTabIndex: savedActiveIndex,
            sidebarWidth: Double(sidebarWidth),
            sidebarCollapsed: isSidebarCollapsed,
            windowFrame: frameValues,
            bodyFontSize: Double(Theme.bodyFontSize)
        )
        stateStore.save(state, for: workspace)
    }

    private func scheduleStateSave() {
        stateSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stateSaveWorkItem = nil
            self?.saveStateNow()
        }
        stateSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Leaves INSERT / VISUAL mode in every pane of the active tab before focus moves elsewhere.
    private func endEditingModesInActiveTab() {
        guard !tabs.isEmpty else { return }
        for pane in panes {
            pane.editor?.endEditingModes()
        }
    }

    private func switchTab(to index: Int) {
        guard index >= 0, index < tabs.count else { return }
        // Selecting the already-active tab is a no-op (it must not steal focus from INSERT editing).
        guard index != activeTabIndex else { return }
        endEditingModesInActiveTab()
        statusBar.dismissPromptIfNeeded()
        activeTabIndex = index
        layoutRoot()
        installActiveTabView()
        refreshTabBar()
        focusActivePane()
    }

    /// Focuses the active pane of the active tab and refreshes the status bar / breadcrumb / tab bar.
    private func focusActivePane() {
        guard !tabs.isEmpty else { return }
        let target = activePane ?? panes.first(where: { $0.editor != nil }) ?? panes.first
        // Defensive: an editor that is about to receive focus must be in NORMAL mode; otherwise its
        // text view would not be first responder and typing would be interpreted as NORMAL keys.
        if let editor = target?.editor, editor.mode != .normal {
            editor.endEditingModes()
        }
        if let target {
            setActivePane(target)
            target.focus()
        }
        refreshTabBar()
    }

    /// Opens a new tab. With no target, the active document and zoom position are duplicated.
    private func newTab(target: ResolvedTarget?) {
        endEditingModesInActiveTab()
        statusBar.dismissPromptIfNeeded()
        let sourceEditor = activePane?.editor ?? panes.compactMap(\.editor).first
        let newPane: PaneController?
        if let target {
            newPane = makeEditorPane(documentURL: target.documentURL, nodeID: target.nodeID)
        } else if let sourceEditor {
            newPane = makeEditorPane(documentURL: sourceEditor.session.url, nodeID: sourceEditor.zoomNodeID)
        } else if let first = workspace.documentRefs().first {
            newPane = makeEditorPane(documentURL: first.url, nodeID: nil)
        } else {
            newPane = nil
        }
        guard let newPane else {
            statusBar.showMessage("新しいタブを開けませんでした")
            return
        }
        let tab = makeTabState()
        tabs.append(tab)
        activeTabIndex = tabs.count - 1
        layoutRoot()
        installActiveTabView()
        addPane(newPane, focus: true)
        refreshTabBar()
        statusBar.showMessage("新しいタブを開きました（Cmd+1〜9 または gt / gT で移動）")
    }

    private func closeTab(at index: Int) {
        guard tabs.count > 1 else {
            statusBar.showMessage("最後のタブです。ウインドウを閉じるには Cmd+Shift+W を使ってください")
            return
        }
        guard index >= 0, index < tabs.count else { return }
        if index == activeTabIndex {
            endEditingModesInActiveTab()
        }
        statusBar.dismissPromptIfNeeded()
        let closing = tabs[index]
        closing.splitView.removeFromSuperview()
        tabs.remove(at: index)
        if index < activeTabIndex {
            activeTabIndex -= 1
        } else if index == activeTabIndex {
            activeTabIndex = min(index, tabs.count - 1)
        }
        layoutRoot()
        installActiveTabView()
        refreshTabBar()
        focusActivePane()
        statusBar.showMessage("タブを閉じました")
    }

    // MARK: - Tab actions (menu / Cmd+1..9)

    func newTabFromMenu() {
        newTab(target: nil)
    }

    func closeTabOrWindowFromMenu() {
        if tabs.count > 1 {
            closeTab(at: activeTabIndex)
        } else {
            window?.performClose(nil)
        }
    }

    func selectTabFromMenu(index: Int) {
        guard index >= 0, index < tabs.count else {
            statusBar.showMessage("タブ\(index + 1)はありません（現在 \(tabs.count) タブ）")
            return
        }
        switchTab(to: index)
    }

    func switchTabFromMenu(offset: Int) {
        guard tabs.count > 1 else {
            statusBar.showMessage("タブは 1 つだけです")
            return
        }
        let next = (activeTabIndex + offset + tabs.count) % tabs.count
        switchTab(to: next)
    }

    // MARK: - Panes

    private func pane(for editor: OutlineEditorView) -> PaneController? {
        // Editors created while restoring saved state may report delegate events before any tab exists.
        guard !tabs.isEmpty else { return nil }
        return panes.first { $0.editor === editor }
    }

    private func isActive(_ editor: OutlineEditorView) -> Bool {
        guard !tabs.isEmpty else { return false }
        return activePane?.editor === editor
    }

    private func makeEditorPane(documentURL: URL, nodeID: UUID?) -> PaneController? {
        guard let session = session(for: documentURL) else { return nil }
        let ref = DocumentRef(
            url: session.url,
            relativePath: workspace.relativePath(for: session.url),
            name: session.url.deletingPathExtension().lastPathComponent
        )
        let editor = OutlineEditorView(session: session, workspace: workspace, documentRef: ref)
        editor.delegate = self
        let pane = PaneController(editor: editor)
        _ = pane.view
        pane.updateBreadcrumb(editor.pathString)
        if let nodeID {
            editor.zoom(to: nodeID)
            pane.updateBreadcrumb(editor.pathString)
        }
        return pane
    }

    /// Adds a pane to a specific tab (used both by the live UI and by state restoration).
    private func attachPane(_ pane: PaneController, to tab: TabState) {
        tab.panes.append(pane)
        _ = pane.view
        tab.splitView.addSubview(pane.view)
        tab.splitView.adjustSubviews()
    }

    private func addPane(_ pane: PaneController, focus: Bool) {
        attachPane(pane, to: activeTab)
        // Make sure the new pane is visible even when the split view had zero width before layout.
        layoutRoot()
        paneSplitView.adjustSubviews()
        if focus {
            activePane = nil
            setActivePane(pane)
            pane.focus()
        }
        refreshTabBar()
    }

    private func setActivePane(_ pane: PaneController) {
        guard panes.contains(where: { $0 === pane }) else { return }
        activePane = pane
        if let editor = pane.editor {
            statusBar.setMode(editor.mode)
            statusBar.setPosition(editor.positionText)
            statusBar.showPending(prefix: editor.pendingKeys, hints: editor.pendingKeys.map { Keymap.hints(forPrefix: $0) } ?? [])
            pane.updateBreadcrumb(editor.pathString)
        } else {
            statusBar.showPending(prefix: nil, hints: [])
        }
        refreshTabBar()
    }

    private func openDocumentFromSidebar(_ document: DocumentRef) {
        let targetPane: PaneController?
        if let active = activePane, active.editor != nil {
            targetPane = active
        } else {
            targetPane = panes.last(where: { $0.editor != nil })
        }
        openDocument(url: document.url, nodeID: nil, in: targetPane)
    }

    private func openDocument(url: URL, nodeID: UUID?, in pane: PaneController?) {
        guard let pane, let editor = pane.editor else { return }
        guard let session = session(for: url) else {
            statusBar.showMessage("ドキュメントを開けません: \(url.lastPathComponent)")
            return
        }
        if editor.session.url == session.url {
            if let nodeID {
                editor.zoom(to: nodeID)
            } else {
                editor.zoom(to: nil)
            }
        } else {
            let ref = DocumentRef(
                url: session.url,
                relativePath: workspace.relativePath(for: session.url),
                name: session.url.deletingPathExtension().lastPathComponent
            )
            editor.load(session: session, documentRef: ref, zoomNodeID: nil)
            if let nodeID {
                editor.zoom(to: nodeID)
            }
        }
        pane.updateBreadcrumb(editor.pathString)
        activePane = nil
        setActivePane(pane)
        pane.focus()
    }

    private func closePane(_ pane: PaneController) {
        if pane.editor != nil {
            let editorPaneCount = panes.filter { $0.editor != nil }.count
            if editorPaneCount <= 1 {
                statusBar.showMessage("最後のエディタペインです。ウィンドウを閉じるには Cmd+W を使ってください")
                return
            }
        }
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return }
        let wasHelp = pane === helpPane
        panes.remove(at: index)
        if wasHelp { helpPane = nil }
        pane.view.removeFromSuperview()
        paneSplitView.adjustSubviews()
        let neighbor = panes[min(index, panes.count - 1)]
        activePane = nil
        setActivePane(neighbor)
        neighbor.focus()
        refreshTabBar()
        statusBar.showMessage(wasHelp ? "キー一覧を閉じました" : "ペインを閉じました")
    }

    // MARK: - Help pane

    func openHelpFromMenu() {
        openHelp(returningFocusTo: activePane?.editor)
    }

    private func openHelp(returningFocusTo editor: OutlineEditorView?) {
        // Opening help from the menu while editing must not leave the editor in a stale INSERT state.
        editor?.endEditingModes()
        if helpPane != nil {
            statusBar.showMessage("キー一覧はすでに開いています（Esc で閉じられます）")
            editor?.focus()
            return
        }
        let helpView = HelpPaneView(frame: .zero)
        let pane = PaneController(helpView: helpView)
        _ = pane.view
        pane.updateBreadcrumb("/help  キー一覧（Esc で閉じる）")
        helpView.onClose = { [weak self] in self?.closeHelpPane() }
        helpPane = pane
        panes.append(pane)
        paneSplitView.addSubview(pane.view)
        paneSplitView.adjustSubviews()
        let total = paneSplitView.bounds.width
        if total > 760, panes.count >= 2 {
            paneSplitView.setPosition(total * 0.6, ofDividerAt: panes.count - 2)
        }
        editor?.focus()
        refreshTabBar()
        statusBar.showMessage("キー一覧を右に開きました（Esc で閉じる）。開いたままキーを試せます")
    }

    private func closeHelpPane() {
        guard let pane = helpPane, let index = panes.firstIndex(where: { $0 === pane }) else { return }
        panes.remove(at: index)
        helpPane = nil
        pane.view.removeFromSuperview()
        paneSplitView.adjustSubviews()
        // Return keyboard focus to the editor pane that was active (or to the neighbour).
        if let active = activePane, panes.contains(where: { $0 === active }), active.editor != nil {
            active.focus()
        } else if !panes.isEmpty {
            let neighbor = panes[min(index, panes.count - 1)]
            activePane = nil
            setActivePane(neighbor)
            neighbor.focus()
        }
        refreshTabBar()
        statusBar.showMessage("キー一覧を閉じました")
    }

    // MARK: - OutlineEditorDelegate

    func editorDidBecomeActive(_ editor: OutlineEditorView) {
        guard let pane = pane(for: editor) else { return }
        activePane = pane
        statusBar.setMode(editor.mode)
        statusBar.setPosition(editor.positionText)
        statusBar.showPending(prefix: editor.pendingKeys, hints: editor.pendingKeys.map { Keymap.hints(forPrefix: $0) } ?? [])
        pane.updateBreadcrumb(editor.pathString)
        refreshTabBar()
    }

    func editor(_ editor: OutlineEditorView, didChangePosition position: String) {
        guard isActive(editor) else { return }
        statusBar.setPosition(position)
    }

    func editor(_ editor: OutlineEditorView, didChangeMode mode: EditorMode) {
        guard isActive(editor) else { return }
        statusBar.setMode(mode)
    }

    func editor(_ editor: OutlineEditorView, didChangePendingKeys prefix: String?, hints: [KeyHint]) {
        guard isActive(editor) else { return }
        statusBar.showPending(prefix: prefix, hints: hints)
    }

    func editor(_ editor: OutlineEditorView, didChangeZoom zoomNodeID: UUID?) {
        guard let pane = pane(for: editor) else { return }
        pane.updateBreadcrumb(editor.pathString)
        refreshTabBar()
    }

    func editor(_ editor: OutlineEditorView, didShowMessage message: String) {
        statusBar.showMessage(message)
    }

    func editor(_ editor: OutlineEditorView, didRequestPrompt kind: PromptKind, initialText: String) {
        let prefix = kind == .command ? ":" : "/"
        statusBar.beginPrompt(
            prefix: prefix,
            initialText: initialText,
            onSubmit: { [weak self, weak editor] text in
                self?.statusBar.endPrompt()
                editor?.handlePrompt(kind: kind, text: text)
            },
            onCancel: { [weak self, weak editor] in
                self?.statusBar.endPrompt()
                editor?.focus()
            }
        )
    }

    func editor(_ source: OutlineEditorView, didRequestOpenDocument url: URL, nodeID: UUID?, in targetEditor: OutlineEditorView) {
        openDocument(url: url, nodeID: nodeID, in: pane(for: targetEditor))
    }

    func editor(_ source: OutlineEditorView, didRequestSplit axis: SplitAxis, target: ResolvedTarget?, in targetEditor: OutlineEditorView) {
        let newPane: PaneController?
        if let target {
            newPane = makeEditorPane(documentURL: target.documentURL, nodeID: target.nodeID)
        } else {
            newPane = makeEditorPane(documentURL: targetEditor.session.url, nodeID: targetEditor.zoomNodeID)
        }
        guard let newPane else {
            statusBar.showMessage("ペインを開けませんでした")
            return
        }
        addPane(newPane, focus: true)
        if axis == .horizontal {
            statusBar.showMessage("分割しました（現在は左右分割です）。Ctrl+w h / l でペインを移動できます")
        } else {
            statusBar.showMessage("左右に分割しました。Ctrl+w h / l でペインを移動できます")
        }
    }

    func editor(_ source: OutlineEditorView, didRequestClosePane targetEditor: OutlineEditorView) {
        guard let pane = pane(for: targetEditor) else { return }
        closePane(pane)
    }

    func editor(_ editor: OutlineEditorView, didRequestFocusPane direction: PaneDirection) {
        guard let current = activePane ?? pane(for: editor), let index = panes.firstIndex(where: { $0 === current }) else { return }
        let targetIndex: Int
        switch direction {
        case .left, .up:
            targetIndex = max(0, index - 1)
        case .right, .down:
            targetIndex = min(panes.count - 1, index + 1)
        case .next:
            targetIndex = (index + 1) % panes.count
        }
        let target = panes[targetIndex]
        activePane = nil
        setActivePane(target)
        target.focus()
    }

    func editorDidRequestHelp(_ editor: OutlineEditorView) {
        openHelp(returningFocusTo: editor)
    }

    func editorDidChangeWorkspace(_ editor: OutlineEditorView) {
        sidebarController.reload(workspace: workspace)
    }

    func editor(_ source: OutlineEditorView, didRequestNewTab target: ResolvedTarget?) {
        newTab(target: target)
    }

    func editorDidRequestCloseTab(_ editor: OutlineEditorView) {
        closeTab(at: activeTabIndex)
    }

    func editor(_ editor: OutlineEditorView, didRequestSwitchTab offset: Int) {
        switchTabFromMenu(offset: offset)
    }

    func editorDidRequestToggleSidebar(_ editor: OutlineEditorView) {
        toggleSidebar()
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        saveAll()
    }

    // MARK: - Testing accessors

    var activeEditorForTesting: OutlineEditorView? { activePane?.editor }
    var paneCountForTesting: Int { panes.count }
    var statusBarForTesting: StatusBarView { statusBar }
    var breadcrumbTextsForTesting: [String] { panes.map { $0.breadcrumbLabel.stringValue } }
    var panesForTesting: [PaneController] { panes }
    var tabCountForTesting: Int { tabs.count }
    var activeTabIndexForTesting: Int { activeTabIndex }
    var tabTitlesForTesting: [String] { tabs.map { title(for: $0) } }
    var rightAreaForTesting: RightAreaView { rightArea }
    func paneCountForTesting(tab index: Int) -> Int {
        guard index >= 0, index < tabs.count else { return 0 }
        return tabs[index].panes.count
    }
    func editorForTesting(tab index: Int) -> OutlineEditorView? {
        guard index >= 0, index < tabs.count else { return nil }
        return tabs[index].panes.compactMap(\.editor).first
    }
    func editorForTesting(tab index: Int, pane paneIndex: Int) -> OutlineEditorView? {
        guard index >= 0, index < tabs.count else { return nil }
        let editors = tabs[index].panes.compactMap(\.editor)
        guard paneIndex >= 0, paneIndex < editors.count else { return nil }
        return editors[paneIndex]
    }
    func activePaneIndexForTesting(tab index: Int) -> Int {
        guard index >= 0, index < tabs.count else { return 0 }
        let tab = tabs[index]
        let editorPanes = tab.panes.filter { $0.editor != nil }
        guard let active = tab.activePane, let idx = editorPanes.firstIndex(where: { $0 === active }) else { return 0 }
        return idx
    }
    func saveStateForTesting() {
        saveStateNow()
    }
    func stateStoreForTesting() -> WorkspaceStateStore { stateStore }
    var isSidebarCollapsedForTesting: Bool { isSidebarCollapsed }
    var sidebarWidthForTesting: CGFloat { isSidebarCollapsed ? 0 : sidebarController.view.frame.width }
    var rightAreaWidthForTesting: CGFloat { rightArea.frame.width }
    func setSidebarWidthForTesting(_ width: CGFloat) {
        setSidebarWidth(width)
    }
}
