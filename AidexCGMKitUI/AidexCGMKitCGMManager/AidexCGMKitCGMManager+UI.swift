//
//  AidexCGMKitCGMManager+UI.swift
//  CGMBLEKitUI
//
//  Created by Pete Schwamb on 9/24/22.
//  Copyright © 2022 LoopKit Authors. All rights reserved.
//

import Foundation
import AidexCGMKit
import LoopKitUI
import LoopKit

public struct AidexCGMKitDeviceStatusHighlight: DeviceStatusHighlight, Equatable {
    public let localizedMessage: String
    public let imageName: String
    public let state: DeviceStatusHighlightState
    init(localizedMessage: String, imageName: String, state: DeviceStatusHighlightState) {
        self.localizedMessage = localizedMessage
        self.imageName = imageName
        self.state = state
    }
}

extension AidexCGMKitCGMManager: CGMManagerUI {

    public static var onboardingImage: UIImage? {
        return nil
    }

    public static func setupViewController(bluetoothProvider: LoopKit.BluetoothProvider, displayGlucosePreference: DisplayGlucosePreference, colorPalette: LoopKitUI.LoopUIColorPalette, allowDebugFeatures: Bool, prefersToSkipUserInteraction: Bool) -> LoopKitUI.SetupUIResult<LoopKitUI.CGMManagerViewController, LoopKitUI.CGMManagerUI>
    {
        let vc = AidexCGMKitUICoordinator(colorPalette: colorPalette, displayGlucosePreference: displayGlucosePreference, allowDebugFeatures: allowDebugFeatures)
        return .userInteractionRequired(vc)
    }

    public func settingsViewController(bluetoothProvider: BluetoothProvider, displayGlucosePreference: DisplayGlucosePreference, colorPalette: LoopUIColorPalette, allowDebugFeatures: Bool) ->CGMManagerViewController {

        return AidexCGMKitUICoordinator(cgmManager: self, colorPalette: colorPalette, displayGlucosePreference: displayGlucosePreference, allowDebugFeatures: allowDebugFeatures)
    }

    public var smallImage: UIImage? {
        nil
    }

    // TODO Placeholder.
    public var cgmStatusHighlight: DeviceStatusHighlight? {

        if lifecycleState == .searching {
            return AidexCGMKitDeviceStatusHighlight(
                localizedMessage: LocalizedString("Searching for\nSensor", comment: "AidexCGMKit Status highlight text for searching for sensor"),
                imageName: "dot.radiowaves.left.and.right",
                state: .normalCGM)
        }

        if lifecycleState == .expired {
            return AidexCGMKitDeviceStatusHighlight(
                localizedMessage: LocalizedString("Sensor\nExpired", comment: "AidexCGMKit Status highlight text for sensor expired"),
                imageName: "clock",
                state: .normalCGM)
        }

        if lifecycleState == .failed {
            return AidexCGMKitDeviceStatusHighlight(
                localizedMessage: LocalizedString("Sensor\nFailed", comment: "AidexCGMKit Status highlight text for sensor failed"),
                imageName: "exclamationmark.circle.fill",
                state: .critical)
        }

        if let latestReadingReceivedAt = state.latestReadingTimestamp, latestReadingReceivedAt.timeIntervalSinceNow < -.minutes(15) {
            return AidexCGMKitDeviceStatusHighlight(
                localizedMessage: LocalizedString("Signal\nLoss", comment: "AidexCGMKit Status highlight text for signal loss"),
                imageName: "exclamationmark.circle.fill",
                state: .warning)
        }

        if lifecycleState == .warmup {
            return AidexCGMKitDeviceStatusHighlight(
                localizedMessage: LocalizedString("Sensor\nWarmup", comment: "AidexCGMKit Status highlight text for sensor warmup"),
                imageName: "clock",
                state: .normalCGM)
        }
        return nil
    }

    // TODO Placeholder.
    public var cgmStatusBadge: DeviceStatusBadge? {
        if lifecycleState == .gracePeriod {
            return AidexCGMKitDeviceStatusBadge(image: UIImage(systemName: "clock"), state: .critical)
        }
        return nil
    }

    // TODO Placeholder.
    public var cgmLifecycleProgress: DeviceLifecycleProgress? {
        switch lifecycleState {
        case .ok:
            // show remaining lifetime, if < 48 hours
            guard let expiration = sensorExpiresAt else {
                return nil
            }
            let remaining = max(0, expiration.timeIntervalSinceNow)

            if remaining < .hours(48) {
                let progressState: DeviceLifecycleProgressState = remaining < .hours(24) ? .warning : .normalCGM
                return AidexCGMKitLifecycleProgress(percentComplete: 1-(remaining/lifetime), progressState: progressState)
            }
            return nil
        case .gracePeriod:
            guard let endTime = sensorEndsAt else {
                return nil
            }
            let remaining = max(0, endTime.timeIntervalSinceNow)
            return AidexCGMKitLifecycleProgress(percentComplete: 1-(remaining/AidexCGMKitSensor.gracePeriod), progressState: .critical)
        case .expired:
            return AidexCGMKitLifecycleProgress(percentComplete: 1, progressState: .critical)
        default:
            return nil
        }
    }
}

struct AidexCGMKitDeviceStatusBadge: DeviceStatusBadge {
    var image: UIImage?

    var state: LoopKitUI.DeviceStatusBadgeState
}


struct AidexCGMKitLifecycleProgress: DeviceLifecycleProgress {
    var percentComplete: Double

    var progressState: LoopKit.DeviceLifecycleProgressState
}
