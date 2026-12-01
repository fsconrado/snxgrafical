import SwiftUI

@main
struct SNXMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: VPNStore

    init() {
        let vpnStore = VPNStore()
        _store = StateObject(wrappedValue: vpnStore)
        appDelegate.store = vpnStore
    }

    var body: some Scene {
        Window("SNXMac", id: "main") {
            MainWindowView()
                .environmentObject(store)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 960, height: 640)

        MenuBarExtra {
            MenuBarPopoverView()
                .environmentObject(store)
        } label: {
            MenuBarIconView(state: store.connectionState)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}
