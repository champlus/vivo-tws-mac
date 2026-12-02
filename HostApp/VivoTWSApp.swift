import AppKit
import SwiftUI
import WidgetKit

@main
struct VivoTWSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var manager = TwsBluetoothManager.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(manager: manager)
        } label: {
            Image(systemName: "earbuds")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        _ = TwsBluetoothManager.shared
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleDeepLink(url)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "vivotws" else { return }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        Task { @MainActor in
            let mgr = TwsBluetoothManager.shared
            switch (host, path) {
            case ("mode", "anc"):
                mgr.setNoiseMode(.anc)
            case ("mode", "transparency"):
                mgr.setNoiseMode(.transparency)
            case ("mode", "off"):
                mgr.setNoiseMode(.off)
            case ("refresh", _):
                mgr.refresh(forceConnect: true)
            default:
                mgr.refresh(forceConnect: false)
            }
        }
    }
}

// MARK: - Ultra-Minimal Apple Control Center Menu Bar Popover
struct MenuBarPanelView: View {
    @ObservedObject var manager: TwsBluetoothManager
    @State private var launchAtLogin: Bool = LaunchAgentHelper.isEnabled()
    @State private var hoverQuit = false

    private var minBattery: Int? {
        let s = manager.snapshot
        guard s.connected else { return nil }
        let valid = [s.leftBattery, s.rightBattery].filter { $0 >= 0 && $0 <= 100 }
        return valid.min()
    }

    var body: some View {
        let s = manager.snapshot
        VStack(spacing: 12) {
            // Header: Battery Ring (click to sync) + Title + Clean Battery %
            HStack(spacing: 10) {
                Button {
                    manager.refresh(forceConnect: true)
                } label: {
                    MenuBatteryRing(percent: minBattery, connected: s.connected)
                }
                .buttonStyle(.plain)
                .help(L10n.text("tip.sync"))

                VStack(alignment: .leading, spacing: 1) {
                    Text(s.deviceName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)

                    if !s.localizedStatusNote.isEmpty {
                        Text(s.localizedStatusNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else if !s.connected {
                        Text(L10n.text("status.disconnected"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 4)

                if let pct = minBattery {
                    Text("\(pct)%")
                        .font(.system(size: 18, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }

            // Pure Icon-Only Apple Control Center 3-Mode Row
            HStack(spacing: 0) {
                controlModeCircle(mode: .anc, active: s.connected && (s.noiseMode == .anc || s.noiseMode == .auto))
                Spacer(minLength: 0)
                controlModeCircle(mode: .transparency, active: s.connected && s.noiseMode == .transparency)
                Spacer(minLength: 0)
                controlModeCircle(mode: .off, active: s.connected && s.noiseMode == .off)
            }
            .padding(.horizontal, 12)

            // Contextual Sub-Mode Picker (only shown when connected & in ANC / Transparency)
            if s.connected && (s.noiseMode == .anc || s.noiseMode == .auto) {
                Picker("", selection: Binding(
                    get: { s.ancLevel },
                    set: { manager.setNoiseMode(.anc, ancLevel: $0) }
                )) {
                    Text(AncLevel.deep.title).tag(AncLevel.deep)
                    Text(AncLevel.standard.title).tag(AncLevel.standard)
                    Text(AncLevel.low.title).tag(AncLevel.low)
                    Text(AncLevel.smart.title).tag(AncLevel.smart)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            } else if s.connected && s.noiseMode == .transparency {
                Picker("", selection: Binding(
                    get: { s.transEffect },
                    set: { manager.setNoiseMode(.transparency, transEffect: $0) }
                )) {
                    Text(TransparencyEffect.standard.title).tag(TransparencyEffect.standard)
                    Text(TransparencyEffect.clear.title).tag(TransparencyEffect.clear)
                    Text(TransparencyEffect.voice.title).tag(TransparencyEffect.voice)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            Divider().opacity(0.6)

            // Quiet Single-Line Footer (Settings tucked in native Menu + Quit)
            HStack {
                Menu {
                    Toggle(L10n.text("pref.launch_at_login"), isOn: Binding(
                        get: { launchAtLogin },
                        set: { newVal in
                            LaunchAgentHelper.setEnabled(newVal)
                            launchAtLogin = LaunchAgentHelper.isEnabled()
                        }
                    ))

                    Toggle(L10n.text("pref.persistent_sync"), isOn: $manager.persistentSync)

                    if manager.pairedTwsDevices.count > 1 {
                        Divider()
                        ForEach(manager.pairedTwsDevices, id: \.address) { item in
                            Button(item.name) {
                                manager.selectDevice(address: item.address, name: item.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L10n.text("tip.preferences"))

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text(L10n.text("action.quit"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(hoverQuit ? Color.primary : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(hoverQuit ? 0.08 : 0.0))
                        )
                }
                .buttonStyle(.plain)
                .onHover { hoverQuit = $0 }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 224)
    }

    private func controlModeCircle(mode: NoiseMode, active: Bool) -> some View {
        Button {
            manager.setNoiseMode(mode)
        } label: {
            ZStack {
                Circle()
                    .fill(active ? Color(nsColor: .systemBlue) : Color.primary.opacity(0.085))
                    .frame(width: 40, height: 40)
                Image(systemName: mode.sfSymbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(mode.title)
    }
}

struct MenuBatteryRing: View {
    let percent: Int?
    let connected: Bool

    private var progress: Double {
        guard connected, let p = percent, p >= 0 else { return 0 }
        return min(1.0, max(0.0, Double(p) / 100.0))
    }

    private var ringColor: Color {
        guard connected, let p = percent, p >= 0 else {
            return Color.secondary.opacity(0.28)
        }
        if p <= 15 { return Color(nsColor: .systemRed) }
        if p <= 25 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemGreen)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 3.6)
            if connected && progress > 0 {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: "earbuds")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(connected ? Color.primary : Color.secondary)
        }
        .padding(1.8)
        .frame(width: 36, height: 36)
    }
}

/// Manages a clean user LaunchAgent plist so the app can optionally start at login without Xcode SMAppService signing issues.
enum LaunchAgentHelper {
    private static let label = "com.cham.vivotws.mac"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            let execPath = Bundle.main.executablePath ?? "/Applications/VivoTWS.app/Contents/MacOS/VivoTWS"
            let dict: [String: Any] = [
                "Label": label,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            try? FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}
