import AppKit
import Foundation
import IOBluetooth
import WidgetKit

/// Native macOS IOBluetooth RFCOMM + GAIA controller for vivo / iQOO TWS earbuds.
/// Supports adaptive payload lengths across TWS 2 / 3 / 3 Pro / 4 / 5 & iQOO TWS models.
/// Uses instant HFP battery fallback, optimistic mode updates, and coalesced WidgetKit reloads
/// to avoid chronod's 5-second reload throttle while keeping 0.0% idle CPU.
@MainActor
public final class TwsBluetoothManager: NSObject, ObservableObject {

    public static let shared = TwsBluetoothManager()
    private static let widgetKind = "com.cham.vivotws.mac.widget"

    @Published public private(set) var snapshot: TwsSnapshot
    @Published public var persistentSync: Bool {
        didSet {
            UserDefaults.standard.set(persistentSync, forKey: "persistent_sync")
            if persistentSync {
                cancelIdleTimer()
                if snapshot.connected && rfcommChannel == nil {
                    refresh(forceConnect: true)
                }
            } else {
                scheduleIdleCloseIfNeeded()
            }
        }
    }
    @Published public private(set) var pairedTwsDevices: [(name: String, address: String)] = []

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotification: IOBluetoothUserNotification?
    private var wakeObserver: NSObjectProtocol?
    private var screenWakeObserver: NSObjectProtocol?
    private var activeDevice: IOBluetoothDevice?
    private var rfcommChannel: IOBluetoothRFCOMMChannel?
    private var gaiaVersion: UInt8 = 1
    private var handshakeDone = false
    private var handshakeSent = false
    private var lastRawNoisePayload: [UInt8]?
    private let decoder = GaiaFrame.StreamDecoder()
    private var pendingModeAfterConnect: (mode: NoiseMode, ancLevel: AncLevel?, transEffect: TransparencyEffect?)?
    private var previousModeBeforeOptimistic: NoiseMode?
    private var lastUserModeSetAt: Date?
    private var idleCloseWorkItem: DispatchWorkItem?
    private var openWatchdogWorkItem: DispatchWorkItem?
    private var retryWorkItem: DispatchWorkItem?
    private var statusNoteClearWorkItem: DispatchWorkItem?
    private var widgetReloadWorkItem: DispatchWorkItem?
    private var lastWidgetRenderKey: WidgetRenderKey?
    private var connectRetryCount = 0
    private var isUserInitiatedOpen = false
    private var openingChannel = false
    private var openStartedAt: Date?

    private let passiveIdleTimeoutSeconds: TimeInterval = 1.5
    private let activeIdleTimeoutSeconds: TimeInterval = 8.0
    private let openWatchdogSeconds: TimeInterval = 1.15
    // Fast initial probes (catches channel release within ~1-2s), tapering cleanly to ~40s total.
    private let passiveRetryDelays: [TimeInterval] = [0.9, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 7.0, 10.0]
    private let activeRetryDelays: [TimeInterval] = [0.3, 0.7, 1.2, 1.8]

    private struct WidgetRenderKey: Equatable {
        let deviceName: String
        let connected: Bool
        let displayBattery: Int?
        let noiseMode: NoiseMode
        let statusNote: String

        init(from s: TwsSnapshot) {
            self.deviceName = s.deviceName
            self.connected = s.connected
            let valid = [s.leftBattery, s.rightBattery].filter { $0 >= 0 && $0 <= 100 }
            self.displayBattery = s.connected ? valid.min() : nil
            self.noiseMode = s.noiseMode
            self.statusNote = s.statusNote
        }
    }

    private override init() {
        let initial = TwsSharedStore.load()
        self.snapshot = initial
        self.lastWidgetRenderKey = WidgetRenderKey(from: initial)
        self.persistentSync = UserDefaults.standard.bool(forKey: "persistent_sync")
        super.init()
        loadCachedNoisePayload(for: initial.deviceAddress)
        reloadPairedDevices()
        registerSystemNotifications()
        refresh(forceConnect: false)
    }

    public func reloadPairedDevices() {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            pairedTwsDevices = []
            return
        }
        var items: [(String, String)] = []
        for dev in paired {
            let addr = normalizeAddress(dev.addressString ?? "")
            guard !addr.isEmpty else { continue }
            if isVivoTwsDevice(dev) {
                items.append((dev.name ?? "vivo TWS", addr))
            }
        }
        if items.isEmpty {
            for dev in paired {
                let addr = normalizeAddress(dev.addressString ?? "")
                guard !addr.isEmpty else { continue }
                items.append((dev.name ?? addr, addr))
            }
        }
        pairedTwsDevices = items
    }

    public func selectDevice(address: String, name: String) {
        let norm = normalizeAddress(address)
        UserDefaults.standard.set(norm, forKey: "target_device_address")
        UserDefaults.standard.set(name, forKey: "target_device_name")
        loadCachedNoisePayload(for: norm)
        closeChannel()
        snapshot.deviceAddress = norm
        snapshot.deviceName = name
        persistAndReloadWidget(immediate: true)
        refresh(forceConnect: true)
    }

    public func refresh(forceConnect: Bool) {
        reloadPairedDevices()
        guard let dev = resolveTargetDevice() else {
            updateDisconnectedState()
            return
        }
        watchDisconnect(for: dev)
        let normAddr = normalizeAddress(dev.addressString ?? "")
        if snapshot.deviceAddress != normAddr {
            loadCachedNoisePayload(for: normAddr)
        }
        snapshot.deviceName = dev.name ?? snapshot.deviceName
        snapshot.deviceAddress = normAddr

        if !dev.isConnected() {
            closeChannel()
            updateDisconnectedState()
            return
        }

        snapshot.connected = true
        clearStatusNote(persist: false)
        // Populate instant HFP battery from macOS so the widget shows live % immediately even before RFCOMM opens
        applyInstantHfpBatteryIfNeeded(from: dev)
        persistAndReloadWidget(immediate: false)

        if let ch = rfcommChannel, ch.isOpen(), handshakeDone {
            cancelIdleTimer()
            queryAllStatus()
            scheduleIdleCloseIfNeeded(after: passiveIdleTimeoutSeconds)
        } else if forceConnect || rfcommChannel == nil {
            cancelPendingRetry()
            connectRetryCount = 0
            isUserInitiatedOpen = forceConnect
            openRfcomm(to: dev, forceReset: forceConnect)
        }
    }

    public func setNoiseMode(_ mode: NoiseMode, ancLevel: AncLevel? = nil, transEffect: TransparencyEffect? = nil) {
        if let lvl = ancLevel { snapshot.ancLevel = lvl }
        if let eff = transEffect { snapshot.transEffect = eff }

        guard let dev = resolveTargetDevice() else {
            updateDisconnectedState()
            return
        }
        watchDisconnect(for: dev)
        if !dev.isConnected() {
            closeChannel()
            updateDisconnectedState()
            return
        }

        let normAddr = normalizeAddress(dev.addressString ?? "")
        if snapshot.deviceAddress != normAddr {
            loadCachedNoisePayload(for: normAddr)
        }
        snapshot.deviceName = dev.name ?? snapshot.deviceName
        snapshot.deviceAddress = normAddr
        snapshot.connected = true
        clearStatusNote(persist: false)
        applyInstantHfpBatteryIfNeeded(from: dev)

        // Optimistic UI update: immediately reflect the user's chosen mode on desktop widget & menu bar (~90ms).
        // Always force a widget reload on explicit user clicks so a stale cached noiseMode can never skip UI refresh.
        if snapshot.noiseMode != mode {
            previousModeBeforeOptimistic = snapshot.noiseMode
        }
        lastUserModeSetAt = Date()
        snapshot.noiseMode = mode
        snapshot.updatedAt = Date()
        persistAndReloadWidget(immediate: true, force: true)

        if let ch = rfcommChannel, ch.isOpen(), handshakeDone {
            cancelIdleTimer()
            sendSetNoiseMode(mode: mode, ancLevel: snapshot.ancLevel, transEffect: snapshot.transEffect)
            scheduleIdleCloseIfNeeded(after: activeIdleTimeoutSeconds)
        } else {
            cancelPendingRetry()
            pendingModeAfterConnect = (mode, ancLevel, transEffect)
            connectRetryCount = 0
            isUserInitiatedOpen = true
            let staleOpen = openingChannel && (openStartedAt.map { Date().timeIntervalSince($0) > 1.2 } ?? true)
            openRfcomm(to: dev, forceReset: staleOpen)
        }
    }

    // MARK: - Instant HFP Battery Fallback (macOS Native)

    private func applyInstantHfpBatteryIfNeeded(from device: IOBluetoothDevice) {
        guard snapshot.leftBattery < 0 && snapshot.rightBattery < 0 else { return }
        if let pct = readMacOSNativeBatteryPercent(from: device) {
            snapshot.leftBattery = pct
            snapshot.rightBattery = pct
            snapshot.updatedAt = Date()
        }
    }

    private func readMacOSNativeBatteryPercent(from device: IOBluetoothDevice) -> Int? {
        // IOBluetoothDevice exposes HFP battery instantly via KVC without opening RFCOMM
        let keys = ["batteryPercentSingle", "batteryPercentCombined", "headsetBattery"]
        for key in keys {
            if device.responds(to: NSSelectorFromString(key)),
               let num = device.value(forKey: key) as? NSNumber {
                let val = num.intValue
                if val > 0 && val <= 100 {
                    return val
                }
            }
        }
        return nil
    }

    // MARK: - Bluetooth & Sleep/Wake Notifications

    private func registerSystemNotifications() {
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleDeviceConnected(_:device:))
        )

        let nc = NSWorkspace.shared.notificationCenter
        wakeObserver = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWake()
            }
        }
        screenWakeObserver = nc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWake()
            }
        }
    }

    private func handleSystemWake() {
        closeChannel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refresh(forceConnect: false)
        }
    }

    @objc private func handleDeviceConnected(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard let dev = device else { return }
        reloadPairedDevices()
        guard isTargetOrAutoVivo(dev) else { return }

        let normAddr = normalizeAddress(dev.addressString ?? "")
        loadCachedNoisePayload(for: normAddr)
        snapshot.deviceName = dev.name ?? "vivo TWS"
        snapshot.deviceAddress = normAddr
        snapshot.connected = true
        clearStatusNote(persist: false)
        watchDisconnect(for: dev)

        // Immediately show HFP battery if already reported by macOS, and also re-check 0.35s later (HFP AT report)
        applyInstantHfpBatteryIfNeeded(from: dev)
        persistAndReloadWidget(immediate: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, dev.isConnected() else { return }
            let before = self.snapshot.leftBattery
            self.applyInstantHfpBatteryIfNeeded(from: dev)
            if self.snapshot.leftBattery != before {
                self.persistAndReloadWidget(immediate: false)
            }
        }

        // Start GAIA RFCOMM sync after brief 0.8s ACL settle; silent fast backoff handles 913 multipoint busy window
        cancelPendingRetry()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refresh(forceConnect: false)
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func watchDisconnect(for device: IOBluetoothDevice) {
        if activeDevice?.addressString == device.addressString && disconnectNotification != nil {
            return
        }
        disconnectNotification?.unregister()
        activeDevice = device
        disconnectNotification = device.register(
            forDisconnectNotification: self,
            selector: #selector(handleDeviceDisconnected(_:device:))
        )
    }

    @objc private func handleDeviceDisconnected(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        cancelPendingRetry()
        clearStatusNote(persist: false)
        closeChannel()
        updateDisconnectedState()
    }

    private func updateDisconnectedState() {
        snapshot.connected = false
        snapshot.leftBattery = -1
        snapshot.rightBattery = -1
        snapshot.boxBattery = -1
        snapshot.leftInEar = false
        snapshot.rightInEar = false
        snapshot.statusNote = ""
        snapshot.updatedAt = Date()
        persistAndReloadWidget(immediate: true)
    }

    // MARK: - RFCOMM Management

    private func openRfcomm(to device: IOBluetoothDevice, forceReset: Bool = false) {
        if openingChannel && !forceReset {
            return
        }
        closeChannel()

        guard let channelID = resolveRfcommChannelID(for: device) else {
            device.performSDPQuery(nil)
            if connectRetryCount < 1 {
                connectRetryCount += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.openRfcomm(to: device, forceReset: true)
                }
            }
            return
        }

        openingChannel = true
        openStartedAt = Date()
        decoder.reset()
        handshakeDone = false
        handshakeSent = false
        gaiaVersion = 1

        scheduleOpenWatchdog(for: device)

        var channel: IOBluetoothRFCOMMChannel?
        let status = device.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
        if status == kIOReturnSuccess, let ch = channel {
            self.rfcommChannel = ch
            // Attach delegate explicitly in case macOS reused a cached open RFCOMM channel without calling openComplete
            ch.setDelegate(self)
            if ch.isOpen() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                    guard let self, self.rfcommChannel === ch, ch.isOpen(), !self.handshakeSent else { return }
                    self.beginGaiaHandshake()
                }
            }
        } else {
            cancelOpenWatchdog()
            openingChannel = false
            openStartedAt = nil
            self.rfcommChannel = nil
            retryOrFailOpen(for: device)
        }
    }

    private func beginGaiaHandshake() {
        guard !handshakeSent else { return }
        handshakeSent = true
        openingChannel = false
        openStartedAt = nil
        sendRaw(TwsProtocol.buildGetApiVersion(version: 1))
    }

    private func scheduleOpenWatchdog(for device: IOBluetoothDevice) {
        cancelOpenWatchdog()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard !self.handshakeDone else { return }
            self.closeChannel()
            self.retryOrFailOpen(for: device)
        }
        openWatchdogWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + openWatchdogSeconds, execute: work)
    }

    private func cancelOpenWatchdog() {
        openWatchdogWorkItem?.cancel()
        openWatchdogWorkItem = nil
    }

    private func retryOrFailOpen(for device: IOBluetoothDevice) {
        guard device.isConnected() else {
            pendingModeAfterConnect = nil
            previousModeBeforeOptimistic = nil
            cancelPendingRetry()
            updateDisconnectedState()
            return
        }
        // Re-check macOS native HFP battery on every retry tick (HFP AT report often arrives 1-2s after ACL connect)
        let prevBat = snapshot.leftBattery
        applyInstantHfpBatteryIfNeeded(from: device)
        if snapshot.leftBattery != prevBat {
            persistAndReloadWidget(immediate: false)
        }

        let delays = isUserInitiatedOpen ? activeRetryDelays : passiveRetryDelays
        if connectRetryCount < delays.count {
            let delay = delays[connectRetryCount]
            connectRetryCount += 1
            cancelPendingRetry()
            let work = DispatchWorkItem { [weak self] in
                guard let self, device.isConnected() else { return }
                self.openRfcomm(to: device, forceReset: true)
            }
            retryWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            let wasUser = isUserInitiatedOpen
            pendingModeAfterConnect = nil
            isUserInitiatedOpen = false
            if wasUser {
                if let prev = previousModeBeforeOptimistic {
                    snapshot.noiseMode = prev
                    previousModeBeforeOptimistic = nil
                }
                showTransientStatusNote("status.channel_busy")
            }
        }
    }

    private func cancelPendingRetry() {
        retryWorkItem?.cancel()
        retryWorkItem = nil
    }

    private func showTransientStatusNote(_ note: String, duration: TimeInterval = 3.5) {
        statusNoteClearWorkItem?.cancel()
        snapshot.statusNote = note
        snapshot.updatedAt = Date()
        persistAndReloadWidget(immediate: true)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.snapshot.statusNote == note else { return }
            self.snapshot.statusNote = ""
            self.snapshot.updatedAt = Date()
            self.persistAndReloadWidget(immediate: false)
        }
        statusNoteClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func clearStatusNote(persist: Bool = false) {
        statusNoteClearWorkItem?.cancel()
        statusNoteClearWorkItem = nil
        snapshot.statusNote = ""
        if persist {
            persistAndReloadWidget(immediate: false)
        }
    }

    private func closeChannel() {
        cancelIdleTimer()
        cancelOpenWatchdog()
        openingChannel = false
        openStartedAt = nil
        handshakeDone = false
        handshakeSent = false
        if let ch = rfcommChannel {
            ch.close()
            ch.setDelegate(nil)
        }
        rfcommChannel = nil
    }

    private func scheduleIdleCloseIfNeeded(after delay: TimeInterval? = nil) {
        cancelIdleTimer()
        guard !persistentSync else { return }
        let timeout = delay ?? passiveIdleTimeoutSeconds
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.persistentSync else { return }
            self.closeChannel()
        }
        idleCloseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func cancelIdleTimer() {
        idleCloseWorkItem?.cancel()
        idleCloseWorkItem = nil
    }

    private func sendRaw(_ data: Data) {
        guard let ch = rfcommChannel, ch.isOpen() else { return }
        var bytes = [UInt8](data)
        ch.writeAsync(&bytes, length: UInt16(bytes.count), refcon: nil)
    }

    private func queryAllStatus() {
        sendRaw(TwsProtocol.buildGetNoiseMode(version: gaiaVersion))
        sendRaw(TwsProtocol.buildGetBattery(version: gaiaVersion))
        sendRaw(TwsProtocol.buildGetEarState(version: gaiaVersion))
    }

    private func sendSetNoiseMode(mode: NoiseMode, ancLevel: AncLevel, transEffect: TransparencyEffect) {
        let frame = TwsProtocol.buildSetNoiseMode(
            version: gaiaVersion,
            mode: mode.rawValue,
            ancLevel: ancLevel.rawValue,
            transEffect: transEffect.rawValue,
            templatePayload: lastRawNoisePayload
        )
        sendRaw(frame)
    }

    private func handleFrame(_ frame: GaiaFrame) {
        // Handshake version response (0x000A : 0x8300)
        if frame.vendorId == TwsProtocol.vendorQualcomm && frame.commandId == TwsProtocol.cmdGetApiVersion && frame.isAck {
            cancelOpenWatchdog()
            cancelPendingRetry()
            connectRetryCount = 0
            isUserInitiatedOpen = false
            if frame.isSuccessAck && frame.payload.count >= 2 && frame.payload[1] > 0 {
                gaiaVersion = frame.payload[1]
            }
            handshakeDone = true

            if let pending = pendingModeAfterConnect {
                if lastRawNoisePayload == nil {
                    sendRaw(TwsProtocol.buildGetNoiseMode(version: gaiaVersion))
                    sendRaw(TwsProtocol.buildGetBattery(version: gaiaVersion))
                } else {
                    pendingModeAfterConnect = nil
                    let lvl = pending.ancLevel ?? snapshot.ancLevel
                    let eff = pending.transEffect ?? snapshot.transEffect
                    sendSetNoiseMode(mode: pending.mode, ancLevel: lvl, transEffect: eff)
                    sendRaw(TwsProtocol.buildGetBattery(version: gaiaVersion))
                }
                scheduleIdleCloseIfNeeded(after: activeIdleTimeoutSeconds)
            } else {
                queryAllStatus()
                scheduleIdleCloseIfNeeded(after: passiveIdleTimeoutSeconds)
            }
            return
        }

        guard frame.vendorId == TwsProtocol.vendorVivo else { return }

        // Acknowledge unsolicited events (0x4003)
        if !frame.isAck && frame.commandId == TwsProtocol.cmdEventNotify {
            sendRaw(TwsProtocol.buildEventAck(version: gaiaVersion, commandId: frame.commandId))
            return
        }

        guard frame.isAck, frame.isSuccessAck else { return }

        switch frame.commandId {
        case TwsProtocol.cmdGetNoiseMode, TwsProtocol.cmdSetNoiseMode:
            guard frame.payload.count >= 3 else { return }
            let rawMode = Int(frame.payload[1])
            let rawLevel = Int(frame.payload[2])
            let rawTrans = frame.payload.count >= 4 ? Int(frame.payload[3]) : snapshot.transEffect.rawValue
            if rawMode == 3 && rawLevel == 0 {
                pendingModeAfterConnect = nil
                lastUserModeSetAt = nil
                if let prev = previousModeBeforeOptimistic {
                    snapshot.noiseMode = prev
                    previousModeBeforeOptimistic = nil
                }
                showTransientStatusNote("status.wear_required")
                return
            }
            let rawData = Array(frame.payload.dropFirst())
            lastRawNoisePayload = rawData
            saveCachedNoisePayload(rawData, for: snapshot.deviceAddress)

            // Ignore stale GetNoiseMode (0x8230) replies that raced right after an explicit user click
            if frame.commandId == TwsProtocol.cmdGetNoiseMode,
               let clickedAt = lastUserModeSetAt,
               Date().timeIntervalSince(clickedAt) < 1.5,
               pendingModeAfterConnect == nil {
                return
            }

            let isSetAck = frame.commandId == TwsProtocol.cmdSetNoiseMode
            if isSetAck {
                previousModeBeforeOptimistic = nil
            }
            snapshot.connected = true
            clearStatusNote(persist: false)
            if let m = NoiseMode(rawValue: rawMode) { snapshot.noiseMode = m }
            if let l = AncLevel(rawValue: rawLevel) { snapshot.ancLevel = l }
            if let t = TransparencyEffect(rawValue: rawTrans) { snapshot.transEffect = t }
            snapshot.updatedAt = Date()
            persistAndReloadWidget(immediate: isSetAck, force: false)

            if frame.commandId == TwsProtocol.cmdGetNoiseMode, let pending = pendingModeAfterConnect {
                pendingModeAfterConnect = nil
                let lvl = pending.ancLevel ?? snapshot.ancLevel
                let eff = pending.transEffect ?? snapshot.transEffect
                sendSetNoiseMode(mode: pending.mode, ancLevel: lvl, transEffect: eff)
                scheduleIdleCloseIfNeeded(after: activeIdleTimeoutSeconds)
            }

        case TwsProtocol.cmdGetBattery:
            guard frame.payload.count >= 5 else { return }
            let l = Int(Int8(bitPattern: frame.payload[1]))
            let r = Int(Int8(bitPattern: frame.payload[2]))
            let b = Int(Int8(bitPattern: frame.payload[3]))
            if l >= 0 && l <= 100 { snapshot.leftBattery = l }
            if r >= 0 && r <= 100 { snapshot.rightBattery = r }
            snapshot.boxBattery = b
            snapshot.updatedAt = Date()
            persistAndReloadWidget(immediate: false)

        case TwsProtocol.cmdGetEarState:
            guard frame.payload.count >= 2 else { return }
            let mask = frame.payload[1]
            snapshot.leftInEar = (mask & 0x04) == 0x04
            snapshot.rightInEar = (mask & 0x08) == 0x08
            snapshot.updatedAt = Date()
            // Wear state is not shown on desktop widget; save state silently without burning chronod reload budget
            TwsSharedStore.save(snapshot)

        default:
            break
        }
    }

    // MARK: - Coalesced Widget Reloading (Avoids chronod 5s Throttle)

    private func persistAndReloadWidget(immediate: Bool, force: Bool = false) {
        TwsSharedStore.save(snapshot)

        let newKey = WidgetRenderKey(from: snapshot)
        guard force || newKey != lastWidgetRenderKey else {
            return
        }

        widgetReloadWorkItem?.cancel()
        widgetReloadWorkItem = nil

        if immediate {
            lastWidgetRenderKey = newKey
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
            return
        }

        // Coalesce rapid GAIA frames (0x8230 + 0x8207 arriving within ~40ms) into a single WidgetKit reload
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let latestKey = WidgetRenderKey(from: self.snapshot)
            guard latestKey != self.lastWidgetRenderKey else { return }
            self.lastWidgetRenderKey = latestKey
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }
        widgetReloadWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    // MARK: - Per-Device Payload Template Cache

    private func payloadCacheKey(for address: String) -> String {
        "noise_payload_tpl_\(normalizeAddress(address))"
    }

    private func loadCachedNoisePayload(for address: String) {
        guard !address.isEmpty,
              let data = UserDefaults.standard.data(forKey: payloadCacheKey(for: address)),
              data.count >= 2 else {
            lastRawNoisePayload = nil
            return
        }
        lastRawNoisePayload = Array(data)
    }

    private func saveCachedNoisePayload(_ bytes: [UInt8], for address: String) {
        guard !address.isEmpty, bytes.count >= 2 else { return }
        UserDefaults.standard.set(Data(bytes), forKey: payloadCacheKey(for: address))
    }

    // MARK: - Device Matching & SDP

    private func resolveTargetDevice() -> IOBluetoothDevice? {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
        let savedAddr = normalizeAddress(UserDefaults.standard.string(forKey: "target_device_address") ?? "")

        if !savedAddr.isEmpty,
           let exact = paired.first(where: { normalizeAddress($0.addressString ?? "") == savedAddr }) {
            return exact
        }

        if let connVivo = paired.first(where: { isVivoTwsDevice($0) && $0.isConnected() }) {
            UserDefaults.standard.set(normalizeAddress(connVivo.addressString ?? ""), forKey: "target_device_address")
            UserDefaults.standard.set(connVivo.name ?? "vivo TWS", forKey: "target_device_name")
            return connVivo
        }
        if let anyVivo = paired.first(where: { isVivoTwsDevice($0) }) {
            return anyVivo
        }
        return nil
    }

    private func isTargetOrAutoVivo(_ device: IOBluetoothDevice) -> Bool {
        let savedAddr = normalizeAddress(UserDefaults.standard.string(forKey: "target_device_address") ?? "")
        if !savedAddr.isEmpty {
            return normalizeAddress(device.addressString ?? "") == savedAddr
        }
        return isVivoTwsDevice(device)
    }

    private func isVivoTwsDevice(_ device: IOBluetoothDevice) -> Bool {
        let markerUuids: [IOBluetoothSDPUUID] = [
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaNeoUuidBytes, length: 16),
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaNeoCompatUuidBytes, length: 16),
            IOBluetoothSDPUUID(bytes: TwsProtocol.vivoEb04UuidBytes, length: 16),
            IOBluetoothSDPUUID(bytes: TwsProtocol.vivoEb03UuidBytes, length: 16),
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaLegacyUuidBytes, length: 16)
        ]
        for uuid in markerUuids {
            if device.getServiceRecord(for: uuid) != nil {
                return true
            }
        }
        let lower = (device.name ?? "").lowercased()
        let keywords = ["vivo tws", "iqoo tws", "jovi tws", "vearphones", "tws 2", "tws 3", "tws 4", "tws 5", "tws neo", "tws air"]
        return keywords.contains { lower.contains($0) }
    }

    private func resolveRfcommChannelID(for device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        let candidates: [IOBluetoothSDPUUID] = [
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaNeoUuidBytes, length: 16),
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaNeoCompatUuidBytes, length: 16),
            IOBluetoothSDPUUID(uuid16: 0x1101),
            IOBluetoothSDPUUID(bytes: TwsProtocol.gaiaLegacyUuidBytes, length: 16)
        ]
        for uuid in candidates {
            if let rec = device.getServiceRecord(for: uuid) {
                var cid: BluetoothRFCOMMChannelID = 0
                if rec.getRFCOMMChannelID(&cid) == kIOReturnSuccess {
                    return cid
                }
            }
        }
        return nil
    }

    private func normalizeAddress(_ addr: String) -> String {
        addr.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: ":")
            .uppercased()
    }
}

// MARK: - IOBluetoothRFCOMMChannelDelegate
extension TwsBluetoothManager: IOBluetoothRFCOMMChannelDelegate {
    nonisolated public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        Task { @MainActor in
            guard self.rfcommChannel === rfcommChannel else { return }
            self.openingChannel = false
            self.openStartedAt = nil
            guard error == kIOReturnSuccess else {
                self.closeChannel()
                if let dev = self.resolveTargetDevice() {
                    self.retryOrFailOpen(for: dev)
                }
                return
            }
            self.beginGaiaHandshake()
        }
    }

    nonisolated public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let bytes = Data(bytes: dataPointer, count: dataLength)
        Task { @MainActor in
            guard self.rfcommChannel === rfcommChannel else { return }
            let frames = self.decoder.feed(bytes)
            for frame in frames {
                self.handleFrame(frame)
            }
        }
    }

    nonisolated public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        Task { @MainActor in
            guard self.rfcommChannel === rfcommChannel else { return }
            self.cancelOpenWatchdog()
            self.rfcommChannel = nil
            self.handshakeDone = false
            self.handshakeSent = false
            self.openingChannel = false
            self.openStartedAt = nil
        }
    }
}
