import Foundation

public enum NoiseMode: Int, Codable, CaseIterable, Sendable {
    case anc = 0
    case off = 1
    case transparency = 2
    case auto = 4
    case unknown = -1

    public var title: String {
        switch self {
        case .anc: return "降噪"
        case .transparency: return "通透"
        case .off: return "关闭"
        case .auto: return "自适应"
        case .unknown: return "未知"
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

    public var shortSubTitle: String {
        switch self {
        case .anc: return "降噪"
        case .transparency: return "通透"
        case .off: return "关闭"
        case .auto: return "自适应"
        case .unknown: return "未连接"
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
        case .deep: return "深度降噪"
        case .standard: return "常规降噪"
        case .low: return "轻度降噪"
        case .smart: return "智能动态"
        }
    }
}

public enum TransparencyEffect: Int, Codable, CaseIterable, Sendable {
    case standard = 1
    case voice = 2
    case clear = 3

    public var title: String {
        switch self {
        case .standard: return "标准通透"
        case .clear: return "清晰通透"
        case .voice: return "人声增强"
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

    public var batterySummary: String {
        var parts: [String] = []
        if leftBattery >= 0 && leftBattery <= 100 { parts.append("左\(leftBattery)%") }
        if rightBattery >= 0 && rightBattery <= 100 { parts.append("右\(rightBattery)%") }
        if boxBattery >= 0 && boxBattery <= 100 { parts.append("盒\(boxBattery)%") }
        return parts.joined(separator: " · ")
    }

    public var wearSummary: String {
        if leftInEar && rightInEar { return "双耳佩戴中" }
        if leftInEar { return "左耳佩戴中" }
        if rightInEar { return "右耳佩戴中" }
        return ""
    }
}

/// Shared state storage readable by both VivoTWS.app and the sandboxed WidgetKit extension.
public enum TwsSharedStore {
    public static let suiteName = "com.cham.vivotws.mac"

    public static var stateFileURL: URL {
        // Real user home (even inside a sandboxed widget container!)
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
            // Fallback to shared UserDefaults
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
