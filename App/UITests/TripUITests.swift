// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import CoreLocation
import XCTest

/// Parcours réels sur simulateur. Les positions sont données au simulateur et traversent
/// Core Location : rien n'est injecté dans l'application.
@MainActor
final class TripUITests: XCTestCase {
    private var app: XCUIApplication!
    private var vehicle: Timer?
    private static var meters = 0.0
    private static var speed = 0.0
    private static var movedAt = Date.now

    /// Un véhicule roule plein nord, à cette vitesse en m/s, et donne une position par
    /// seconde. Les trajets de `simctl location` ne conviennent pas : leur vitesse n'a pas
    /// de précision, et Core Location la déclare donc invalide.
    private func drive(at speed: Double) {
        Self.moveVehicle()
        Self.speed = speed
        guard vehicle == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { Self.moveVehicle() } }
        RunLoop.main.add(timer, forMode: .common)
        vehicle = timer
    }

    private static func moveVehicle() {
        let now = Date.now
        meters += speed * now.timeIntervalSince(movedAt)
        movedAt = now
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 44.86 + meters / 111_195, longitude: -0.56),
            altitude: 20, horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, courseAccuracy: 1,
            speed: speed, speedAccuracy: 0.5, timestamp: now
        ))
    }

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

    override func tearDown() async throws {
        vehicle?.invalidate()
        vehicle = nil
        Self.speed = 0
        XCUIDevice.shared.orientation = .portrait
    }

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
            guard Date.now < limit else {
                capture("delai-depasse")
                return XCTFail("Délai dépassé : \(what)")
            }
            RunLoop.current.run(until: .now.addingTimeInterval(0.25))
        }
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: .now.addingTimeInterval(seconds)) }

    /// Une cible hors d'atteinte est un défaut : dire laquelle, et ce qu'il y a à l'écran.
    private func press(_ target: XCUIElement) {
        let limit = Date.now.addingTimeInterval(5)
        while !target.isHittable, Date.now < limit { pause(0.25) }
        guard !target.isHittable else { return target.tap() }
        capture("cible-hors-d-atteinte")
        for item in app.descendants(matching: .any).allElementsBoundByIndex where !item.identifier.isEmpty {
            print("DIAGNOSTIC \(item.elementType.rawValue) \(item.identifier) \(item.frame) touchable=\(item.isHittable)")
        }
        print("DIAGNOSTIC état \(app.state.rawValue), alertes système \(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.count)")
        XCTFail("Non touchable : \(target)")
    }

    private func choose(_ item: String) {
        press(element("options"))
        let button = app.buttons[item].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3), "Option absente : \(item)")
        button.tap()
    }

    private var permission: XCUIElement {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
    }

    /// La demande d'autorisation parle la langue du simulateur, l'application le français.
    private func answerPermission(_ french: String, _ english: String) {
        permission.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", french, english))
            .firstMatch.tap()
    }

    private func startSession() {
        let button = app.buttons["sessionAction"]
        button.tap()
        wait(15, "demande d'autorisation ou session active") { permission.exists || button.label == "PAUSE" }
        if permission.exists {
            capture("autorisation")
            answerPermission("active", "While Using")
        }
        wait(10, "session active") { button.label == "PAUSE" }
    }

    /// START à l'arrêt, attente du GPS, puis départ à 15 m/s.
    private func startSessionAndDrive() {
        drive(at: 0)
        startSession()
        wait(40, "GPS OK") { element("gpsStatus").label.contains("GPS OK") }
        drive(at: 15)
        wait(40, "départ mesuré") { meters("total") > 0 }
    }

    /// Une PAUSE en roulant, ou sans position depuis 10 s, peut perdre plus de 30 m : l'écran
    /// annonce alors « DISTANCE INCOMPLÈTE » plutôt que la pause. Une commande l'efface.
    private func acknowledgeLoss() {
        app.buttons["correction+10"].tap()
        app.buttons["correction−10"].tap()
    }

    private func stopSession() {
        choose("Terminer la session")
        app.alerts.buttons["Terminer"].tap()
        wait(5, "session arrêtée") { app.buttons["sessionAction"].label == "START" }
    }

    /// Tout est visible, touchable, lisible et dans l'écran, sans défilement.
    /// `alerts` : ce qui doit s'afficher en plus dans ce contexte.
    private func assertEverythingFits(_ context: String, alerts: [(String, CGFloat)] = []) {
        let screen = app.windows.firstMatch.frame
        let isLandscape = screen.width > screen.height
        // Hauteur minimale de chaque élément, en points.
        let minimums: [(String, CGFloat)] = [
            ("partial", 140), ("total", 80), ("speed", isLandscape ? 48 : 75),
            ("correction−100", 56), ("correction−10", 56), ("correction+10", 56), ("correction+100", 56),
            ("sessionAction", 56), ("options", 44), ("gpsStatus", 14), ("sessionStatus", 14),
        ] + alerts
        for (identifier, height) in minimums {
            let item = element(identifier)
            XCTAssertTrue(item.exists, "\(context) : \(identifier) absent")
            XCTAssertTrue(screen.contains(item.frame), "\(context) : \(identifier) sort de l'écran \(item.frame)")
            XCTAssertGreaterThanOrEqual(item.frame.height.rounded(), height, "\(context) : \(identifier) trop petit")
        }
        for identifier in ["partial", "options", "sessionAction", "correction−100", "correction−10", "correction+10", "correction+100"] {
            XCTAssertTrue(element(identifier).isHittable, "\(context) : \(identifier) non touchable")
        }
        let all = minimums.map(\.0)
        for (index, one) in all.enumerated() {
            for other in all[(index + 1)...] {
                let overlap = element(one).frame.intersection(element(other).frame)
                XCTAssertTrue(overlap.isNull || overlap.width < 1 || overlap.height < 1, "\(context) : \(one) recouvre \(other)")
            }
        }
        XCTAssertEqual(app.scrollViews.count, 0, "\(context) : l'écran principal défile")
        let partial = element("partial").frame
        XCTAssertGreaterThan(partial.width * partial.height, element("total").frame.width * element("total").frame.height)
    }

    private func rotate(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        wait(5, "rotation") {
            let screen = app.windows.firstMatch.frame
            return (screen.width > screen.height) == orientation.isLandscape
        }
        pause(1)
    }

    // MARK: - Essais

    /// Position refusée : aucune session ne démarre, et l'application dit pourquoi.
    func test0_PositionRefusee() {
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        defer { app.resetAuthorizationStatus(for: .location) }
        app.launch()
        app.buttons["sessionAction"].tap()
        wait(15, "demande d'autorisation") { permission.exists }
        answerPermission("Ne pas", "Don")
        XCTAssertTrue(app.alerts["GPS non autorisé"].waitForExistence(timeout: 10))
        capture("position-refusee")
        app.alerts.buttons["Annuler"].tap()
        XCTAssertEqual(app.buttons["sessionAction"].label, "START")
        XCTAssertEqual(element("notice").label, "GPS NON AUTORISÉ")
    }

    func test1_SessionComplete() {
        capture("portrait-arrete")
        startSessionAndDrive()
        XCTAssertTrue(element("gpsStatus").label.contains("GPS OK"), element("gpsStatus").label)
        capture("portrait-actif")

        // Assez long pour que l'arrondi à 10 m et le délai de lecture comptent peu.
        let (start, startedAt) = (meters("total"), Date.now)
        pause(40)
        let speed = (meters("total") - start) / Date.now.timeIntervalSince(startedAt)
        XCTAssertEqual(speed, 15, accuracy: 2, "Distance mesurée incohérente avec la vitesse simulée")

        // Correction : le partiel seul.
        let before = meters("partial") - meters("total")
        app.buttons["correction+100"].tap()
        XCTAssertEqual(meters("partial") - meters("total") - before, 100, accuracy: 25)

        // Le menu reste ouvert et utilisable pendant que les compteurs défilent.
        press(element("options"))
        let resetTotal = app.buttons["Réinitialiser total"].firstMatch
        XCTAssertTrue(resetTotal.waitForExistence(timeout: 3))
        pause(5)
        XCTAssertTrue(resetTotal.isHittable, "Menu refermé par le rafraîchissement")
        resetTotal.tap()
        let kept = meters("partial")
        app.alerts.buttons["Réinitialiser"].tap()
        XCTAssertLessThan(meters("total"), 100)
        XCTAssertGreaterThanOrEqual(meters("partial"), kept)

        // Rotation : rien n'est perdu (TD-13).
        let beforeRotation = meters("total")
        rotate(.landscapeLeft)
        XCTAssertGreaterThanOrEqual(meters("total"), beforeRotation)
        assertEverythingFits("paysage actif")
        capture("paysage-actif")

        // Pause : compteurs figés, vitesse nulle, traces inaccessibles.
        app.buttons["sessionAction"].tap()
        let pausedAt = Date.now
        acknowledgeLoss()
        let paused = (meters("total"), meters("partial"))
        pause(5)
        XCTAssertEqual(meters("total"), paused.0)
        XCTAssertEqual(meters("partial"), paused.1)
        XCTAssertEqual(element("speed").value as? String, "0 km/h")
        XCTAssertEqual(element("notice").label, "SESSION EN PAUSE")
        capture("paysage-pause")
        rotate(.portrait)
        press(element("options"))
        XCTAssertTrue(app.buttons["Traces"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Traces"].firstMatch.isEnabled)
        capture("options")
        app.buttons["Terminer la session"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        capture("confirmation")
        app.alerts.buttons["Annuler"].tap()
        XCTAssertEqual(app.buttons["sessionAction"].label, "REPRISE")

        // Reprise : plus de 180 m roulés pendant la pause ne sont pas rattrapés (I-12), et
        // la mesure repart aussitôt.
        pause(max(0, 12 - Date.now.timeIntervalSince(pausedAt)))
        app.buttons["sessionAction"].tap()
        wait(20, "mesure reprise") { meters("total") > paused.0 }
        XCTAssertLessThan(meters("total") - paused.0, 100)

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
        startSessionAndDrive()
        let before = meters("total")
        XCUIDevice.shared.press(.home)
        wait(10, "passage en arrière-plan") { app.state != .runningForeground }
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
        wait(15, "alerte levée") { !element("notice").exists || element("notice").label == "DISTANCE INCOMPLÈTE" }
        stopSession()
    }

    func test3_Calibration() {
        for _ in 0..<10 { app.buttons["correction+100"].tap() }
        XCTAssertEqual(meters("partial"), 1000)
        choose("Calibration")
        for _ in 0..<5 { app.buttons["+0.010"].tap() }
        let coefficient = NSPredicate(format: "label CONTAINS '1.050' OR value CONTAINS '1.050'")
        XCTAssertTrue(app.descendants(matching: .any).matching(coefficient).firstMatch.exists)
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

    /// Joué sur plusieurs tailles d'iPhone, avec une alerte et une calibration affichées.
    func test4_Disposition() {
        let model = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "iPhone"
        for _ in 0..<12 { app.buttons["correction+100"].tap() }
        choose("Calibration")
        app.buttons["+0.010"].tap()
        app.buttons["Fermer"].tap()
        startSession()
        app.buttons["sessionAction"].tap()
        acknowledgeLoss()
        XCTAssertEqual(element("notice").label, "SESSION EN PAUSE")
        let ordinaryWidth = element("options").frame.width
        let alerts: [(String, CGFloat)] = [("notice", 34), ("calibrationBadge", 14)]
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeRight, "paysage")] {
            rotate(orientation)
            assertEverythingFits("\(model) \(name)", alerts: alerts)
            capture("\(model) \(name)")
        }

        // Même écran avec la plus grande taille de texte que l'écran principal suit.
        rotate(.portrait)
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertEqual(element("notice").label, "SESSION EN PAUSE")
        XCTAssertGreaterThan(element("options").frame.width, ordinaryWidth * 1.1, "Taille de texte non appliquée")
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeRight, "paysage")] {
            rotate(orientation)
            assertEverythingFits("\(model) \(name), grand texte", alerts: alerts)
            capture("\(model) \(name) grand texte")
        }
        rotate(.portrait)
        app.terminate()
        app.launchArguments = []
        app.launch()
        choose("Calibration")
        app.buttons["Réinitialiser"].tap()
        app.buttons["Fermer"].tap()
        stopSession()
    }
}
