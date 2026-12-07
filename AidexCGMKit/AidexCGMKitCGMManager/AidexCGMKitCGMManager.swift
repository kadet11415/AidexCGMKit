//
//  AidexCGMKitCGMManager.swift
//  CGMBLEKit
//
//  Created by Pete Schwamb on 9/24/22.
//  Copyright © 2022 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopKit
import os.log
import HealthKit



public protocol AidexCGMKitStateObserver: AnyObject {
    func aidexStateDidUpdate(_ state: AidexCGMKitCGMManagerState?)
    func aidexConnectionStatusDidChange()
}

public class AidexCGMKitCGMManager: CGMManager {
    private let log = OSLog(category: "AidexCGMKitCGMManager")

    /// How long to wait for communication to resume after a suspected session end
    /// before forgetting the sensor and scanning for a new one. BLE handshake
    /// failures are indistinguishable from a stopped session at disconnect time;
    /// readings normally resume on the sensor's next 5-minute connection cycle.
    var suspectedSessionEndGracePeriod: TimeInterval = TimeInterval(minutes: 15)

    public var state: AidexCGMKitCGMManagerState {
        return lockedState.value
    }

    private func setState(_ changes: (_ state: inout AidexCGMKitCGMManagerState) -> Void) -> Void {
        return setStateWithResult(changes)
    }

    @discardableResult
    private func mutateState(_ changes: (_ state: inout AidexCGMKitCGMManagerState) -> Void) -> AidexCGMKitCGMManagerState {
        return setStateWithResult({ (state) -> AidexCGMKitCGMManagerState in
            changes(&state)
            return state
        })
    }

    private func setStateWithResult<ReturnType>(_ changes: (_ state: inout AidexCGMKitCGMManagerState) -> ReturnType) -> ReturnType {
        var oldValue: AidexCGMKitCGMManagerState!
        var returnType: ReturnType!
        let newValue = lockedState.mutate { (state) in
            oldValue = state
            returnType = changes(&state)
        }

        if oldValue != newValue {
            delegate.notify { delegate in
                delegate?.cgmManagerDidUpdateState(self)
                delegate?.cgmManager(self, didUpdate: self.cgmManagerStatus)
            }

            aidexStateObservers.forEach { (observer) in
                observer.aidexStateDidUpdate(newValue)
            }
        }

        return returnType
    }
    private let lockedState: Locked<AidexCGMKitCGMManagerState>

    private let aidexStateObservers = WeakSynchronizedSet<AidexCGMKitStateObserver>()

    public weak var cgmManagerDelegate: CGMManagerDelegate? {
        get {
            return delegate.delegate
        }
        set {
            delegate.delegate = newValue
        }
    }

    public var delegateQueue: DispatchQueue! {
        get {
            return delegate.queue
        }
        set {
            delegate.queue = newValue
        }
    }

    private let delegate = WeakSynchronizedDelegate<CGMManagerDelegate>()

    public var providesBLEHeartbeat: Bool = true

    public var managedDataInterval: TimeInterval? {
        return .hours(3)
    }

    public var shouldSyncToRemoteService: Bool {
        return state.uploadReadings
    }

    public var glucoseDisplay: GlucoseDisplayable? {
        return latestReading
    }

    public var isScanning: Bool {
        return sensor.isScanning
    }

    public var isConnected: Bool {
        return sensor.isConnected
    }

    public var sensorName: String? {
        return state.sensorID
    }

    public var sensorActivatedAt: Date? {
        return state.activatedAt
    }

    public var lifetime: TimeInterval {
        let wearDays = sensor.currentWearDays
        if wearDays > 0 {
            return TimeInterval(wearDays) * 86_400
        }
        return AidexCGMKitSensor.defaultLifetime
    }

    public var warmupDuration: TimeInterval {
        TimeInterval(AidexSensor.warmupDurationSeconds)
    }

    public var sensorExpiresAt: Date? {
        guard let activatedAt = sensorActivatedAt else {
            return nil
        }
        return activatedAt.addingTimeInterval(lifetime)
    }

    public var sensorEndsAt: Date? {
        guard let activatedAt = sensorActivatedAt else {
            return nil
        }
        return activatedAt.addingTimeInterval(lifetime + AidexCGMKitSensor.gracePeriod)
    }


    public var sensorFinishesWarmupAt: Date? {
        guard let activatedAt = sensorActivatedAt else {
            return nil
        }
        return activatedAt.addingTimeInterval(warmupDuration)
    }

    public var latestReading: AidexGlucosePoint? {
        return state.latestReading
    }

    public var lastConnect: Date? {
        return state.latestConnect
    }

    public var latestReadingTimestamp: Date? {
        return state.latestReadingTimestamp
    }

    public var uploadReadings: Bool {
        get {
            return state.uploadReadings
        }
        set {
            mutateState { state in
                state.uploadReadings = newValue
            }
        }
    }

    public let sensor: AidexCGMKitSensor

    public var cgmManagerStatus: LoopKit.CGMManagerStatus {
        return CGMManagerStatus(hasValidSensorSession: true, device: device)
    }

    public var lifecycleState: AidexCGMKitSensorLifecycleState {
        if state.sensorID == nil {
            return .searching
        }
        if let sensorEndsAt = sensorEndsAt, sensorEndsAt.timeIntervalSinceNow < 0 {
            return .expired
        }
        if sensor.isWarmingUp {
            return .warmup
        }
        if sensor.sensorExpired {
            return .failed
        }
        if let sensorExpiresAt = sensorExpiresAt, sensorExpiresAt.timeIntervalSinceNow < 0 {
            return .gracePeriod
        }
        return .ok
    }


    public func fetchNewDataIfNeeded(_ completion: @escaping (LoopKit.CGMReadingResult) -> Void) {
        sensor.resumeScanning()
        completion(.noData)
    }

    public convenience init() {
        self.init(state: AidexCGMKitCGMManagerState(), sensor: AidexCGMKitSensor(sensorID: nil))
    }

    public required convenience init?(rawState: RawStateValue) {
        let state = AidexCGMKitCGMManagerState(rawValue: rawState)
        self.init(state: state, sensor: AidexCGMKitSensor(sensorID: state.sensorID))
    }

    init(state: AidexCGMKitCGMManagerState, sensor: AidexCGMKitSensor) {
        lockedState = Locked(state)
        self.sensor = sensor
        sensor.delegate = self
        // A grace period may have been in flight when the app was last terminated.
        restorePendingSuspectedSessionEnd()
    }

    public var rawState: RawStateValue {
        return state.rawValue
    }

    public var debugDescription: String {
        let lines = [
            "## AidexCGMKitCGMManager",
            "sensorID: \(String(describing: state.sensorID))",
            "activatedAt: \(String(describing: state.activatedAt))",
            "latestReading: \(String(describing: state.latestReading))",
            "latestReadingTimestamp: \(String(describing: state.latestReadingTimestamp))",
            "latestConnect: \(String(describing: state.latestConnect))",
            "uploadReadings: \(String(describing: state.uploadReadings))",
        ]
        return lines.joined(separator: "\n")
    }

    public func acknowledgeAlert(alertIdentifier: LoopKit.Alert.AlertIdentifier, completion: @escaping (Error?) -> Void) {
        completion(nil)
    }

    public func getSoundBaseURL() -> URL? { return nil }
    public func getSounds() -> [Alert.Sound] { return [] }

    public static let pluginIdentifier: String = "AidexCGMKitCGMManager"

    public let localizedTitle = LocalizedString("Aidex / Linx / Lumiflex", comment: "CGM display title")

    public let isOnboarded = true   // No distinction between created and onboarded

    public var appURL: URL? {
        return nil
    }

    public func scanForNewSensor() {
        cancelSuspectedSessionEndScan()

        logDeviceCommunication("Forgetting existing sensor and starting scan for new sensor.", type: .connection)

        mutateState { state in
            state.sensorID = nil
            state.activatedAt = nil
        }
        sensor.scanForNewSensor()
    }

    private var device: HKDevice? {
        return HKDevice(
            name: state.sensorID ?? "Unknown",
            manufacturer: "Aidex",
            model: "AidexCGMKit",
            hardwareVersion: nil,
            firmwareVersion: nil,
            softwareVersion: "AidexCGMKit" + String(AidexCGMKitVersionNumber),
            localIdentifier: nil,
            udiDeviceIdentifier: nil
        )
    }

    func logDeviceCommunication(_ message: String, type: DeviceLogEntryType = .send) {
        self.cgmManagerDelegate?.deviceManager(self, logEventForDeviceIdentifier: state.sensorID, type: type, message: message, completion: nil)
    }

    private func updateDelegate(with result: CGMReadingResult) {
        delegateQueue?.async {
            self.cgmManagerDelegate?.cgmManager(self, hasNew: result)
        }
    }
}

extension AidexCGMKitCGMManager {
    // MARK: - AidexCGMKitStateObserver

    public func addStateObserver(_ observer: AidexCGMKitStateObserver, queue: DispatchQueue) {
        aidexStateObservers.insert(observer, queue: queue)
    }

    public func removeStateObserver(_ observer: AidexCGMKitStateObserver) {
        aidexStateObservers.removeElement(observer)
    }
}

extension AidexCGMKitCGMManager: AidexCGMKitSensorDelegate {
    public func sensor(_ sensor: AidexCGMKitSensor, didDiscoverNewSensor name: String, activatedAt: Date) -> Bool {
        logDeviceCommunication("New sensor \(name) discovered, activated at \(activatedAt)", type: .connection)

        let shouldSwitchToNewSensor = true

        if shouldSwitchToNewSensor {
            mutateState { state in
                state.sensorID = name
                state.activatedAt = activatedAt
            }
            let event = PersistedCgmEvent(
                date: activatedAt,
                type: .sensorStart,
                deviceIdentifier: name,
                expectedLifetime: lifetime + AidexCGMKitSensor.gracePeriod,
                warmupPeriod: warmupDuration
            )
            delegate.notify { delegate in
                delegate?.cgmManager(self, hasNew: [event])
            }
        }

        return shouldSwitchToNewSensor
    }

    public func sensorDidConnect(_ sensor: AidexCGMKitSensor, name: String) {
        mutateState { state in
            state.latestConnect = Date()
        }
        logDeviceCommunication("Sensor connected", type: .connection)
    }

    public func sensorDisconnected(_ sensor: AidexCGMKitSensor, suspectedEndOfSession: Bool) {
        logDeviceCommunication("Sensor disconnected: suspectedEndOfSession=\(suspectedEndOfSession)", type: .connection)
        if suspectedEndOfSession {
            scheduleScanAfterSuspectedSessionEnd()
        }
    }

    /// A disconnect before authentication usually means the session was stopped,
    /// but the same signature occurs on transient BLE handshake failures, where
    /// forgetting the sensor immediately causes a long re-discovery outage.
    /// Instead, keep tracking the current sensor and only scan for a new one if
    /// communication does not resume within the grace period.
    private func scheduleScanAfterSuspectedSessionEnd() {
        // `suspectedSessionEndAt` is the single record of a live grace period: it
        // says whether one is running, identifies it, and survives termination.
        guard state.suspectedSessionEndAt == nil else {
            logDeviceCommunication("Suspected session end during active grace period; original deadline unchanged.", type: .connection)
            return
        }

        let graceStart = Date()
        mutateState { state in
            state.suspectedSessionEndAt = graceStart
        }

        logDeviceCommunication("Suspected session end; waiting \(suspectedSessionEndGracePeriod.minutes) minutes for communication to resume before scanning for new sensor.", type: .connection)
        scheduleGraceExpiry(graceStart: graceStart, after: suspectedSessionEndGracePeriod)
    }

    private func scheduleGraceExpiry(graceStart: Date, after delay: TimeInterval) {
        // Wall-clock deadline: a mach-time deadline pauses while the device
        // sleeps, which could postpone detection of a genuinely ended session.
        // Not cancellable, and does not need to be -- the expiry re-reads
        // `suspectedSessionEndAt` and no-ops unless it still owns the window.
        DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + delay) { [weak self] in
            self?.handleSuspectedSessionEndGraceExpiry(graceStart: graceStart)
        }
    }

    func handleSuspectedSessionEndGraceExpiry(graceStart: Date) {
        // Cleared by resumed communication, or replaced by a later grace period.
        guard state.suspectedSessionEndAt == graceStart else {
            logDeviceCommunication("Communication received during suspected session end grace period; keeping sensor.", type: .connection)
            return
        }

        logDeviceCommunication("No sensor communication since suspected session end.", type: .connection)
        scanForNewSensor()
    }

    /// Clearing the marker is the cancellation: a pending expiry finds a grace
    /// start that is no longer current and does nothing.
    private func cancelSuspectedSessionEndScan() {
        // Guarded because this runs on every glucose and backfill message, and
        // mutateState notifies observers and persists.
        guard state.suspectedSessionEndAt != nil else { return }
        mutateState { state in
            state.suspectedSessionEndAt = nil
        }
    }

    /// Re-establish a grace period that was in flight when the app was last
    /// terminated. The expiry is dispatched in memory and does not survive, so
    /// without this a genuinely ended session would be tracked forever -- the
    /// sensor never advertises again and nothing re-arms the scan.
    private func restorePendingSuspectedSessionEnd() {
        guard let graceStart = state.suspectedSessionEndAt else { return }

        // Normally resumed communication has already cleared the marker. This
        // covers the case where that clear was not persisted before we exited.
        if let latestReadingTimestamp = state.latestReadingTimestamp, latestReadingTimestamp > graceStart {
            cancelSuspectedSessionEndScan()
            return
        }

        let remaining = graceStart.addingTimeInterval(suspectedSessionEndGracePeriod).timeIntervalSinceNow
        guard remaining > 0 else {
            // The window elapsed while we were not running, with nothing heard since.
            logDeviceCommunication("Grace period for suspected session end expired while app was not running.", type: .connection)
            scanForNewSensor()
            return
        }

        logDeviceCommunication("Resuming suspected session end grace period; \(Int(remaining / 60)) minutes remaining.", type: .connection)
        scheduleGraceExpiry(graceStart: graceStart, after: remaining)
    }

    public func sensor(_ sensor: AidexCGMKitSensor, logComms comms: String) {
        logDeviceCommunication("Sensor comms \(comms)", type: .receive)
    }


    public func sensor(_ sensor: AidexCGMKitSensor, didError error: Error) {
        logDeviceCommunication("Sensor error \(error)", type: .error)
    }

    public func sensor(_ sensor: AidexCGMKitSensor, didRead point: AidexGlucosePoint) {

        // Receiving any glucose reading proves the session is still active.
        cancelSuspectedSessionEndScan()

        guard point != latestReading else {
            logDeviceCommunication("Sensor reading duplicate: \(point.id)", type: .error)
            updateDelegate(with: .noData)
            return
        }

        if sensor.sensorExpired {
            logDeviceCommunication("Sensor reports session end... scanning for new sensor.", type: .receive)
            scanForNewSensor()
        }

        logDeviceCommunication("Sensor didRead \(point)", type: .receive)

        let latestReadingTimestamp = point.timestamp

        mutateState { state in
            state.latestReading = point
            state.latestReadingTimestamp = latestReadingTimestamp
        }

        guard point.glucoseMgDl > 0 else {
            updateDelegate(with: .noData)
            return
        }

        let unit = HKUnit.milligramsPerDeciliter
        let quantity = HKQuantity(unit: unit, doubleValue: Double(min(max(point.glucoseMgDl, Float(GlucoseLimits.minimum)), Float(GlucoseLimits.maximum))))

        updateDelegate(with: .newData([
            NewGlucoseSample(
                date: latestReadingTimestamp,
                quantity: quantity,
                condition: point.condition,
                trend: point.trendType,
                trendRate: point.trendRate,
                isDisplayOnly: point.glucoseIsDisplayOnly,
                wasUserEntered: point.glucoseIsDisplayOnly,
                syncIdentifier: generateSyncIdentifier(timestamp: UInt32(point.timestamp.timeIntervalSince1970)),
                device: device
            )
        ]))
    }

    private func generateSyncIdentifier(timestamp: UInt32) -> String {
        guard let activatedAt = state.activatedAt, let sensorID = state.sensorID else {
            return "invalid"
        }

        return "\(activatedAt.timeIntervalSince1970.hours) \(sensorID) \(timestamp)"
    }

    public func sensorConnectionStatusDidUpdate(_ sensor: AidexCGMKitSensor) {
        aidexStateObservers.forEach { (observer) in
            observer.aidexConnectionStatusDidChange()
        }
    }
}
