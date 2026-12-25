import SwiftUI
import AppKit
import ServiceManagement

extension Model { static let shared = Model() }   // made on first use, so the command line never creates one

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        MainWindow.shared.open(.shared, showing: !openedAtLogin)
        openAtLogin()
    }

    /// macOS says when it opened an app as a login item. In case it doesn't, anything in the first minute after login counts.
    private var openedAtLogin: Bool {
        let e = NSAppleEventManager.shared().currentAppleEvent
        if e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) { return true }
        guard SMAppService.mainApp.status == .enabled,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let began = System.processes()[dock.processIdentifier]?.started else { return false }
        return Date().timeIntervalSince1970 - began < 60
    }

    /// Asked for once, from the installed app only. After that, the choice in System Settings stands.
    private func openAtLogin() {
        let kept = UserDefaults.standard
        guard Bundle.main.bundlePath.hasPrefix(NSHomeDirectory() + "/Applications/"), !kept.bool(forKey: "askedForLogin") else { return }
        do { try SMAppService.mainApp.register(); kept.set(true, forKey: "askedForLogin") }
        catch { NSLog("Satsuma can't open at login: %@", error.localizedDescription) }
        kept.set(SMAppService.mainApp.status.rawValue, forKey: "loginStatus")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { MainWindow.shared.show(); return false }
}

struct SatsumaApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @ObservedObject private var model = Model.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            // A crash shows here until someone has looked.
            Image(systemName: model.trouble.isEmpty ? "wrench.and.screwdriver" : "exclamationmark.triangle")
                .accessibilityLabel(model.trouble.isEmpty ? "Satsuma" : "Satsuma: \(model.trouble.joined(separator: ", ")) stopped")
            if model.runningCount > 0 { Text("\(model.runningCount)") }
        }
        .menuBarExtraStyle(.window)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--render", arguments.count > 1 {
    MainActor.assumeIsolated { render(arguments) }
} else if let first = arguments.first, !first.hasPrefix("-") {
    exit(runCLI(arguments))
} else if (CommandLine.arguments[0] as NSString).lastPathComponent == "satsuma" || arguments.first == "--help" {
    print(usage)
} else {
    SatsumaApp.main()
}
