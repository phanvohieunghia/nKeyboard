//
//  AppDataMatcher.swift
//  nKeyboard
//

import Foundation

/// Finds which app each scanned folder belongs to. macOS keeps no such list, so this goes by the
/// names of the folders: an app's data is usually stored under its name or bundle identifier.
nonisolated struct AppDataMatcher {
    private struct App {
        let folder: FolderSize
        let name: String
        let bundleID: String
        /// Names its data may be stored under, simplified.
        let names: Set<String>
        var parts: [FolderSize]
    }

    private var apps: [App]

    /// The installed apps, each with its app file and its data as children. Largest first.
    static func group(_ folders: [FolderSize]) -> [FolderSize] {
        var matcher = AppDataMatcher(apps: folders.flatMap(installedApps))
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for folder in folders {
            matcher.assign(folder, home: home)
        }
        return matcher.apps.map { app in
            FolderSize(
                id: "app:" + app.folder.id, url: app.folder.url, label: app.name,
                bytes: app.parts.reduce(0) { $0 + $1.bytes },
                children: app.parts.sorted { $0.bytes > $1.bytes })
        }
        .sorted { $0.bytes > $1.bytes }
    }

    private static func installedApps(in folder: FolderSize) -> [App] {
        guard folder.url.pathExtension == "app" else {
            // Apps are also found inside other folders, such as build products.
            let isApplications = folder.url.path.split(separator: "/").contains("Applications")
            return isApplications ? folder.children.flatMap(installedApps) : []
        }
        let name = folder.url.deletingPathExtension().lastPathComponent
        let info = Bundle(url: folder.url)?.infoDictionary ?? [:]
        let otherNames = ["CFBundleName", "CFBundleDisplayName"].compactMap { info[$0] as? String }
        return [
            App(
                folder: folder, name: name,
                bundleID: (info["CFBundleIdentifier"] as? String ?? "").lowercased(),
                names: Set(([name] + otherNames).map(simplified)).subtracting([""]),
                parts: [folder.labeledWithPath])
        ]
    }

    /// Data that isn't stored under the name of its app.
    private static let knownFolders = [
        "~/Library/Developer/Xcode": "com.apple.dt.xcode",
        "~/Library/Developer/CoreSimulator": "com.apple.dt.xcode",
        "/Library/Developer/CoreSimulator": "com.apple.dt.xcode",
        "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime": "com.apple.dt.xcode",
        "~/Library/Android": "com.google.android.studio",
        "~/.android": "com.google.android.studio",
        "~/.vscode": "com.microsoft.vscode",
        "~/.docker": "com.docker.docker",
        "~/Library/Application Support/ZaloData": "com.vng.zalo",
    ]

    /// Library folders that hold one folder per app.
    private static let dataFolders: Set<String> = [
        "Application Support", "Caches", "Containers", "Group Containers", "Logs", "HTTPStorages",
        "WebKit", "Saved Application State", "Application Scripts",
    ]

    private mutating func assign(_ folder: FolderSize, home: String) {
        let path = folder.displayPath
        if let id = Self.knownFolders[path],
            let index = apps.firstIndex(where: { $0.bundleID == id })
        {
            apps[index].parts.append(folder.labeledWithPath)
        } else if folder.url.deletingLastPathComponent().path == home + "/Library",
            Self.dataFolders.contains(folder.url.lastPathComponent)
        {
            for child in folder.children { assignData(child) }
        } else {
            for child in folder.children
            where Self.knownFolders.keys.contains(where: {
                $0 == child.displayPath || $0.hasPrefix(child.displayPath + "/")
            }) {
                assign(child, home: home)
            }
        }
    }

    private mutating func assignData(_ folder: FolderSize) {
        let name = folder.url.lastPathComponent
        if let id = Self.knownFolders[folder.displayPath],
            let index = apps.firstIndex(where: { $0.bundleID == id })
        {
            apps[index].parts.append(folder.labeledWithPath)
        } else if let index = owner(of: [name]) {
            apps[index].parts.append(folder.labeledWithPath)
        } else {
            // Folder of a company, such as "Google/Chrome" or "JetBrains/DataGrip2026.1".
            for child in folder.children {
                if let index = owner(of: child.url.lastPathComponent, company: name) {
                    apps[index].parts.append(child.labeledWithPath)
                }
            }
        }
    }

    /// App a folder inside a company's folder belongs to. The company must be the app's own, so
    /// that a folder another app named after this one isn't taken for its data.
    private func owner(of name: String, company: String) -> Int? {
        if let index = owner(of: [company + name]) { return index }
        guard let index = owner(of: [name]) else { return nil }
        let id = apps[index].bundleID
        let isOwn = id.split(separator: ".").contains { $0 == company.lowercased() }
        return isOwn || (id.contains(".") && name.lowercased().contains(id)) ? index : nil
    }

    private func owner(of folderNames: [String]) -> Int? {
        for folderName in folderNames {
            let simple = Self.simplified(folderName)
            if let index = apps.firstIndex(where: { $0.names.contains(simple) }) { return index }
            // "TEAMID.com.company.app", "group.com.company.app", "com.company.app.helper"
            let dotted = "." + folderName.lowercased() + "."
            let matches = apps.indices.filter {
                apps[$0].bundleID.contains(".") && dotted.contains("." + apps[$0].bundleID + ".")
            }
            if let best = matches.max(by: { apps[$0].bundleID.count < apps[$1].bundleID.count }) {
                return best
            }
        }
        return nil
    }

    /// Everything of an app the scan doesn't list because it is small or can't be measured:
    /// preferences, saved state, background services... `installed` are all apps, so that a file
    /// goes to the one it fits best. `parts` are the files already known.
    static func smallFiles(of app: URL, installed: [URL], parts: [URL]) -> [URL] {
        let folders = installed.map {
            FolderSize(id: $0.path, url: $0, label: "", bytes: 0, children: [])
        }
        let matcher = AppDataMatcher(apps: folders.flatMap(installedApps))
        guard let index = matcher.apps.firstIndex(where: { $0.folder.url.path == app.path })
        else { return [] }
        let companies = matcher.apps[index].bundleID.split(separator: ".").map(String.init)
        let home = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        let services = ["LaunchAgents", "LaunchDaemons"]
        var found: [URL] = []
        for library in [home, URL(fileURLWithPath: "/Library")] {
            let names = dataFolders.union(services + ["Preferences", "PrivilegedHelperTools"])
            for name in names.sorted() {
                for item in contents(of: library.appending(path: name)) {
                    let itemName = item.lastPathComponent
                    if matcher.owner(of: [itemName]) == index {
                        found.append(item)
                    } else if services.contains(name) {
                        if runsProgram(item, in: parts) { found.append(item) }
                    } else if companies.contains(itemName.lowercased()) {
                        found += contents(of: item).filter {
                            matcher.owner(of: $0.lastPathComponent, company: itemName) == index
                        }
                    }
                }
            }
        }
        return found.filter { file in
            !parts.contains { file.path == $0.path || file.path.hasPrefix($0.path + "/") }
        }
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            ?? []
    }

    /// Whether a background service starts a program stored in one of the folders.
    private static func runsProgram(_ service: URL, in folders: [URL]) -> Bool {
        guard let data = try? Data(contentsOf: service),
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let values = list as? [String: Any],
            let program = values["Program"] as? String
                ?? (values["ProgramArguments"] as? [String])?.first
        else { return false }
        return folders.contains { program.hasPrefix($0.path + "/") }
    }

    /// Lower case, without spaces and the version at the end.
    private static func simplified(_ name: String) -> String {
        var name = name.lowercased().filter { !$0.isWhitespace }
        while let last = name.last, last.isNumber || last == ".", name.count > 1 {
            name.removeLast()
        }
        return name
    }
}
