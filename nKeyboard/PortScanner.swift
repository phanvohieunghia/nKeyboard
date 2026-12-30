//
//  PortScanner.swift
//  nKeyboard
//

import AppKit
import Combine
import Darwin

/// A TCP port that one of the user's processes is listening on.
nonisolated struct ListeningPort: Identifiable, Hashable, Sendable {
    let port: Int
    let pid: pid_t
    let processName: String
    /// Folder the process runs in, to tell several `node` servers apart.
    let folder: URL?
    /// Host to use in a URL: `localhost` unless the port is bound to one specific address.
    let host: String

    var id: String { "\(pid):\(port)" }
    var folderName: String? { folder?.lastPathComponent }
    /// Folder path with the home folder shortened to `~`.
    var displayPath: String? {
        folder.map { ($0.path as NSString).abbreviatingWithTildeInPath }
    }
    var url: URL? { URL(string: "http://\(host):\(port)") }
}

/// Lists listening TCP ports, opens them in Chrome and stops the process behind them.
class PortScanner: ObservableObject {
    @Published private(set) var ports: [ListeningPort] = []
    @Published private(set) var isScanning = false
    @Published private(set) var message: String?
    /// Processes being asked to quit right now.
    @Published private(set) var stopping: Set<pid_t> = []
    /// Processes that ignored a normal quit, so the UI can offer a force kill.
    @Published private(set) var unresponsive: Set<pid_t> = []

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        message = nil
        Task {
            apply(await Self.scan())
            isScanning = false
        }
    }

    /// Other ports held by the same process: stopping it closes these too.
    func otherPorts(of item: ListeningPort) -> [Int] {
        ports.filter { $0.pid == item.pid && $0.port != item.port }.map(\.port)
    }

    /// Ports whose number, process name or folder path contains `query`.
    func ports(matching query: String) -> [ListeningPort] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return ports }
        return ports.filter { item in
            [String(item.port), item.processName, item.folder?.path ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Opens the port in Google Chrome, or in the default browser when Chrome isn't installed.
    func open(_ item: ListeningPort) {
        guard let url = item.url else { return }
        let workspace = NSWorkspace.shared
        if let chrome = workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome") {
            workspace.open(
                [url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
        } else {
            workspace.open(url)
        }
    }

    /// Sends SIGTERM (or SIGKILL when `force`) to the process, then waits for the port to close.
    func stop(_ item: ListeningPort, force: Bool) {
        guard stopping.insert(item.pid).inserted else { return }
        message = nil
        Task {
            defer { stopping.remove(item.pid) }

            // The list may be stale and the pid reused, so check it still holds this port.
            var current = await Self.scan()
            guard current.contains(item) else {
                apply(current)
                return
            }
            guard kill(item.pid, force ? SIGKILL : SIGTERM) == 0 else {
                message = "Can't stop \(item.processName): \(String(cString: strerror(errno)))"
                return
            }
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(300))
                current = await Self.scan()
                if !current.contains(item) { break }
            }
            apply(current)
            if current.contains(item) {
                unresponsive.insert(item.pid)
                message = "\(item.processName) is still running"
            }
        }
    }

    private func apply(_ newPorts: [ListeningPort]) {
        ports = newPorts
        unresponsive.formIntersection(newPorts.map(\.pid))
    }

    // MARK: - Scanning

    nonisolated private static func scan() async -> [ListeningPort] {
        await Task.detached(priority: .userInitiated) { parse(runLsof()) }.value
    }

    nonisolated private static func runLsof() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = [
            "-nP", "-a", "-u", "\(getuid())", "-iTCP", "-sTCP:LISTEN", "-F", "pcn",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Parses `lsof -F pcn`: one field per line, its first character being the field type.
    nonisolated static func parse(_ output: String) -> [ListeningPort] {
        var hosts: [pid_t: [Int: Set<String>]] = [:]
        var commands: [pid_t: String] = [:]
        var pid: pid_t = 0
        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = pid_t(value) ?? 0
            case "c": commands[pid] = value
            case "n":
                guard let colon = value.lastIndex(of: ":"),
                    let port = Int(value[value.index(after: colon)...])
                else { continue }
                hosts[pid, default: [:]][port, default: []].insert(String(value[..<colon]))
            default: break
            }
        }

        var result: [ListeningPort] = []
        for (pid, ports) in hosts {
            let path = executablePath(of: pid)
            // Skip macOS's own services (AirPlay, Handoff...): not dev servers, and unsafe to kill.
            if let path, isSystemPath(path) { continue }
            let name =
                path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? commands[pid] ?? "?"
            let folder = workingFolder(of: pid)
            for (port, addresses) in ports {
                let local: Set<String> = ["*", "127.0.0.1", "[::1]"]
                let host = addresses.isDisjoint(with: local) ? addresses.min() : nil
                result.append(
                    ListeningPort(
                        port: port, pid: pid, processName: name, folder: folder,
                        host: host ?? "localhost"))
            }
        }
        return result.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    nonisolated private static func isSystemPath(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/"].contains { path.hasPrefix($0) }
    }

    nonisolated private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    nonisolated private static func workingFolder(of pid: pid_t) -> URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard !path.isEmpty, path != "/", path != NSHomeDirectory() else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
