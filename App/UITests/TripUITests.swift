// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import CoreLocation
import XCTest

/// Sonde provisoire : comment nourrir le simulateur iOS 26 en positions.
@MainActor
final class Sonde: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
    }

    private var permission: XCUIElement { XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func run(_ s: TimeInterval) { RunLoop.current.run(until: .now.addingTimeInterval(s)) }

    private func start() {
        app.buttons["sessionAction"].tap()
        run(3)
        if permission.exists { permission.buttons.element(boundBy: 1).tap() }
        run(1)
    }

    private func stop() {
        element("options").tap()
        app.buttons["Terminer la session"].firstMatch.tap()
        app.alerts.buttons["Terminer"].tap()
        run(2)
    }

    nonisolated static func fix(_ t: Double) -> XCUILocation {
        XCUILocation(location: CLLocation(
            coordinate: .init(latitude: 44.86 + 15 * t / 111_195, longitude: -0.56), altitude: 20,
            horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, courseAccuracy: 1,
            speed: 15, speedAccuracy: 0.5, timestamp: .now
        ))
    }

    private func observe(_ name: String) {
        for i in 0..<10 {
            print("SONDE \(name) \(i) gps=\(element("gpsStatus").label) total=\(element("total").value ?? "?") vitesse=\(element("speed").value ?? "?")")
            run(2)
        }
    }

    private func drive(_ name: String) {
        print("SONDE \(name) prise en charge \(XCUIDevice.shared.supportsPressureInteraction)")
        start(); observe(name)
        app.terminate(); app.launch(); print("SONDE \(name) relancée")
        start(); observe(name + " bis"); stop()
    }

    func testA_minuteriePrincipale() {
        let begin = Date.now
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { XCUIDevice.shared.location = Self.fix(Date.now.timeIntervalSince(begin)) }
        }
        RunLoop.main.add(timer, forMode: .common)
        drive("A"); timer.invalidate()
    }

    func testB_filSecondaire() {
        let begin = Date.now
        nonisolated(unsafe) let device = XCUIDevice.shared
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now(), repeating: 1)
        timer.setEventHandler { device.setValue(Self.fix(Date.now.timeIntervalSince(begin)), forKey: "location") }
        timer.resume()
        drive("B"); timer.cancel()
    }

    /// Trajet lancé par le script juste avant.
    func testD_script() { drive("D") }

    func testE_menu() {
        for i in 0..<8 {
            app.terminate(); app.launch()
            let begin = Date.now
            element("options").tap()
            let item = app.buttons["Calibration"].firstMatch
            let found = item.waitForExistence(timeout: 5)
            item.tap()
            let ok = app.buttons["Fermer"].waitForExistence(timeout: 5)
            print("SONDE E \(i) trouvé=\(found) ouvert=\(ok) en \(Date.now.timeIntervalSince(begin)) s")
            app.buttons["Fermer"].tap()
        }
    }
}
