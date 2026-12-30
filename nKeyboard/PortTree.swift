//
//  PortTree.swift
//  nKeyboard
//

import Foundation

/// One visible line of the folder tree.
nonisolated enum PortTreeRow: Identifiable {
    case folder(path: String, name: String, depth: Int, count: Int)
    case port(ListeningPort, title: String, depth: Int)

    var id: String {
        switch self {
        case .folder(let path, _, _, _): "folder:\(path)"
        case .port(let item, _, _): "port:\(item.id)"
        }
    }
}

/// Groups ports by the folder their process runs in.
///
/// Folders leading to a single subfolder are joined into one line (`noivegao/apps`), and a folder
/// holding a single port becomes that port's title, which keeps the tree shallow.
nonisolated struct PortTree {
    private struct Node {
        var children: [String: Node] = [:]
        var ports: [ListeningPort] = []

        var count: Int { children.values.reduce(ports.count) { $0 + $1.count } }

        mutating func insert(_ item: ListeningPort, at path: ArraySlice<String>) {
            guard let first = path.first else {
                ports.append(item)
                return
            }
            children[first, default: Node()].insert(item, at: path.dropFirst())
        }
    }

    private var root = Node()

    init(_ ports: [ListeningPort], home: String = NSHomeDirectory()) {
        for item in ports {
            root.insert(item, at: Self.components(of: item.folder, home: home)[...])
        }
    }

    /// The lines to show, skipping the contents of `collapsed` folder paths.
    func rows(collapsed: Set<String>) -> [PortTreeRow] {
        var rows: [PortTreeRow] = []
        for (name, node) in Self.sorted(root.children) {
            Self.append(node, name: name, path: name, depth: 0, collapsed: collapsed, to: &rows)
        }
        // Processes without a meaningful folder: apps started by macOS, mostly.
        if !root.ports.isEmpty {
            rows.append(.folder(path: "", name: "Other", depth: 0, count: root.ports.count))
            if !collapsed.contains("") {
                rows += root.ports.map { .port($0, title: $0.processName, depth: 1) }
            }
        }
        return rows
    }

    private static func append(
        _ node: Node, name: String, path: String, depth: Int, collapsed: Set<String>,
        to rows: inout [PortTreeRow]
    ) {
        if node.ports.isEmpty, node.children.count == 1, let (child, next) = node.children.first {
            append(
                next, name: "\(name)/\(child)", path: "\(path)/\(child)", depth: depth,
                collapsed: collapsed, to: &rows)
            return
        }
        if node.children.isEmpty, node.ports.count == 1 {
            rows.append(.port(node.ports[0], title: name, depth: depth))
            return
        }
        rows.append(.folder(path: path, name: name, depth: depth, count: node.count))
        guard !collapsed.contains(path) else { return }
        rows += node.ports.map { .port($0, title: $0.processName, depth: depth + 1) }
        for (child, next) in sorted(node.children) {
            append(
                next, name: child, path: "\(path)/\(child)", depth: depth + 1,
                collapsed: collapsed, to: &rows)
        }
    }

    private static func sorted(_ children: [String: Node]) -> [(String, Node)] {
        children.sorted {
            let (left, right) = (rank($0.key), rank($1.key))
            return left == right
                ? $0.key.localizedStandardCompare($1.key) == .orderedAscending : left < right
        }
        .map { ($0.key, $0.value) }
    }

    /// Puts the user's own folders first, then app data, then those outside the home folder.
    private static func rank(_ name: String) -> Int {
        if name.hasPrefix("/") { return 2 }
        return name.hasPrefix("~/.") || name == "~/Library" ? 1 : 0
    }

    /// Path components with the first one kept rooted: `~/code`, `web` or `/opt`, `homebrew`.
    private static func components(of folder: URL?, home: String) -> [String] {
        guard let path = folder?.path else { return [] }
        let isInHome = path.hasPrefix(home + "/")
        let relative = isInHome ? path.dropFirst(home.count) : path[...]
        var parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return [] }
        parts[0] = (isInHome ? "~/" : "/") + parts[0]
        return parts
    }
}
