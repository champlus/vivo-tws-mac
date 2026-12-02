import AppKit
import Foundation
import IOBluetooth
import WidgetKit

/// Native macOS IOBluetooth RFCOMM + GAIA controller for vivo / iQOO TWS earbuds.
/// Supports adaptive payload lengths across TWS 2 / 3 / 3 Pro / 4 / 5 & iQOO TWS models.
/// Runs all IOBluetooth async callbacks cleanly on the Main RunLoop (zero UI blocking, zero polling).
@MainActor
public final class TwsBluetoothManager: NSObject, ObservableObject {

    public static let shared = TwsBluetoothManager()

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
    private var activeDevice: IOBluetoothDevice?
    private var rfcommChannel: IOBluetoothRFCOMMChannel?
    private var gaiaVersion: UInt8 = 1
    private var handshakeDone = false
    private var handshakeSent = false
    private var lastRawNoisePayload: [UInt8]?
    private let decoder = GaiaFrame.StreamDecoder()
    private var pendingModeAfterConnect: (mode: NoiseMode, ancLevel: AncLevel?, transEffect: TransparencyEffect?)?
    private var idleCloseWorkItem: DispatchWorkItem?
    private var openWatchdogWorkItem: DispatchWorkItem?
    private var retryWorkItem: DispatchWorkItem?
    private var statusNoteClearWorkItem: DispatchWorkItem?
    private var connectRetryCount = 0
    private var isUserInitiatedOpen = false
    private var openingChannel = false
    private var openStartedAt: Date?

    private let idleTimeoutSeconds: TimeInterval = 20.0
    private let openWatchdogSeconds: TimeInterval = 2.2
    // Covers earbud multipoint bringup and Android's 20s GAIA keep-warm window silently.
    private let passiveRetryDelays: [TimeInterval] = [2.0, 4.0, 6.0, 10.0, 15.0, 22.0]
    private let activeRetryDelays: [TimeInterval] = [0.5, 1.2, 2.0]

    private override init() {
        self.snapshot = TwsSharedStore.load()
        self.persistentSync = UserDefaults.standard.bool(forKey: "persistent_sync")
        super.init()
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
        lastRawNoisePayload = nil
        closeChannel()
        snapshot.deviceAddress = norm
        snapshot.deviceName = name
        persistAndReloadWidget()
        refresh(forceConnect: true)
    }

    public func refresh(forceConnect: Bool) {
        reloadPairedDevices()
        guard let dev = resolveTargetDevice() else {
            updateDisconnectedState()
            return
        }
        watchDisconnect(for: dev)
        snapshot.deviceName = dev.name ?? snapshot.deviceName
        snapshot.deviceAddress = normalizeAddress(dev.addressString ?? "")

        if !dev.isConnected() {
            closeChannel()
            updateDisconnectedState()
            return
        }

        snapshot.connected = true
        snapshot.statusNote = ""
        persistAndReloadWidget()

        if let ch = rfcommChannel, ch.isOpen(), handshakeDone {
            cancelIdleTimer()
            queryAllStatus()
            scheduleIdleCloseIfNeeded()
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

        snapshot.connected = true
        clearStatusNote()

        if let ch = rfcommChannel, ch.isOpen(), handshakeDone {
            cancelIdleTimer()
            sendSetNoiseMode(mode: mode, ancLevel: snapshot.ancLevel, transEffect: snapshot.transEffect)
            scheduleIdleCloseIfNeeded()
        } else {
            cancelPendingRetry()
            pendingModeAfterConnect = (mode, ancLevel, transEffect)
            connectRetryCount = 0
            isUserInitiatedOpen = true
            let staleOpen = openingChannel && (openStartedAt.map { Date().timeIntervalSince($0) > 1.8 } ?? true)
            openRfcomm(to: dev, forceReset: staleOpen)
        }
    }

    // MARK: - Bluetooth & Sleep/Wake Notifications

    private func registerSystemNotifications() {
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleDeviceConnected(_:device:))
        )

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closeChannel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.refresh(forceConnect: false)
                }
            }
        }
    }

    @objc private func handleDeviceConnected(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard let dev = device else { return }
        reloadPairedDevices()
        guard isTargetOrAutoVivo(dev) else { return }

        snapshot.deviceName = dev.name ?? "vivo TWS"
        snapshot.deviceAddress = normalizeAddress(dev.addressString ?? "")
        snapshot.connected = true
        snapshot.statusNote = ""
        watchDisconnect(for: dev)
        persistAndReloadWidget()

        // Give earbuds ~1.8s after ACL connect for HFP/A2DP + GAIA RFCOMM server bringup,
        // then run passive silent sync (which retries gracefully up to ~60s if busy).
        cancelPendingRetry()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refresh(forceConnect: false)
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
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
        clearStatusNote()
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
        persistAndReloadWidget()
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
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

        // Watchdog: if IOBluetooth never fires openComplete or a reused channel is dead/unresponsive,
        // tear down the stale channel and retry cleanly so we can never deadlock.
        scheduleOpenWatchdog(for: device)

        var channel: IOBluetoothRFCOMMChannel?
        let status = device.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
        if status == kIOReturnSuccess, let ch = channel {
            self.rfcommChannel = ch
            // IMPORTANT: When macOS IOBluetooth finds an existing cached RFCOMM channel ("Corresponding RFCOMM Channel found"),
            // openRFCOMMChannelAsync returns that already-open channel WITHOUT calling rfcommChannelOpenComplete!
            // Explicitly attach delegate (so IOBluetooth opens streams) and kick off GAIA handshake if already open.
            ch.setDelegate(self)
            if ch.isOpen() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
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
            // Channel open or GAIA handshake timed out (e.g. zombie cached RFCOMM channel).
            // Force-close to flush macOS's cached CID 11, then retry once cleanly.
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
            cancelPendingRetry()
            updateDisconnectedState()
            return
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
        persistAndReloadWidget()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.snapshot.statusNote == note else { return }
            self.snapshot.statusNote = ""
            self.snapshot.updatedAt = Date()
            self.persistAndReloadWidget()
        }
        statusNoteClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func clearStatusNote() {
        statusNoteClearWorkItem?.cancel()
        statusNoteClearWorkItem = nil
        snapshot.statusNote = ""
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

    private func scheduleIdleCloseIfNeeded() {
        cancelIdleTimer()
        guard !persistentSync else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.persistentSync else { return }
            self.closeChannel()
        }
        idleCloseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleTimeoutSeconds, execute: work)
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
                    // Learn this model's exact 0x0130 payload length (2 / 3 / 7 bytes) before writing
                    sendRaw(TwsProtocol.buildGetNoiseMode(version: gaiaVersion))
                    sendRaw(TwsProtocol.buildGetBattery(version: gaiaVersion))
                    sendRaw(TwsProtocol.buildGetEarState(version: gaiaVersion))
                } else {
                    pendingModeAfterConnect = nil
                    let lvl = pending.ancLevel ?? snapshot.ancLevel
                    let eff = pending.transEffect ?? snapshot.transEffect
                    sendSetNoiseMode(mode: pending.mode, ancLevel: lvl, transEffect: eff)
                    sendRaw(TwsProtocol.buildGetBattery(version: gaiaVersion))
                    sendRaw(TwsProtocol.buildGetEarState(version: gaiaVersion))
                }
            } else {
                queryAllStatus()
            }
            scheduleIdleCloseIfNeeded()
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
                showTransientStatusNote("status.wear_required")
                return
            }
            // Cache exact raw data bytes (excluding status byte) for adaptive 2/3/7-byte 0x0130 writes
            lastRawNoisePayload = Array(frame.payload.dropFirst())
            snapshot.connected = true
            clearStatusNote()
            if let m = NoiseMode(rawValue: rawMode) { snapshot.noiseMode = m }
            if let l = AncLevel(rawValue: rawLevel) { snapshot.ancLevel = l }
            if let t = TransparencyEffect(rawValue: rawTrans) { snapshot.transEffect = t }
            snapshot.updatedAt = Date()
            persistAndReloadWidget()

            // If a mode switch was waiting to learn this earbud's payload format, execute it now
            if frame.commandId == TwsProtocol.cmdGetNoiseMode, let pending = pendingModeAfterConnect {
                pendingModeAfterConnect = nil
                let lvl = pending.ancLevel ?? snapshot.ancLevel
                let eff = pending.transEffect ?? snapshot.transEffect
                sendSetNoiseMode(mode: pending.mode, ancLevel: lvl, transEffect: eff)
                scheduleIdleCloseIfNeeded()
            }

        case TwsProtocol.cmdGetBattery:
            guard frame.payload.count >= 5 else { return }
            snapshot.leftBattery = Int(Int8(bitPattern: frame.payload[1]))
            snapshot.rightBattery = Int(Int8(bitPattern: frame.payload[2]))
            snapshot.boxBattery = Int(Int8(bitPattern: frame.payload[3]))
            snapshot.updatedAt = Date()
            persistAndReloadWidget()

        case TwsProtocol.cmdGetEarState:
            guard frame.payload.count >= 2 else { return }
            let mask = frame.payload[1]
            snapshot.leftInEar = (mask & 0x04) == 0x04
            snapshot.rightInEar = (mask & 0x08) == 0x08
            snapshot.updatedAt = Date()
            persistAndReloadWidget()

        default:
            break
        }
    }

    private func persistAndReloadWidget() {
        TwsSharedStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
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
