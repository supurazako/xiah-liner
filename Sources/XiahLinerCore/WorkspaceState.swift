import Foundation
import CryptoKit

/// Saved state of one editor pane inside a tab.
public struct SavedPaneState: Codable, Equatable, Sendable {
    /// Document path relative to the workspace root, without `.md` (e.g. `work/note`).
    public var document: String
    /// Node titles from the document root to the zoom root (human readable fallback).
    public var zoomPath: [String]?
    /// Index path of the zoom root inside the document tree (preferred when still valid).
    public var zoomIndices: [Int]?
    /// Node titles from the document root to the current node.
    public var currentPath: [String]?
    /// Index path of the current node inside the document tree.
    public var currentIndices: [Int]?

    public init(
        document: String,
        zoomPath: [String]? = nil,
        zoomIndices: [Int]? = nil,
        currentPath: [String]? = nil,
        currentIndices: [Int]? = nil
    ) {
        self.document = document
        self.zoomPath = zoomPath
        self.zoomIndices = zoomIndices
        self.currentPath = currentPath
        self.currentIndices = currentIndices
    }
}

/// Saved state of one window-level tab: its panes (documents + zoom positions) and active pane.
public struct SavedTabState: Codable, Equatable, Sendable {
    public var panes: [SavedPaneState]
    public var activePaneIndex: Int

    public init(panes: [SavedPaneState], activePaneIndex: Int = 0) {
        self.panes = panes
        self.activePaneIndex = activePaneIndex
    }
}

/// Saved UI state of a workspace (tabs, sidebar, window frame). Stored in Application Support,
/// not in the workspace folder, so the Markdown files stay clean.
public struct WorkspaceState: Codable, Equatable, Sendable {
    public var version: Int
    public var tabs: [SavedTabState]
    public var activeTabIndex: Int
    public var sidebarWidth: Double?
    public var sidebarCollapsed: Bool?
    /// `[x, y, width, height]` of the window frame.
    public var windowFrame: [Double]?
    /// Outline body font size in points. Nil in older state files means the default (15pt).
    public var bodyFontSize: Double?

    public init(
        version: Int = 1,
        tabs: [SavedTabState] = [],
        activeTabIndex: Int = 0,
        sidebarWidth: Double? = nil,
        sidebarCollapsed: Bool? = nil,
        windowFrame: [Double]? = nil,
        bodyFontSize: Double? = nil
    ) {
        self.version = version
        self.tabs = tabs
        self.activeTabIndex = activeTabIndex
        self.sidebarWidth = sidebarWidth
        self.sidebarCollapsed = sidebarCollapsed
        self.windowFrame = windowFrame
        self.bodyFontSize = bodyFontSize
    }
}

/// Reads and writes `WorkspaceState` JSON files, one per workspace path.
public final class WorkspaceStateStore {

    public let directory: URL

    public init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.supurazako.xiahliner", isDirectory: true)
            .appendingPathComponent("workspaces", isDirectory: true)
        self.directory = base
    }

    /// One JSON file per workspace root path (SHA-256 of the canonical path).
    public func stateURL(for workspace: Workspace) -> URL {
        let digest = SHA256.hash(data: Data(workspace.rootURL.path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).json")
    }

    public func load(for workspace: Workspace) -> WorkspaceState? {
        let url = stateURL(for: workspace)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WorkspaceState.self, from: data)
    }

    public func save(_ state: WorkspaceState, for workspace: Workspace) {
        let url = stateURL(for: workspace)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("XiahLiner: failed to save workspace state: \(error)")
        }
    }

    public func delete(for workspace: Workspace) {
        try? FileManager.default.removeItem(at: stateURL(for: workspace))
    }
}
