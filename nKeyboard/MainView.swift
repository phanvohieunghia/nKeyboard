//
//  MainView.swift
//  nKeyboard
//

import Combine
import SwiftUI

/// A page of the main window.
enum AppPage: Hashable {
    case overview
    case monitor(MetricGroup)
    case displays
    case ports
    case tunnels
    case settings
}

/// The page shown in the main window. Shared with its controller, so that the menu bar can change it.
class AppNavigation: ObservableObject {
    @Published var page: AppPage? = .overview
}

/// Content of the app's only window: every page in one sidebar.
struct MainView: View {
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var features: AppFeatures
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tunnels: TunnelManager
    let brightness: BrightnessManager
    let manager: InputSourceManager
    let notifier: AlertNotifier
    let scanner: PortScanner
    let folderScanner: FolderScanner

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.page) {
                if features.isOn(.monitor) {
                    Section("Monitor") {
                        Label("Overview", systemImage: "square.grid.2x2").tag(AppPage.overview)
                        ForEach(MetricGroup.allCases) { group in
                            Label(group.title, systemImage: group.symbolName)
                                .badge(sidebarValue(group))
                                .tag(AppPage.monitor(group))
                        }
                    }
                }
                Section("nKeyboard") {
                    if features.isOn(.brightness) {
                        Label("Displays", systemImage: "sun.max").tag(AppPage.displays)
                    }
                    if features.isOn(.ports) {
                        Label("Listening Ports", systemImage: "powerplug").tag(AppPage.ports)
                    }
                    if features.isOn(.tunnels) {
                        Label("SSH Tunnels", systemImage: "terminal")
                            .badge(tunnels.openCount)
                            .tag(AppPage.tunnels)
                    }
                    Label("Settings", systemImage: "gearshape").tag(AppPage.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            switch page {
            case .overview:
                OverviewView(monitor: monitor) { navigation.page = .monitor($0) }
                    .navigationTitle("Overview")
            case .monitor(let group):
                MonitorDetailView(
                    monitor: monitor, folderScanner: folderScanner, group: group,
                    canUninstall: features.isOn(.uninstaller)
                )
                // Start each group with its own scroll position and hover state.
                .id(group)
                .navigationTitle(group.title)
            case .displays:
                BrightnessView(manager: brightness)
                    .navigationTitle("Displays")
            case .ports:
                PortListView(scanner: scanner)
                    .onAppear { scanner.refresh() }
                    .navigationTitle("Listening Ports")
            case .tunnels:
                TunnelListView(manager: tunnels)
                    .navigationTitle("SSH Tunnels")
            case .settings:
                SettingsView(
                    features: features, manager: manager, windowMover: manager.windowMover,
                    monitor: monitor,
                    notifier: notifier
                )
                .navigationTitle("Settings")
            }
        }
        .frame(minWidth: 600, minHeight: 400)
    }

    /// The chosen page, or the settings if its feature is off.
    private var page: AppPage {
        let page = navigation.page ?? .overview
        return features.isAvailable(page) ? page : .settings
    }

    private func sidebarValue(_ group: MetricGroup) -> Text? {
        guard monitor.settings[group].isEnabled else { return Text("Off") }
        return monitor.readings[group]?.text(group.alertKey).map { Text(verbatim: $0) }
    }
}
