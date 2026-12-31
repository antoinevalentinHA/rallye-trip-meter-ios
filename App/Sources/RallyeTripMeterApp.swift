// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI

/// Crée le modèle une fois UIKit prêt et sauvegarde à la fermeture.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel(source: CoreLocationSource())

    func applicationWillTerminate(_ application: UIApplication) { model.saveNow() }
}

@main
struct RallyeTripMeterApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TripView(model: delegate.model)
                .tint(Palette.accent)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { delegate.model.saveNow() }
                }
        }
    }
}
