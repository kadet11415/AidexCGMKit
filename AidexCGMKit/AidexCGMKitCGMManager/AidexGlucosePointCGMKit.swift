//
//  AidexGlucosePoint+CGMKit.swift
//  AidexCGMKit
//
//  Kit-side display seam for the vendored AidexGlucosePoint protocol type.
//  AiDex BLE frames carry no trend arrow or trend rate, so those stay nil;
//  the vendored parser validates every frame before publishing, so points
//  reaching the manager are always reliable.
//

import Foundation
import HealthKit
import LoopKit

extension AidexGlucosePoint {
    public var hasReliableGlucose: Bool { true }
    public var glucoseIsDisplayOnly: Bool { false }

    public var glucoseQuantity: HKQuantity? {
        return HKQuantity(unit: .milligramsPerDeciliter, doubleValue: Double(glucoseMgDl))
    }

    public var condition: GlucoseCondition? {
        if glucoseMgDl < Float(GlucoseLimits.minimum) {
            return .belowRange
        } else if glucoseMgDl > Float(GlucoseLimits.maximum) {
            return .aboveRange
        }
        return nil
    }

    /// AiDex does not transmit a trend arrow over BLE.
    public var trendType: GlucoseTrend? { nil }
    public var trendRate: HKQuantity? { nil }
}

extension AidexGlucosePoint: GlucoseDisplayable {
    public var isStateValid: Bool { true }
    public var isLocal: Bool { true }

    public var glucoseRangeCategory: LoopKit.GlucoseRangeCategory? {
        if glucoseMgDl < Float(GlucoseLimits.minimum) {
            return .belowRange
        } else if glucoseMgDl > Float(GlucoseLimits.maximum) {
            return .aboveRange
        }
        return nil
    }
}
