import Foundation

/// Lightweight automatic system-language localization (Simplified Chinese & English).
/// Follows macOS system language via Bundle `.lproj` tables with safe runtime fallback.
public enum L10n {
    public static var isChinese: Bool {
        let preferred = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return preferred.lowercased().hasPrefix("zh")
    }

    public static func text(_ key: String) -> String {
        let sentinel = "__MISSING__"
        let localized = Bundle.main.localizedString(forKey: key, value: sentinel, table: nil)
        if localized != sentinel {
            return localized
        }
        return (isChinese ? zhFallback[key] : enFallback[key]) ?? enFallback[key] ?? key
    }

    /// Resolves either a localization key (e.g. "status.wear_required") or plain text.
    public static func resolveNote(_ note: String) -> String {
        guard !note.isEmpty else { return "" }
        if zhFallback[note] != nil || enFallback[note] != nil {
            return text(note)
        }
        return note
    }

    private static let zhFallback: [String: String] = [
        "mode.anc": "降噪",
        "mode.transparency": "通透",
        "mode.off": "关闭",
        "mode.auto": "自适应",
        "mode.unknown": "未知",
        "anc.deep": "深度",
        "anc.standard": "常规",
        "anc.low": "轻度",
        "anc.smart": "智能",
        "trans.standard": "标准",
        "trans.clear": "清晰",
        "trans.voice": "人声",
        "status.disconnected": "未连接",
        "status.wear_required": "请先佩戴耳机",
        "status.channel_busy": "通道忙，请稍后重试",
        "tip.sync": "点击同步状态",
        "tip.preferences": "偏好设置",
        "pref.launch_at_login": "登录时自动启动",
        "pref.persistent_sync": "常驻实时同步",
        "action.quit": "退出",
        "widget.display_name": "vivo TWS",
        "widget.description": "实时查看 vivo / iQOO 耳机电量，一键切换降噪、通透与关闭模式。"
    ]

    private static let enFallback: [String: String] = [
        "mode.anc": "Noise Cancellation",
        "mode.transparency": "Transparency",
        "mode.off": "Off",
        "mode.auto": "Adaptive",
        "mode.unknown": "Unknown",
        "anc.deep": "Deep",
        "anc.standard": "Normal",
        "anc.low": "Mild",
        "anc.smart": "Smart",
        "trans.standard": "Standard",
        "trans.clear": "Clear",
        "trans.voice": "Vocal",
        "status.disconnected": "Disconnected",
        "status.wear_required": "Put earbuds in ear",
        "status.channel_busy": "Channel busy, retry",
        "tip.sync": "Click to sync status",
        "tip.preferences": "Preferences",
        "pref.launch_at_login": "Launch at Login",
        "pref.persistent_sync": "Real-Time Sync",
        "action.quit": "Quit",
        "widget.display_name": "vivo TWS",
        "widget.description": "Monitor vivo / iQOO earbud battery and switch ANC, Transparency, and Off modes."
    ]
}

public enum NoiseMode: Int, Codable, CaseIterable, Sendable {
    case anc = 0
    case off = 1
    case transparency = 2
    case auto = 4
    case unknown = -1

    public var title: String {
        switch self {
        case .anc: return L10n.text("mode.anc")
        case .transparency: return L10n.text("mode.transparency")
        case .off: return L10n.text("mode.off")
        case .auto: return L10n.text("mode.auto")
        case .unknown: return L10n.text("mode.unknown")
        }
    }

    public var sfSymbol: String {
        switch self {
        case .anc: return "person.and.background.striped.horizontal"
        case .transparency: return "person.and.background.dotted"
        case .off: return "person.fill"
        case .auto: return "waveform.badge.magnifyingglass"
        case .unknown: return "earbuds"
        }
    }
}

public enum AncLevel: Int, Codable, CaseIterable, Sendable {
    case standard = 0
    case low = 1
    case deep = 2
    case smart = 3

    public var title: String {
        switch self {
        case .deep: return L10n.text("anc.deep")
        case .standard: return L10n.text("anc.standard")
        case .low: return L10n.text("anc.low")
        case .smart: return L10n.text("anc.smart")
        }
    }
}

public enum TransparencyEffect: Int, Codable, CaseIterable, Sendable {
    case standard = 1
    case voice = 2
    case clear = 3

    public var title: String {
        switch self {
        case .standard: return L10n.text("trans.standard")
        case .clear: return L10n.text("trans.clear")
        case .voice: return L10n.text("trans.voice")
        }
    }
}

public struct TwsSnapshot: Codable, Equatable, Sendable {
    public var deviceName: String
    public var deviceAddress: String
    public var connected: Bool
    public var noiseMode: NoiseMode
    public var ancLevel: AncLevel
    public var transEffect: TransparencyEffect
    public var leftBattery: Int
    public var rightBattery: Int
    public var boxBattery: Int
    public var leftInEar: Bool
    public var rightInEar: Bool
    public var statusNote: String
    public var updatedAt: Date

    public static let placeholder = TwsSnapshot(
        deviceName: "vivo TWS",
        deviceAddress: "",
        connected: true,
        noiseMode: .anc,
        ancLevel: .deep,
        transEffect: .standard,
        leftBattery: 100,
        rightBattery: 100,
        boxBattery: -1,
        leftInEar: true,
        rightInEar: true,
        statusNote: "",
        updatedAt: Date()
    )

    public static let disconnectedDefault = TwsSnapshot(
        deviceName: "vivo TWS",
        deviceAddress: "",
        connected: false,
        noiseMode: .unknown,
        ancLevel: .deep,
        transEffect: .standard,
        leftBattery: -1,
        rightBattery: -1,
        boxBattery: -1,
        leftInEar: false,
        rightInEar: false,
        statusNote: "",
        updatedAt: Date()
    )

    public var localizedStatusNote: String {
        L10n.resolveNote(statusNote)
    }
}

/// Shared state storage readable by both VivoTWS.app and the sandboxed WidgetKit extension.
public enum TwsSharedStore {
    public static let suiteName = "com.cham.vivotws.mac"

    public static var stateFileURL: URL {
        // Real user home (even inside a sandboxed widget container)
        let homePath: String
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            homePath = String(cString: dir)
        } else {
            homePath = NSHomeDirectory()
        }
        return URL(fileURLWithPath: homePath)
            .appendingPathComponent("Library/Application Support/VivoTWS", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    public static func save(_ snapshot: TwsSnapshot) {
        let url = stateFileURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            if let data = try? JSONEncoder().encode(snapshot),
               let ud = UserDefaults(suiteName: suiteName) {
                ud.set(data, forKey: "tws_snapshot")
            }
        }
    }

    public static func load() -> TwsSnapshot {
        if let data = try? Data(contentsOf: stateFileURL),
           let snap = try? JSONDecoder().decode(TwsSnapshot.self, from: data) {
            return snap
        }
        if let ud = UserDefaults(suiteName: suiteName),
           let data = ud.data(forKey: "tws_snapshot"),
           let snap = try? JSONDecoder().decode(TwsSnapshot.self, from: data) {
            return snap
        }
        return .disconnectedDefault
    }
}
