import Foundation

/// A Markdown document inside the workspace.
public struct DocumentRef: Identifiable, Hashable, Sendable {
    public var url: URL
    /// Path relative to the workspace root, without the `.md` extension (e.g. `work/article`).
    public var relativePath: String
    public var name: String

    public var id: URL { url }

    public init(url: URL, relativePath: String, name: String) {
        self.url = url
        self.relativePath = relativePath
        self.name = name
    }
}

/// A folder on disk inside the workspace (used by the sidebar).
public struct FolderNode: Identifiable, Hashable, Sendable {
    public var url: URL
    public var name: String
    public var folders: [FolderNode]
    public var documents: [DocumentRef]

    public var id: URL { url }
}

/// The user's workspace: a plain folder containing `.md` files and `assets/`.
public final class Workspace {

    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = Workspace.canonicalURL(rootURL)
    }

    /// Resolves symlinks (including `/var` -> `/private/var`) so URL comparisons are stable.
    public static func canonicalURL(_ url: URL) -> URL {
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved))
        }
        return url.standardizedFileURL
    }

    public static var defaultRootURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XiahLiner", isDirectory: true)
    }

    /// Creates the workspace folder if needed and writes a welcome document when it is empty.
    public static func prepareDefaultWorkspace(at rootURL: URL = Workspace.defaultRootURL) -> Workspace {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let workspace = Workspace(rootURL: rootURL)
        if workspace.documentRefs().isEmpty {
            let welcome = """
            - XiahLiner へようこそ
              - これはローカルの Markdown ファイルです（~/Documents/XiahLiner/welcome.md）
                - `Tab` / `Shift+Tab` で字下げ・字上げ
                - `Enter` で新しいノード、`Esc` で NORMAL モードへ
                - `:` でコマンド（例: `:cd /welcome/XiahLiner へようこそ`）、`?` でキー一覧
                - `:touch work/idea` で新しいファイル、`:mkdir work/notes` でフォルダを作成
              - 画像は URL を貼るだけで表示されます
                - ![sample](https://img.supurazako.com/Ar7ZL7J1.webp)
              - コードブロックはシンタックスハイライトされます
                ```swift
                let message = "Hello, XiahLiner!"
                print(message)
                ```
              - ファイルのライブ参照もできます
                - コードブロックの info string に `file:相対パス` を書くと、そのファイルの最新内容を表示します（例: `file:../src/main.swift`）
            """
            try? welcome.write(to: rootURL.appendingPathComponent("welcome.md"), atomically: true, encoding: .utf8)
        }
        return workspace
    }

    // MARK: - Documents

    public func relativePath(for url: URL) -> String {
        let rootPath = rootURL.path
        let path = Workspace.canonicalURL(url).path
        var relative = path
        if relative.hasPrefix(rootPath) {
            relative = String(relative.dropFirst(rootPath.count))
        }
        if relative.hasPrefix("/") { relative.removeFirst() }
        if relative.hasSuffix(".md") { relative = String(relative.dropLast(3)) }
        return relative
    }

    public func documentURL(forRelativePath path: String) -> URL? {
        var cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        guard !cleaned.isEmpty else { return nil }
        if !cleaned.hasSuffix(".md") { cleaned += ".md" }
        let url = rootURL.appendingPathComponent(cleaned).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Workspace.canonicalURL(url)
    }

    public func documentRefs() -> [DocumentRef] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var refs: [DocumentRef] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            let isDirectory = values?.isDirectory ?? false
            if isDirectory {
                if url.lastPathComponent == "assets" || url.lastPathComponent == "node_modules" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let canonical = Workspace.canonicalURL(url)
            let relative = relativePath(for: canonical)
            refs.append(DocumentRef(url: canonical, relativePath: relative, name: canonical.deletingPathExtension().lastPathComponent))
        }
        return refs.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// Builds the folder tree shown in the sidebar.
    public func folderTree() -> FolderNode {
        func build(url: URL) -> FolderNode {
            let fileManager = FileManager.default
            let name = url == rootURL ? rootURL.lastPathComponent : url.lastPathComponent
            var folders: [FolderNode] = []
            var documents: [DocumentRef] = []
            let children = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true {
                    if child.lastPathComponentIsHiddenAsset { continue }
                    // Empty folders are shown too, so `:mkdir` results are visible right away.
                    folders.append(build(url: child))
                } else if child.pathExtension.lowercased() == "md" {
                    documents.append(DocumentRef(
                        url: child,
                        relativePath: relativePath(for: child),
                        name: child.deletingPathExtension().lastPathComponent
                    ))
                }
            }
            return FolderNode(url: url, name: name, folders: folders, documents: documents)
        }
        return build(url: rootURL)
    }

    /// Relative paths of all folders in the workspace (excluding hidden folders, `assets` and `node_modules`).
    public func directoryPaths() -> [String] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var result: [String] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            let name = url.lastPathComponent
            if name == "assets" || name == "node_modules" {
                enumerator.skipDescendants()
                continue
            }
            let rootPath = rootURL.path
            let path = Workspace.canonicalURL(url).path
            var relative = path
            if relative.hasPrefix(rootPath) {
                relative = String(relative.dropFirst(rootPath.count))
            }
            if relative.hasPrefix("/") { relative.removeFirst() }
            if !relative.isEmpty { result.append(relative) }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Creates a new document and returns its reference. Existing files are left untouched.
    @discardableResult
    public func createDocument(relativePath: String, content: String = "- \n") -> DocumentRef? {
        var cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.hasSuffix(".md") { cleaned = String(cleaned.dropLast(3)) }
        let url = rootURL.appendingPathComponent(cleaned + ".md").standardizedFileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectoryIfNeeded(at: url.deletingLastPathComponent())
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
        let canonical = Workspace.canonicalURL(url)
        return DocumentRef(url: canonical, relativePath: self.relativePath(for: canonical), name: canonical.deletingPathExtension().lastPathComponent)
    }

    // MARK: - Assets

    public func assetsDirectory() -> URL {
        let directory = rootURL.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Writes pasted image bytes into `assets/` and returns the workspace-relative path.
    public func saveAsset(data: Data, fileExtension: String) -> String? {
        let ext = fileExtension.isEmpty ? "png" : fileExtension.lowercased()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let random = UUID().uuidString.prefix(6).lowercased()
        let name = "\(formatter.string(from: Date()))-\(random).\(ext)"
        let url = assetsDirectory().appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return "assets/\(name)"
        } catch {
            return nil
        }
    }

    /// Path of `url` relative to `baseDirectory` (which is usually a directory inside the workspace).
    public static func relativePath(from baseDirectory: URL, to url: URL) -> String {
        let baseComponents = baseDirectory.standardizedFileURL.pathComponents
        let targetComponents = url.standardizedFileURL.pathComponents
        var common = 0
        while common < baseComponents.count, common < targetComponents.count,
              baseComponents[common] == targetComponents[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: max(0, baseComponents.count - common))
        let rest = Array(targetComponents.dropFirst(common))
        let parts = ups + rest
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }
}

private extension URL {
    var lastPathComponentIsHiddenAsset: Bool {
        let name = lastPathComponent
        return name == "assets" || name.hasPrefix(".") || name == "node_modules"
    }
}

private extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws {
        try createDirectory(at: url, withIntermediateDirectories: true)
    }
}

// MARK: - DocumentSession

/// Owns one loaded Markdown file: the in-memory document, debounced autosave,
/// live code-file snapshots, and reloading when the file changes outside the app.
public final class DocumentSession {

    public let url: URL
    public private(set) var document: OutlineDocument
    public private(set) var lastSavedText: String
    /// Called on the main thread after the file was changed by another program and reloaded.
    public var onExternalReload: ((OutlineDocument) -> Void)?
    public var hasPendingSave: Bool { pendingSave != nil }

    private var pendingSave: DispatchWorkItem?
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var directoryFD: Int32 = -1
    private let autosaveDelay: TimeInterval
    private var isReloading = false

    public init(url: URL, autosaveDelay: TimeInterval = 0.4) throws {
        self.url = Workspace.canonicalURL(url)
        self.autosaveDelay = autosaveDelay
        let text = (try? String(contentsOf: self.url, encoding: .utf8)) ?? ""
        self.lastSavedText = text
        self.document = MarkdownDocument.parse(text)
        startWatchingDirectory()
    }

    deinit {
        pendingSave?.cancel()
        directoryWatcher?.cancel()
    }

    // MARK: Mutation

    /// Applies a mutation and schedules an autosave.
    public func mutate(_ body: (inout OutlineDocument) -> Void) {
        body(&document)
        scheduleSave()
    }

    /// Replaces the whole document (used by undo/redo and structural operations).
    public func setDocument(_ newDocument: OutlineDocument, autosave: Bool = true) {
        document = newDocument
        if autosave { scheduleSave() }
    }

    // MARK: Saving

    public func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSave = nil
            self?.saveNow()
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + autosaveDelay, execute: work)
    }

    /// Refreshes snapshots of live code-file references from disk before serializing.
    public func refreshLiveCodeSnapshots() {
        let baseDirectory = url.deletingLastPathComponent()
        func refresh(_ nodes: inout [Node]) {
            for index in nodes.indices {
                if case .codeBlock(var block) = nodes[index].kind, let path = block.filePath, !path.isEmpty {
                    let fileURL = URL(fileURLWithPath: path, relativeTo: baseDirectory).standardizedFileURL
                    if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                        block.content = text.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
                        nodes[index].kind = .codeBlock(block)
                        nodes[index].text = block.content
                    }
                }
                refresh(&nodes[index].children)
            }
        }
        refresh(&document.nodes)
    }

    public func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        refreshLiveCodeSnapshots()
        let text = MarkdownDocument.serialize(document)
        guard text != lastSavedText || !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            lastSavedText = text
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            NSLog("XiahLiner: failed to save \(url.path): \(error)")
        }
    }

    /// Synchronous reload from disk, discarding unsaved in-memory changes.
    public func reloadFromDisk() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        lastSavedText = text
        document = MarkdownDocument.parse(text)
    }

    // MARK: External change watching

    private func startWatchingDirectory() {
        let directory = url.deletingLastPathComponent()
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: DispatchQueue.global(qos: .utility))
        source.setEventHandler { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.checkForExternalChange()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        directoryWatcher = source
    }

    private func checkForExternalChange() {
        guard !isReloading, pendingSave == nil else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        guard text != lastSavedText else { return }
        isReloading = true
        defer { isReloading = false }
        lastSavedText = text
        document = MarkdownDocument.parse(text)
        onExternalReload?(document)
    }
}
