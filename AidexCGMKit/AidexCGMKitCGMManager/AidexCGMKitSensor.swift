//
//  AidexCGMKitSensor.swift
//  AidexCGMKit
//
//  Bridge between the vendored AiDex driver (AidexProtocol/) and the kit's
//  CGMManager. The vendored engine reproduces the xDrip/JugglucoNG AiDex
//  stack 1:1: BLE scan filtering by name prefix (AiDex/Linx/Lumi/CGM/Smart-/
//  IndiaX-) or manufacturer data 0x0059, service 181F with F001/F002/F003
//  characteristics, serial-based AES-CFB key exchange with Keychain-paired
//  keys, and 17-byte F003 glucose frames with scale-opcode parsing.
//

import Foundation
import CoreBluetooth

public protocol AidexCGMKitSensorDelegate: AnyObject {
    func sensorDidConnect(_ sensor: AidexCGMKitSensor, name: String)
    func sensorDisconnected(_ sensor: AidexCGMKitSensor, suspectedEndOfSession: Bool)
    func sensor(_ sensor: AidexCGMKitSensor, didError error: Error)
    func sensor(_ sensor: AidexCGMKitSensor, logComms comms: String)
    func sensor(_ sensor: AidexCGMKitSensor, didRead glucose: AidexGlucosePoint)
    func sensor(_ sensor: AidexCGMKitSensor, didDiscoverNewSensor name: String, activatedAt: Date) -> Bool
    func sensorConnectionStatusDidUpdate(_ sensor: AidexCGMKitSensor)
}

public enum AidexCGMKitSensorError: Error {
    case authenticationError(String)
    case controlError(String)
    case observationError(String)
}

extension AidexCGMKitSensorError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .authenticationError(let description):
            return description
        case .controlError(let description):
            return description
        case .observationError(let description):
            return description
        }
    }
}

public enum AidexCGMKitSensorLifecycleState {
    case searching
    case warmup
    case ok
    case failed
    case gracePeriod
    case expired
}

public final class AidexCGMKitSensor: NSObject, AidexDriverDelegate {

    public static let defaultLifetime = TimeInterval(hours: 10 * 24)
    public static let defaultWarmupDuration = TimeInterval(minutes: 27)
    public static let gracePeriod = TimeInterval(hours: 12)

    public weak var delegate: AidexCGMKitSensorDelegate?
    public var delegateQueue: DispatchQueue = .main

    public private(set) var sensorID: String?
    public private(set) var activationDate: Date?
    public private(set) var currentWearDays: Int = 0
    public private(set) var sensorExpired: Bool = false

    public var isWarmingUp: Bool { engine?.warmupState.isWarmingUp ?? false }
    public var isScanning: Bool { engine?.connectionPhase == .scanning }
    public var isConnected: Bool { engine?.peripheral?.state == .connected }
    public var isVendorPaired: Bool { engine?.isVendorPaired ?? false }

    private static let storedIdentifierKey = "AidexCGMKit.storedPeripheralIdentifier"
    private static let lastActivationKey = "AidexCGMKit.lastSensorActivationMs"

    private var engine: AidexSensor?
    private var lastPointID: String?
    private var pendingCalibrationMgDl: Int?
    private var lastSnapshot: SensorSnapshot?

    public init(sensorID: String?) {
        super.init()
        self.sensorID = sensorID
    }

    deinit {
        engine?.delegate = nil
        engine?.disconnect()
    }

    // MARK: - Scanning / connection lifecycle

    /// Discovers new sensors (scan-only mode) and connects to the strongest one
    /// after the delegate approves the switch. Mirrors xDrip's scan->pick->connect.
    public func scanForNewSensor() {
        teardownEngine()
        sensorID = nil
        lastPointID = nil
        lastSnapshot = nil
        sensorExpired = false
        print("[AidexCGMKit] scanning for new sensor")
        startEngine(scanOnly: true)
    }

    /// Resumes tracking the known sensor: direct connect via stored peripheral
    /// identifier, or name-match scan (same ladder as xDrip's startAidexSensor).
    public func resumeScanning() {
        guard engine == nil else { return }
        print("[AidexCGMKit] resuming scanning (sensorID=\(sensorID ?? "nil"))")
        startEngine(scanOnly: false)
    }

    public func stopScanning() {
        engine?.pause()
    }

    public func disconnect() {
        teardownEngine()
    }

    private func startEngine(scanOnly: Bool) {
        let config: AidexSensorConfig
        if scanOnly {
            config = AidexSensorConfig(deviceName: "", scanOnly: true, scanTimeout: 10)
        } else {
            let stored = UserDefaults.standard.string(forKey: Self.storedIdentifierKey)
            config = AidexSensorConfig(deviceName: sensorID ?? "",
                                       peripheralIdentifier: stored.flatMap { UUID(uuidString: $0) },
                                       scanOnly: false)
        }
        let sensor = AidexSensor(config: config)
        sensor.delegate = self
        engine = sensor
        if scanOnly {
            sensor.scanOnlyConnect()
        } else {
            sensor.connect()
        }
    }

    private func teardownEngine() {
        guard let engine else { return }
        engine.delegate = nil
        engine.disconnect()
        self.engine = nil
    }

    // MARK: - Calibration

    /// Sends a user calibration to the sensor. Deferred until the vendor pairing
    /// is established and a glucose offset is known (same rule as xDrip).
    public func calibrate(glucoseMgDl: Int) {
        guard let engine else {
            pendingCalibrationMgDl = glucoseMgDl
            return
        }
        if engine.isVendorPaired && engine.currentOffsetMinutes > 0 {
            engine.calibrateSensor(glucoseMgDl: glucoseMgDl)
        } else {
            pendingCalibrationMgDl = glucoseMgDl
        }
    }

    private func flushPendingCalibration() {
        guard let pending = pendingCalibrationMgDl,
              let engine, engine.isVendorPaired, engine.currentOffsetMinutes > 0 else { return }
        pendingCalibrationMgDl = nil
        print("[AidexCGMKit] flushing pending calibration: \(pending) mg/dL")
        engine.calibrateSensor(glucoseMgDl: pending)
    }

    // MARK: - AidexDriverDelegate

    public func aidexDidConnect(_ sensor: AidexSensor) {
        sensorExpired = false
        lastPointID = nil
        if let peripheral = sensor.peripheral {
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.storedIdentifierKey)
            sensorID = peripheral.name ?? sensorID
        }
        print("[AidexCGMKit] connected: \(sensor.peripheral?.name ?? "?")")
        let name = sensor.peripheral?.name ?? sensorID ?? "sensor"
        delegateQueue.async { [weak self] in
            guard let self else { return }
            self.delegate?.sensorDidConnect(self, name: name)
            self.delegate?.sensorConnectionStatusDidUpdate(self)
        }
    }

    public func aidexDidDisconnect(_ sensor: AidexSensor, reason: String) {
        let snapshotInactive = lastSnapshot.map { !$0.isActive } ?? false
        let suspectedEndOfSession = sensorExpired || snapshotInactive
        print("[AidexCGMKit] disconnected: \(reason) suspectedEndOfSession=\(suspectedEndOfSession)")
        delegateQueue.async { [weak self] in
            guard let self else { return }
            self.delegate?.sensorDisconnected(self, suspectedEndOfSession: suspectedEndOfSession)
            self.delegate?.sensorConnectionStatusDidUpdate(self)
        }
    }

    public func aidexNeedsPairing(_ sensor: AidexSensor) {
        print("[AidexCGMKit] sensor requests pairing")
        notifyConnectionStatus()
    }

    public func aidex(_ sensor: AidexSensor, didReceive glucose: AidexGlucosePoint) {
        flushPendingCalibration()
        trackSessionEnd()

        guard glucose.id != lastPointID else {
            print("[AidexCGMKit] dropping duplicate reading \(glucose.id)")
            return
        }
        lastPointID = glucose.id

        let clamped = Self.clampTimestamp(glucose)
        print("[AidexCGMKit] glucose: \(clamped.glucoseMgDl) mg/dL @ \(clamped.timestamp)")
        delegateQueue.async { [weak self] in
            guard let self else { return }
            self.delegate?.sensor(self, didRead: clamped)
        }
    }

    public func aidex(_ sensor: AidexSensor, didUpdateState state: SensorSnapshot) {
        lastSnapshot = state
        if state.startTimeMs > 0 {
            let activation = Date(timeIntervalSince1970: Double(state.startTimeMs) / 1000)
            if activationDate?.timeIntervalSince(activation) ?? .infinity > 1 {
                activationDate = activation
                print("[AidexCGMKit] sensor start time: \(activation)")
            }
        }
        if state.isSensorExpired {
            trackSessionEnd()
        }
        notifyConnectionStatus()
    }

    public func aidex(_ sensor: AidexSensor, keyExchangeComplete complete: Bool) {
        print("[AidexCGMKit] key exchange complete: \(complete)")
        if complete {
            flushPendingCalibration()
        }
        notifyConnectionStatus()
    }

    public func aidex(_ sensor: AidexSensor, didReceiveCalibrationResult success: Bool, message: String) {
        print("[AidexCGMKit] calibration result success=\(success): \(message)")
        if success {
            pendingCalibrationMgDl = nil
        }
    }

    public func aidex(_ sensor: AidexSensor, didReceiveStartupInfo info: StartupDeviceInfo) {
        if info.wearDays > 0 {
            currentWearDays = info.wearDays
            print("[AidexCGMKit] startup info: wearDays=\(info.wearDays)")
        }
    }

    public func aidex(_ sensor: AidexSensor, didActivateSensorAtMs activationMs: Int64) {
        activationDate = Date(timeIntervalSince1970: Double(activationMs) / 1000)
        UserDefaults.standard.set(activationMs, forKey: Self.lastActivationKey)
        print("[AidexCGMKit] sensor activated at \(activationDate ?? Date())")
    }

    public func aidex(_ sensor: AidexSensor, batteryMillivolts mV: Int) {
        print("[AidexCGMKit] battery: \(mV) mV")
    }

    public func aidex(_ sensor: AidexSensor, didReadRSSI rssi: Int) {
        print("[AidexCGMKit] RSSI: \(rssi) dBm")
    }

    public func aidex(_ sensor: AidexSensor, didFinishScanning devices: [DiscoveredAidexSensor]) {
        guard !devices.isEmpty else {
            print("[AidexCGMKit] scan finished: no devices found")
            return
        }
        let picked = devices.max { $0.rssi < $1.rssi }!
        print("[AidexCGMKit] scan finished: \(devices.count) device(s), picked \(picked.name) (\(picked.rssi) dBm)")
        let activatedAt = lastActivationDate() ?? Date()
        delegateQueue.async { [weak self] in
            guard let self else { return }
            if self.delegate?.sensor(self, didDiscoverNewSensor: picked.name, activatedAt: activatedAt) == true {
                self.sensorID = picked.name
                self.engine?.connectToDiscovered(picked)
            }
        }
    }

    public func aidex(_ sensor: AidexSensor, didEnterBroadcastOnlyFallback fallback: Bool) {
        print("[AidexCGMKit] broadcast-only fallback: \(fallback)")
        notifyConnectionStatus()
    }

    // History, calibrated-history, ADC-history and calibration-list callbacks are
    // intentionally ignored: xDrip's AiDex transmitter ignores them as well, and
    // live glucose flows over F003 notifications.

    // MARK: - Helpers

    private func trackSessionEnd() {
        guard let engine, engine.sensorExpired, !sensorExpired else { return }
        sensorExpired = true
        print("[AidexCGMKit] sensor reports session end")
        delegateQueue.async { [weak self] in
            guard let self else { return }
            self.delegate?.sensorDisconnected(self, suspectedEndOfSession: true)
        }
    }

    private func notifyConnectionStatus() {
        delegateQueue.async { [weak self] in
            guard let self else { return }
            self.delegate?.sensorConnectionStatusDidUpdate(self)
        }
    }

    private func lastActivationDate() -> Date? {
        let ms = UserDefaults.standard.integer(forKey: Self.lastActivationKey)
        return ms > 0 ? Date(timeIntervalSince1970: Double(ms) / 1000) : nil
    }

    private static func clampTimestamp(_ point: AidexGlucosePoint) -> AidexGlucosePoint {
        let maxDate = Date().addingTimeInterval(10 * 60)
        guard point.timestamp > maxDate else { return point }
        return AidexGlucosePoint(timestamp: maxDate,
                                 glucoseMgDl: point.glucoseMgDl,
                                 rawMgDl: point.rawMgDl,
                                 sensorGlucoseMgDl: point.sensorGlucoseMgDl,
                                 rawI1: point.rawI1,
                                 rawI2: point.rawI2,
                                 timeOffsetMinutes: point.timeOffsetMinutes,
                                 sensorSerial: point.sensorSerial)
    }
}
