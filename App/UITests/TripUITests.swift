// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import XCTest

/// Parcours réels sur simulateur. Les positions viennent du simulateur
/// (`simctl location start`, voir .github/workflows/ios.yml) et traversent Core
/// Location : rien n'est injecté dans l'application.
@MainActor
final class TripUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launch()
        if app.buttons["sessionAction"].label != "START" { stopSession() }
        // Chaque essai repart de compteurs nuls, par les commandes de l'utilisateur.
        choose("Nouveau parcours")
        app.alerts.buttons["Nouveau parcours"].tap()
        XCTAssertEqual(meters("total"), 0)
        XCTAssertEqual(meters("partial"), 0)
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    // MARK: - Outils

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func meters(_ identifier: String) -> Double {
        let text = element(identifier).value as? String ?? ""
        guard let kilometers = Double(text.replacingOccurrences(of: " km", with: "")) else {
            XCTFail("Distance illisible : « \(text) »")
            return .nan
        }
        return kilometers * 1000
    }

    private func wait(_ timeout: TimeInterval, _ what: String, until condition: () -> Bool) {
        let limit = Date.now.addingTimeInterval(timeout)
        while !condition() {
            guard Date.now < limit else { return XCTFail("Délai dépassé : \(what)") }
            RunLoop.current.run(until: .now.addingTimeInterval(0.25))
        }
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: .now.addingTimeInterval(seconds)) }

    private func choose(_ item: String) {
        element("options").tap()
        let button = app.buttons[item].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3), "Option absente : \(item)")
        button.tap()
    }

    private func startSession() {
        app.buttons["sessionAction"].tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 3) {
            capture("autorisation")
            let allow = permission.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'active' OR label CONTAINS[c] 'While Using'"))
            allow.firstMatch.tap()
        }
        wait(10, "session active") { app.buttons["sessionAction"].label == "PAUSE" }
    }

    private func stopSession() {
        choose("Terminer la session")
        app.alerts.buttons["Terminer"].tap()
        wait(5, "session arrêtée") { app.buttons["sessionAction"].label == "START" }
    }

    /// Tout est visible, touchable et dans l'écran, sans défilement.
    private func assertEverythingFits(_ context: String) {
        let screen = app.windows.firstMatch.frame
        let identifiers = [
            "partial", "total", "speed", "gpsStatus", "sessionStatus", "options",
            "correction−100", "correction−10", "correction+10", "correction+100", "sessionAction",
        ]
        for identifier in identifiers {
            let item = element(identifier)
            XCTAssertTrue(item.exists, "\(context) : \(identifier) absent")
            XCTAssertTrue(screen.contains(item.frame), "\(context) : \(identifier) sort de l'écran \(item.frame)")
        }
        for identifier in identifiers.suffix(5) + ["partial", "options"] {
            XCTAssertTrue(element(identifier).isHittable, "\(context) : \(identifier) non touchable")
        }
        for identifier in identifiers.suffix(5) {
            XCTAssertGreaterThanOrEqual(element(identifier).frame.height, 56, "\(context) : \(identifier) trop petit")
        }
        XCTAssertEqual(app.scrollViews.count, 0, "\(context) : l'écran principal défile")
        let partial = element("partial").frame
        XCTAssertGreaterThan(partial.width * partial.height, element("total").frame.width * element("total").frame.height)
    }

    // MARK: - Essais

    func test1_SessionComplete() {
        capture("portrait-arrete")
        startSession()
        wait(40, "départ mesuré") { meters("total") > 0 }
        XCTAssertTrue(element("gpsStatus").label.contains("GPS OK"), element("gpsStatus").label)
        capture("portrait-actif")

        // Mesure : le simulateur roule à 15 m/s.
        let (start, startedAt) = (meters("total"), Date.now)
        pause(20)
        let speed = (meters("total") - start) / Date.now.timeIntervalSince(startedAt)
        XCTAssertEqual(speed, 15, accuracy: 2, "Distance mesurée incohérente avec la vitesse simulée")

        // Correction : le partiel seul.
        let before = meters("partial") - meters("total")
        app.buttons["correction+100"].tap()
        XCTAssertEqual(meters("partial") - meters("total") - before, 100, accuracy: 25)

        // Rotation : rien n'est perdu (TD-13).
        let beforeRotation = meters("total")
        XCUIDevice.shared.orientation = .landscapeLeft
        wait(5, "paysage") { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        pause(1)
        XCTAssertGreaterThanOrEqual(meters("total"), beforeRotation)
        assertEverythingFits("paysage actif")
        capture("paysage-actif")

        // Pause : compteurs figés, vitesse nulle, traces inaccessibles.
        app.buttons["sessionAction"].tap()
        let paused = (meters("total"), meters("partial"))
        pause(5)
        XCTAssertEqual(meters("total"), paused.0)
        XCTAssertEqual(meters("partial"), paused.1)
        XCTAssertEqual(element("speed").value as? String, "0 km/h")
        capture("paysage-pause")
        XCUIDevice.shared.orientation = .portrait
        pause(1)
        element("options").tap()
        XCTAssertTrue(app.buttons["Traces"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Traces"].firstMatch.isEnabled)
        capture("options")
        app.buttons["Terminer la session"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        capture("confirmation")
        app.alerts.buttons["Annuler"].tap()
        XCTAssertEqual(app.buttons["sessionAction"].label, "REPRISE")

        // Reprise : environ 80 m roulés pendant la pause ne sont pas rattrapés (I-12).
        app.buttons["sessionAction"].tap()
        pause(3)
        XCTAssertLessThan(meters("total") - paused.0, 60)

        // Remise à zéro du partiel : le total est intact.
        let total = meters("total")
        element("partial").tap()
        XCTAssertLessThan(meters("partial"), 200)
        XCTAssertGreaterThanOrEqual(meters("total"), total)
        stopSession()
        capture("portrait-termine")

        // Trace, seulement maintenant.
        choose("Traces")
        let trace = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'gpslog_'")).firstMatch
        XCTAssertTrue(trace.waitForExistence(timeout: 10))
        capture("traces-liste")
        trace.tap()
        XCTAssertTrue(element("trackShape").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["exportTrace"].exists)
        capture("traces-detail")
    }

    /// L'application ne quitte pas la mesure quand l'écran passe à autre chose, et une
    /// fermeture brutale ne perd pas la session.
    func test2_ArrierePlanEtFermeture() {
        startSession()
        wait(40, "départ mesuré") { meters("total") > 0 }
        let before = meters("total")
        XCUIDevice.shared.press(.home)
        pause(20)
        app.activate()
        wait(5, "retour") { app.buttons["sessionAction"].exists }
        XCTAssertGreaterThan(meters("total") - before, 240, "Mesure suspendue en arrière-plan")

        let beforeKill = meters("total")
        app.terminate()
        app.launch()
        XCTAssertEqual(app.buttons["sessionAction"].label, "REPRISE")
        XCTAssertEqual(meters("total"), beforeKill, accuracy: 90) // au plus 5 s perdues
        XCTAssertEqual(element("notice").label, "SESSION INTERROMPUE")
        capture("session-interrompue")
        app.buttons["sessionAction"].tap()
        wait(5, "alerte levée") { !element("notice").exists }
        stopSession()
    }

    func test3_Calibration() {
        for _ in 0..<10 { app.buttons["correction+100"].tap() }
        XCTAssertEqual(meters("partial"), 1000)
        choose("Calibration")
        for _ in 0..<5 { app.buttons["+0.010"].tap() }
        XCTAssertTrue(app.staticTexts["1.050"].exists)
        capture("calibration")
        app.buttons["Fermer"].tap()
        XCTAssertEqual(meters("partial"), 1050)
        XCTAssertEqual(element("calibrationBadge").label, "CAL 1.050")
        capture("portrait-calibre")
        choose("Calibration")
        app.buttons["Réinitialiser"].tap()
        app.buttons["Fermer"].tap()
        XCTAssertEqual(meters("partial"), 1000)
    }

    /// Joué sur plusieurs tailles d'iPhone.
    func test4_Disposition() {
        let model = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "iPhone"
        for _ in 0..<12 { app.buttons["correction+100"].tap() }
        assertEverythingFits("\(model) portrait")
        capture("\(model) portrait")
        XCUIDevice.shared.orientation = .landscapeRight
        wait(5, "paysage") { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        pause(1)
        assertEverythingFits("\(model) paysage")
        capture("\(model) paysage")
    }
}
