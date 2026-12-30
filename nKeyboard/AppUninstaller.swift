//
//  AppUninstaller.swift
//  nKeyboard
//

import AppKit

/// Moves an app and its data to the Trash, from where they can be put back.
enum AppUninstaller {
    enum Failure: Error {
        /// The app asked to quit is still open, for instance to ask about unsaved work.
        case stillRunning
    }

    static func canUninstall(_ app: FolderSize) -> Bool {
        app.url.pathExtension == "app"
            && Bundle(url: app.url)?.bundleIdentifier != Bundle.main.bundleIdentifier
    }

    /// macOS protects its own folder. What it keeps there for an app has to be removed in that app.
    nonisolated static func isProtected(_ url: URL) -> Bool { url.path.hasPrefix("/System/") }

    /// Quits the app and moves the files to the Trash. Returns those that are still there, because
    /// macOS or the user didn't allow it.
    static func uninstall(_ app: URL, files: [URL]) async throws -> [URL] {
        if files.contains(app) { try await quit(app) }
        for file in files where file.deletingLastPathComponent().lastPathComponent == "LaunchAgents"
        {
            await stopService(file)
        }
        for file in files {
            // One by one: a refused file would stop the others. Asks for a password if needed.
            _ = try? await NSWorkspace.shared.recycle([file])
        }
        return files.filter { exists($0) }
    }

    /// Also true for a broken link.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func quit(_ app: URL) async throws {
        let path = app.resolvingSymlinksInPath().path
        // The app and the helpers inside it that count as apps.
        func running() -> [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter {
                guard let url = $0.bundleURL?.resolvingSymlinksInPath() else { return false }
                return url.path == path || url.path.hasPrefix(path + "/")
            }
        }
        for process in running() { process.terminate() }
        for _ in 0..<40 {
            if running().isEmpty { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw Failure.stillRunning
    }

    /// Otherwise the service would keep running until the next login.
    private static func stopService(_ file: URL) async {
        let user = getuid()
        await Task.detached {
            _ = TopProcess.run("/bin/launchctl", ["bootout", "gui/\(user)", file.path])
        }.value
    }
}
