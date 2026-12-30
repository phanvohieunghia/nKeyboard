//
//  TopProcesses.swift
//  nKeyboard
//

import Darwin
import Foundation

/// A process and how much CPU or memory it uses.
nonisolated struct TopProcess: Identifiable, Sendable {
    let pid: pid_t
    let name: String
    /// Ready to show: "12%" (of one core, as in Activity Monitor) or "1.2 GB".
    let usage: String
    var id: pid_t { pid }

    static let count = 5

    /// Seconds between two readings while they are on screen. `top` costs half a second of CPU.
    static func interval(_ group: MetricGroup) -> Double { group == .ram ? 10 : 3 }

    static func isAvailable(_ group: MetricGroup) -> Bool { group == .cpu || group == .ram }

    /// The processes using the most CPU or memory. Asks `ps` and `top`, which may look at every
    /// process: an app can only measure those of its own user.
    static func read(_ group: MetricGroup) async -> [TopProcess] {
        await Task.detached(priority: .userInitiated) {
            switch group {
            case .cpu:
                parse(run("/bin/ps", ["-Aceo", "pid=,pcpu=,comm=", "-r"])) { text in
                    Double(text.replacingOccurrences(of: ",", with: ".")).map(
                        MetricUnit.percent.text)
                }
            case .ram:
                parse(
                    run(
                        "/usr/bin/top",
                        ["-l", "1", "-o", "mem", "-n", "\(count)", "-stats", "pid,mem,command"]),
                    usage: memory)
            default: []
            }
        }.value
    }

    /// Reads lines made of a pid, a usage and a name, and skips all others.
    static func parse(_ output: String, usage: (String) -> String?) -> [TopProcess] {
        var result: [TopProcess] = []
        for line in output.split(separator: "\n") where result.count < count {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = pid_t(fields[0]),
                let usage = usage(String(fields[1]))
            else { continue }
            let name = fields[2].trimmingCharacters(in: .whitespaces)
            result.append(TopProcess(pid: pid, name: fullName(of: pid) ?? name, usage: usage))
        }
        return result
    }

    /// Turns `top`'s "2632M" (or "2632M+", when growing) into "2.6 GB".
    static func memory(_ text: String) -> String? { bytes(text).map(MetricUnit.memory.text) }

    static func bytes(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: ["+", "-"])
        let scales: [Character: Double] = ["B": 1, "K": 1024, "M": 1_048_576, "G": 1_073_741_824]
        guard let last = text.last, let scale = scales[last], let number = Double(text.dropLast())
        else { return nil }
        return number * scale
    }

    /// `top` cuts names to 16 characters.
    private static func fullName(of pid: pid_t) -> String? {
        path(of: pid).map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
