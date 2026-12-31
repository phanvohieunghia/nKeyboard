//
//  TunnelManager.swift
//  nKeyboard
//

import Combine
import Foundation

/// A saved `ssh -L` command: a port of this Mac that leads to a port the server can reach.
struct SSHTunnel: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    /// `user@host`, or a host from `~/.ssh/config`.
    var server = ""
    /// Nil leaves the choice to `ssh`: 22, or what `~/.ssh/config` says.
    var sshPort: Int?
    /// Path of the private key. Nil leaves the choice to `ssh`.
    var keyPath: String?
    var localPort = 0
    /// Host as seen from the server: `127.0.0.1` is the server itself.
    var remoteHost = "127.0.0.1"
    var remotePort = 0

    var title: String { name.isEmpty ? server : name }
    var url: URL? { URL(string: "http://localhost:\(localPort)") }

    /// What the user would type in a terminal.
    var command: String {
        let key = keyPath.map { path in
            path.contains(where: { !$0.isLetter && !$0.isNumber && !"/._-".contains($0) })
                ? "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
                : (path as NSString).abbreviatingWithTildeInPath
        }
        return (["ssh", "-N"] + arguments(key: key) + [server]).joined(separator: " ")
    }

    var connectionArguments: [String] { arguments(key: keyPath) }

    private func arguments(key: String?) -> [String] {
        ["-L", "\(localPort):\(remoteHost):\(remotePort)"]
            + (sshPort.map { ["-p", String($0)] } ?? [])
            + (key.map { ["-i", $0] } ?? [])
    }

    var isValid: Bool {
        let ports = [localPort, remotePort] + (sshPort.map { [$0] } ?? [])
        return ports.allSatisfy((1...65535).contains)
            // A leading dash would be read as an option by `ssh`.
            && [server, remoteHost].allSatisfy {
                !$0.isEmpty && !$0.hasPrefix("-") && !$0.contains(where: \.isWhitespace)
            }
    }
}

enum TunnelState: Equatable {
    case closed
    case connecting
    case open
    /// `detail` is everything `ssh` printed.
    case failed(message: String, detail: String)
}

/// Saves the tunnels and runs one `ssh` process for each open one. They close with the app.
class TunnelManager: ObservableObject {
    @Published private(set) var tunnels: [SSHTunnel] {
        didSet { defaults.set(try? JSONEncoder().encode(tunnels), forKey: Self.key) }
    }
    @Published private var states: [SSHTunnel.ID: TunnelState] = [:]

    /// A running `ssh`. Kept until it has exited, since it holds the local port until then.
    private class Connection {
        let process = Process()
        var output = ""
        var isClosing = false
        var reopens = false
    }

    private static let key = "sshTunnels"
    /// Printed by `ssh` itself, through `LocalCommand`, once logged in with the port forwarded.
    private static let openMarker = "nkeyboard-tunnel-open"
    private var connections: [SSHTunnel.ID: Connection] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tunnels =
            defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([SSHTunnel].self, from: $0) } ?? []
    }

    var openCount: Int { states.values.count { $0 == .open } }

    func state(of tunnel: SSHTunnel) -> TunnelState { states[tunnel.id] ?? .closed }

    func isOn(_ tunnel: SSHTunnel) -> Bool {
        [.connecting, .open].contains(state(of: tunnel))
    }

    // MARK: - Saved tunnels

    /// Adds the tunnel, or replaces the one with the same id. An open one reconnects if needed.
    func save(_ tunnel: SSHTunnel) {
        guard let index = tunnels.firstIndex(where: { $0.id == tunnel.id }) else {
            tunnels.append(tunnel)
            return
        }
        let old = tunnels[index]
        tunnels[index] = tunnel
        guard old.command != tunnel.command else { return }
        let wasOn = isOn(tunnel)
        close(tunnel)
        if wasOn { open(tunnel) }
    }

    func delete(_ tunnel: SSHTunnel) {
        close(tunnel)
        tunnels.removeAll { $0.id == tunnel.id }
    }

    // MARK: - Connections

    func open(_ tunnel: SSHTunnel) {
        if let connection = connections[tunnel.id] {
            // Still closing: start again once it has let go of the port.
            if connection.isClosing {
                connection.reopens = true
                states[tunnel.id] = .connecting
            }
            return
        }

        let connection = Connection()
        let process = connection.process
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        var options = [
            "ConnectTimeout=10",
            "ExitOnForwardFailure=yes",
            // Notice a dead connection, after sleep or a network change.
            "ServerAliveInterval=15",
            "ServerAliveCountMax=3",
            // A shared connection would keep the port open after this process has exited.
            "ControlMaster=no",
            "ControlPath=none",
            "PermitLocalCommand=yes",
            "LocalCommand=echo \(Self.openMarker)",
        ]
        // Else the agent's keys are tried too, and the server may refuse after too many.
        if tunnel.keyPath != nil { options.append("IdentitiesOnly=yes") }
        process.arguments =
            ["-N", "-T"] + options.flatMap { ["-o", $0] } + tunnel.connectionArguments
            + ["--", tunnel.server]
        process.environment = AskPass.environment(title: tunnel.title)
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            states[tunnel.id] = .failed(message: error.localizedDescription, detail: "")
            return
        }
        connections[tunnel.id] = connection
        states[tunnel.id] = .connecting

        let id = tunnel.id
        // Read all along: `ssh` would block once the pipe is full.
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                if data.isEmpty {
                    self?.didExit(id)
                } else {
                    self?.didPrint(String(decoding: data, as: UTF8.self), id)
                }
            }
        }
    }

    func close(_ tunnel: SSHTunnel) {
        states[tunnel.id] = nil
        guard let connection = connections[tunnel.id] else { return }
        connection.reopens = false
        connection.isClosing = true
        connection.process.terminate()
    }

    func closeAll() { tunnels.forEach(close) }

    private func didPrint(_ text: String, _ id: SSHTunnel.ID) {
        guard let connection = connections[id] else { return }
        // An open tunnel prints a line for each refused connection: keep the end only.
        connection.output = String((connection.output + text).suffix(4000))
        if !connection.isClosing, states[id] == .connecting,
            connection.output.contains(Self.openMarker)
        {
            connection.output = ""
            states[id] = .open
        }
    }

    private func didExit(_ id: SSHTunnel.ID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        if connection.isClosing {
            if connection.reopens, let tunnel = tunnels.first(where: { $0.id == id }) {
                open(tunnel)
            }
            return
        }
        guard let tunnel = tunnels.first(where: { $0.id == id }) else { return }
        let output = connection.output.trimmingCharacters(in: .whitespacesAndNewlines)
        states[id] = .failed(
            message: states[id] == .open
                ? "Connection lost" : Self.message(for: output, tunnel: tunnel),
            detail: output)
    }

    /// Turns the usual `ssh` errors into what to do about them.
    private static func message(for output: String, tunnel: SSHTunnel) -> String {
        if output.contains("Address already in use") {
            return "Port \(tunnel.localPort) is already in use on this Mac"
        }
        if output.contains("IDENTIFICATION HAS CHANGED") {
            return "The server's key has changed: check that it is really your server"
        }
        if output.contains("Host key verification failed") {
            return "The server isn't trusted: connect once in Terminal"
        }
        if let path = tunnel.keyPath {
            let name = (path as NSString).lastPathComponent
            if output.contains("not accessible") { return "SSH key \(name) can't be read" }
            if output.contains("UNPROTECTED PRIVATE KEY FILE") {
                return "Other users can read \(name): run chmod 600 on it"
            }
        }
        if output.contains("Permission denied") {
            return "Login refused: wrong user, password or SSH key"
        }
        return output.split(whereSeparator: \.isNewline).last.map(String.init)
            ?? "Couldn't connect"
    }
}
