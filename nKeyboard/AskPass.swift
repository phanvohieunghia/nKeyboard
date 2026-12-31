//
//  AskPass.swift
//  nKeyboard
//

import AppKit

/// Asks what `ssh` would ask in a terminal: a password, a key's passphrase, whether to trust a new
/// server.
///
/// `ssh` runs the program named in `SSH_ASKPASS` with the question as its argument and reads the
/// answer from its output. That program is this app: started with `titleKey` set, it only shows
/// the question and quits. The answer goes straight to `ssh` and is never saved.
enum AskPass {
    /// Holds the name of the tunnel.
    private static let titleKey = "NKEYBOARD_ASKPASS_TITLE"

    /// Environment that makes `ssh` ask through this app.
    static func environment(title: String) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["SSH_ASKPASS"] = Bundle.main.executablePath
        // Without a terminal, `ssh` would otherwise ask only if `DISPLAY` is set.
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment[titleKey] = title
        return environment
    }

    /// Shows the question and quits, if `ssh` started this process to ask one.
    static func runIfNeeded() {
        let environment = ProcessInfo.processInfo.environment
        guard let title = environment[titleKey], CommandLine.arguments.count > 1 else { return }
        // Only a notice, such as "touch your security key": there is nothing to answer.
        if environment["SSH_ASKPASS_PROMPT"] == "none" { exit(0) }

        // The tunnel was closed meanwhile: the question no longer matters.
        let ssh = getppid()
        let watcher = DispatchSource.makeProcessSource(
            identifier: ssh, eventMask: .exit, queue: .global())
        watcher.setEventHandler { exit(1) }
        watcher.resume()
        if getppid() != ssh { exit(1) }

        if let answer = ask(CommandLine.arguments[1], title: title) {
            print(answer)
            exit(0)
        }
        // An empty answer would only make `ssh` ask again: stop it.
        FileHandle.standardError.write(Data("Cancelled\n".utf8))
        kill(ssh, SIGTERM)
        exit(1)
    }

    /// The answer, or nil if the user cancelled.
    private static func ask(_ question: String, title: String) -> String? {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let isNewServer = question.contains("(yes/no")

        let alert = NSAlert()
        alert.messageText = isNewServer ? "Trust the server of “\(title)”?" : "Open “\(title)”"
        alert.informativeText =
            isNewServer
            // The last line tells what to type, which the buttons replace.
            ? question.split(separator: "\n").dropLast().joined(separator: "\n") : question
        alert.addButton(withTitle: isNewServer ? "Trust and Connect" : "Connect")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        if !isNewServer {
            field.setAccessibilityLabel(question)
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        // This process may not be allowed to come to the front: at least stay visible.
        alert.window.level = .floating
        app.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return isNewServer ? "yes" : field.stringValue
    }
}
