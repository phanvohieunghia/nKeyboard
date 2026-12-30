//
//  AppMemory.swift
//  nKeyboard
//

import Darwin
import Foundation

/// An app and the memory of all its processes together (helpers, extensions, and the commands
/// started from it). macOS itself counts as one app.
nonisolated struct AppMemory: Identifiable, Sendable {
    /// Path of the app, or of the program when it isn't part of one.
    let id: String
    let name: String
    /// Memory footprint, as in Activity Monitor: compressed memory counts at its full size, so
    /// all apps together can add up to more than the RAM in use.
    var bytes: Double
    var processCount: Int

    private static let systemID = "/System"

    /// All apps, largest first. Empty if `top` couldn't be read.
    static func read() async -> [AppMemory] {
        await Task.detached(priority: .userInitiated) {
            group(TopProcess.run("/usr/bin/top", ["-l", "1", "-stats", "pid,mem"]))
        }.value
    }

    private static func group(_ output: String) -> [AppMemory] {
        var apps: [String: AppMemory] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 2, let pid = pid_t(fields[0]),
                let bytes = TopProcess.bytes(String(fields[1])),
                // Gone since `top` listed it.
                let path = TopProcess.path(of: responsiblePID(pid)) ?? TopProcess.path(of: pid)
            else { continue }
            let id = owner(of: path)
            let name =
                id == systemID
                ? "macOS"
                : URL(fileURLWithPath: id).lastPathComponent.replacingOccurrences(
                    of: ".app", with: "", options: [.anchored, .backwards])
            apps[id, default: AppMemory(id: id, name: name, bytes: 0, processCount: 0)].bytes +=
                bytes
            apps[id]?.processCount += 1
        }
        return apps.values.sorted { $0.bytes > $1.bytes }
    }

    /// The outermost app a program is in, `systemID` for the parts of macOS, or else the program.
    static func owner(of path: String) -> String {
        let systemFolders = [
            "/System/Library/", "/System/iOSSupport/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/",
            "/sbin/", "/bin/",
        ]
        if systemFolders.contains(where: path.hasPrefix) {
            return systemID
        }
        if let app = path.range(of: ".app/") { return String(path[..<app.lowerBound]) + ".app" }
        return path
    }

    /// The process macOS holds responsible for another one, such as the app that started a helper.
    /// Private function; without it, helpers still count for the app they are stored in.
    private static func responsiblePID(_ pid: pid_t) -> pid_t {
        guard let responsibleFor, case let responsible = responsibleFor(pid), responsible > 0
        else { return pid }
        return responsible
    }

    private static let responsibleFor: (@convention(c) (pid_t) -> pid_t)? = {
        // RTLD_DEFAULT: part of libSystem.
        dlsym(
            UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"
        ).map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
    }()
}
