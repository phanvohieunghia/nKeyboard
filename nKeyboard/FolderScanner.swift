//
//  FolderScanner.swift
//  nKeyboard
//

import Combine
import Foundation

/// A folder, or an app with its data, and the disk space it takes.
nonisolated struct FolderSize: Identifiable, Sendable {
    let id: String
    let url: URL
    let label: String
    let bytes: Double
    /// Largest first, without those below `smallest`.
    let children: [FolderSize]

    static let smallest = 10_000_000.0

    /// Path with the home folder shortened to `~`.
    var displayPath: String { (url.path as NSString).abbreviatingWithTildeInPath }

    var labeledWithPath: FolderSize {
        FolderSize(id: id, url: url, label: displayPath, bytes: bytes, children: children)
    }

    /// The folder without the given paths, `nil` if it is one of them itself.
    func removing(_ paths: Set<String>) -> FolderSize? {
        guard !paths.contains(url.path) else { return nil }
        let left = children.compactMap { $0.removing(paths) }
        let removed =
            children.reduce(0) { $0 + $1.bytes } - left.reduce(0) { $0 + $1.bytes }
        return FolderSize(
            id: id, url: url, label: label, bytes: max(bytes - removed, 0), children: left)
    }

    /// Reads the output of `du`, which lists a folder after everything in it.
    static func parse(_ output: String, root: URL) -> FolderSize? {
        var children: [String: [FolderSize]] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 1)
            guard fields.count == 2, let kilobytes = Double(fields[0]) else { continue }
            let path = String(fields[1])
            let isRoot = path == root.path
            let bytes = kilobytes * 1024
            let inside = children.removeValue(forKey: path) ?? []
            guard isRoot || bytes >= smallest else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let folder = FolderSize(
                id: path, url: url, label: url.lastPathComponent, bytes: bytes,
                // What is inside an app is of no interest.
                children: path.hasSuffix(".app") ? [] : inside.sorted { $0.bytes > $1.bytes })
            if isRoot { return folder.labeledWithPath }
            children[url.deletingLastPathComponent().path, default: []].append(folder)
        }
        return nil
    }
}

/// Measures the folders that usually fill a disk. Slow (it looks at every file), so it runs only
/// when asked.
class FolderScanner: ObservableObject {
    /// Largest first. Fills up while scanning.
    @Published private(set) var folders: [FolderSize] = []
    /// The installed apps with their data, largest first. Known once the scan is finished.
    @Published private(set) var apps: [FolderSize] = []
    /// Part of the folders measured so far, `nil` when not scanning.
    @Published private(set) var progress: Double?
    @Published private(set) var finished: Date?

    private static let workers = 4
    private let roots: @Sendable () -> [URL]
    private var task: Task<Void, Never>?

    init(roots: @escaping @Sendable () -> [URL] = { usualFolders() }) {
        self.roots = roots
    }

    func start() {
        guard task == nil else { return }
        folders = []
        apps = []
        finished = nil
        progress = 0
        task = Task {
            await scan()
            if !Task.isCancelled {
                let folders = folders
                apps = await Task.detached { AppDataMatcher.group(folders) }.value
                finished = Date()
            }
            progress = nil
            task = nil
        }
    }

    /// Whether macOS lets the app read protected folders (Full Disk Access). The Trash is one.
    nonisolated static func canReadEverything() -> Bool {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
        return (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) != nil
    }

    func stop() { task?.cancel() }

    /// Takes files that were just uninstalled off the lists, without scanning again.
    func remove(_ paths: Set<String>) {
        folders = folders.compactMap { $0.removing(paths) }.sorted { $0.bytes > $1.bytes }
        apps = apps.compactMap { $0.removing(paths) }.sorted { $0.bytes > $1.bytes }
    }

    private func scan() async {
        let roots = roots
        var waiting = await Task.detached { roots() }.value
        let total = Double(max(waiting.count, 1))
        var done = 0.0
        await withTaskGroup(of: FolderSize?.self) { group in
            for _ in 0..<Self.workers {
                if let url = waiting.popLast() { group.addTask { await Self.measure(url) } }
            }
            for await folder in group {
                guard !Task.isCancelled else { break }
                done += 1
                progress = done / total
                if let folder {
                    let index = folders.firstIndex { $0.bytes < folder.bytes } ?? folders.count
                    folders.insert(folder, at: index)
                }
                if let url = waiting.popLast() { group.addTask { await Self.measure(url) } }
            }
        }
    }

    /// Everything in the home folder and its Library, one by one, and the shared folders. Cloud
    /// folders are left out: reading them could download their contents.
    nonisolated static func usualFolders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let library = home.appending(path: "Library")
        let shared = [
            "/Applications", "/Library", "/opt", "/usr/local", "/private/var",
            // Simulators, Siri and other parts macOS downloads later.
            "/System/Library/AssetsV2",
        ]
        return shared.map { URL(fileURLWithPath: $0) }
            + subfolders(of: home).filter { $0.lastPathComponent != "Library" }
            + subfolders(of: library).filter {
                !["CloudStorage", "Mobile Documents"].contains($0.lastPathComponent)
            }
    }

    nonisolated private static func subfolders(of folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let items =
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return items.filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }

    /// Asks `du`, which counts what files really take on disk and stays on the same volume.
    nonisolated private static func measure(_ url: URL) async -> FolderSize? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-kx", "-d", "3", url.path]
        process.qualityOfService = .utility
        let output = Pipe()
        process.standardOutput = output
        // Folders that can't be read are skipped: they end up in "Other".
        process.standardError = FileHandle.nullDevice
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Not on Swift's own threads, which shouldn't be blocked for minutes.
                DispatchQueue.global(qos: .utility).async {
                    do { try process.run() } catch { return continuation.resume(returning: nil) }
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(
                        returning: .parse(String(decoding: data, as: UTF8.self), root: url))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
