//
//  AidexCGMKitStartupView.swift
//  CGMBLEKitUI
//
//  Created by Pete Schwamb on 9/24/22.
//  Copyright © 2022 LoopKit Authors. All rights reserved.
//

import Foundation
import SwiftUI

struct AidexCGMKitStartupView: View {
    var didContinue: (() -> Void)?
    var didCancel: (() -> Void)?

    @Environment(\.appName) private var appName

    var body: some View {
        VStack(alignment: .center, spacing: 20) {
            Spacer()
            Text(LocalizedString("Aidex / Linx / Lumiflex", comment: "Title on WelcomeView"))
                .font(.largeTitle)
                .fontWeight(.semibold)
            Text(String(format: LocalizedString("%1$@ reads Aidex, Linx and Lumiflex CGM data directly over Bluetooth. No companion app is required.", comment: "Descriptive text on AidexCGMKitStartupView (1: appName)"), self.appName))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundColor(.secondary)
            Spacer()
            Button(action: { self.didContinue?() }) {
                Text(LocalizedString("Continue", comment:"Button title for starting setup"))
                    .actionButtonStyle(.primary)
            }
            Button(action: { self.didCancel?() } ) {
                Text(LocalizedString("Cancel", comment: "Button text to cancel AidexCGMKit setup")).padding(.top, 20)
            }
        }
        .padding()
        .environment(\.horizontalSizeClass, .compact)
        .navigationBarTitle("")
        .navigationBarHidden(true)
    }
}

struct WelcomeView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            AidexCGMKitStartupView()
        }
        .previewDevice("iPod touch (7th generation)")
    }
}
