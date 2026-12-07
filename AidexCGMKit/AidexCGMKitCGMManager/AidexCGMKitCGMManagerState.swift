//
//  AidexCGMKitCGMManagerState.swift
//  CGMBLEKit
//
//  Created by Pete Schwamb on 9/26/22.
//  Copyright © 2022 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopKit


public struct AidexCGMKitCGMManagerState: RawRepresentable, Equatable {
    public typealias RawValue = CGMManager.RawStateValue

    public var sensorID: String?
    public var activatedAt: Date?
    public var latestReading: AidexGlucosePoint?
    public var latestReadingTimestamp: Date?
    public var latestConnect: Date?
    public var uploadReadings: Bool = true
    /// When a suspected session end started its grace period, or nil if none is
    /// pending. Persisted so a grace period survives app termination: the deferred
    /// scan is an in-memory work item, so without this a genuinely ended session
    /// would leave the manager tracking a sensor that will never advertise again.
    public var suspectedSessionEndAt: Date?

    init() {
    }

    public init(rawValue: RawValue) {
        self.sensorID = rawValue["sensorID"] as? String
        self.activatedAt = rawValue["activatedAt"] as? Date
        if let glucoseMgDl = rawValue["latestReadingGlucose"] as? Double,
           let sensorSerial = rawValue["latestReadingSerial"] as? String,
           let timestamp = rawValue["latestReadingTs"] as? Double {
            latestReading = AidexGlucosePoint(timestamp: Date(timeIntervalSince1970: timestamp),
                                              glucoseMgDl: Float(glucoseMgDl),
                                              rawMgDl: nil,
                                              sensorGlucoseMgDl: nil,
                                              rawI1: nil,
                                              rawI2: nil,
                                              timeOffsetMinutes: nil,
                                              sensorSerial: sensorSerial)
        }
        self.latestReadingTimestamp = rawValue["latestReadingTimestamp"] as? Date
        self.latestConnect = rawValue["latestConnect"] as? Date
        self.uploadReadings = rawValue["uploadReadings"] as? Bool ?? true
        self.suspectedSessionEndAt = rawValue["suspectedSessionEndAt"] as? Date
    }

    public var rawValue: RawValue {
        var rawValue: RawValue = [:]
        rawValue["sensorID"] = sensorID
        rawValue["activatedAt"] = activatedAt
        if let latestReading {
            rawValue["latestReadingGlucose"] = Double(latestReading.glucoseMgDl)
            rawValue["latestReadingSerial"] = latestReading.sensorSerial
            rawValue["latestReadingTs"] = latestReading.timestamp.timeIntervalSince1970
        }
        rawValue["latestReadingTimestamp"] = latestReadingTimestamp
        rawValue["latestConnect"] = latestConnect
        rawValue["uploadReadings"] = uploadReadings
        rawValue["suspectedSessionEndAt"] = suspectedSessionEndAt
        return rawValue
    }
}
