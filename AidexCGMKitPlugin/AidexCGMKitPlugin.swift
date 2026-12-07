//
//  CGMBLEKitAidexCGMKitPlugin.swift
//  CGMBLEKitAidexCGMKitPlugin
//
//  Created by Pete Schwamb on 9/24/22.
//  Copyright © 2022 LoopKit Authors. All rights reserved.
//

import os.log
import LoopKitUI
import AidexCGMKit
import AidexCGMKitUI

class AidexCGMKitPlugin: NSObject, CGMManagerUIPlugin {
    private let log = OSLog(category: "AidexCGMKitPlugin")

    public var cgmManagerType: CGMManagerUI.Type? {
        return AidexCGMKitCGMManager.self
    }

    override init() {
        super.init()
        log.default("Instantiated")
    }
}
