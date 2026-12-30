// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import CoreLocation
import Testing
import TripMeterCore
import UIKit
@testable import RallyeTripMeter

@MainActor
final class FakeLocationSource: LocationSource {
    var access: LocationAccess
    var onFix: ((RawLocationFix) -> Void)?
    var onAccessChange: (() -> Void)?
    private(set) var accessRequests = 0
    private(set) var preciseRequests = 0
    private var preciseCompletion: (@MainActor () -> Void)?
    /// `nil` : acquisition arrêtée ; sinon, acquisition de pause ou de mesure.
    private(set) var isPaused: Bool?

    init(access: LocationAccess = .granted) { self.access = access }

    func requestAccess() { accessRequests += 1 }
    func requestPreciseAccess(completion: @escaping @MainActor () -> Void) {
        preciseRequests += 1
        preciseCompletion = completion
    }
    func start(isPaused: Bool) { self.isPaused = isPaused }
    func stop() { isPaused = nil }

    func answer(_ access: LocationAccess) {
        self.access = access
        onAccessChange?()
    }

    /// Réponse à la demande de position exacte. iOS ne signale un changement que si elle est accordée.
    func answerPreciseRequest(granted: Bool) {
        if granted { answer(.granted) }
        preciseCompletion?()
        preciseCompletion = nil
    }
}

@MainActor
struct AppModelTests {
    let source: FakeLocationSource
    let storage: AppModel.Storage
    let model: AppModel

    init() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "app-\(UUID().uuidString)")
        storage = .init(privateDirectory: root.appending(path: "private"), publishedDirectory: root.appending(path: "gpslogs"))
        source = FakeLocationSource()
        model = AppModel(source: source, storage: storage)
    }

    func relaunch(access: LocationAccess = .granted) -> (AppModel, FakeLocationSource) {
        let source = FakeLocationSource(access: access)
        return (AppModel(source: source, storage: storage), source)
    }

    /// Livre des positions réellement espacées dans le temps, à 25 m/s.
    func drive(_ model: AppModel, _ source: FakeLocationSource, fixes: Int) async throws {
        for index in 0..<fixes {
            source.onFix?(RawLocationFix(
                latitude: 44.86 + Double(index) * 5 / 111_194.9, longitude: -0.56,
                timestampMillis: Int64(Date.now.timeIntervalSince1970 * 1000),
                horizontalAccuracy: 5, speed: 25, speedAccuracy: 1
            ))
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    @Test("Au premier lancement : arrêté, aucune acquisition, aucune demande d'autorisation")
    func firstLaunch() {
        #expect(model.isStopped)
        #expect(source.isPaused == nil)
        #expect(source.accessRequests == 0)
        #expect(!model.hasPersistenceFailure)
        #expect(Notice(model) == nil)
    }

    @Test("LE-16, LE §9.3 : l'acquisition suit la session")
    func acquisitionFollowsSession() {
        model.perform(.sessionAction)
        #expect(model.readout.sessionState == .running)
        #expect(source.isPaused == false)
        model.perform(.sessionAction)
        #expect(source.isPaused == true)
        model.perform(.stop)
        #expect(source.isPaused == nil)
    }

    @Test("LE-14 : START demande l'autorisation et ne démarre qu'une fois accordée")
    func startWaitsForAccess() {
        let (model, source) = relaunch(access: .undetermined)
        model.perform(.sessionAction)
        #expect(source.accessRequests == 1)
        #expect(model.isStopped)
        source.answer(.granted)
        #expect(model.readout.sessionState == .running)
        source.onAccessChange?() // iOS notifie parfois deux fois
        #expect(model.readout.sessionState == .running)
    }

    @Test("Refus : session non démarrée, explication, pas de relance automatique")
    func refusal() {
        let (model, source) = relaunch(access: .undetermined)
        model.perform(.sessionAction)
        source.answer(.denied)
        #expect(model.isStopped)
        #expect(model.prompt == .locationDenied)
        #expect(Notice(model) == .accessDenied)
        source.answer(.granted) // accordé plus tard dans Réglages
        #expect(model.isStopped)
        #expect(Notice(model) == nil)
    }

    @Test("Position approximative : la position exacte est demandée, sinon pas de session")
    func reducedAccuracy() {
        let (model, source) = relaunch(access: .undetermined)
        model.perform(.sessionAction)
        source.answer(.reduced)
        #expect(source.preciseRequests == 1)
        #expect(model.isStopped && model.prompt == nil)
        source.answer(.reduced) // notification répétée, avant la réponse
        #expect(source.preciseRequests == 1 && model.prompt == nil)
        source.answerPreciseRequest(granted: false)
        #expect(model.isStopped && model.prompt == .preciseLocationRequired)
        #expect(Notice(model) == .preciseLocationRequired)

        model.perform(.sessionAction)
        #expect(source.preciseRequests == 2)
        source.answerPreciseRequest(granted: true)
        #expect(model.readout.sessionState == .running)
    }

    @Test("La pause reste possible si l'autorisation est retirée en cours de session")
    func pauseWithoutAccess() {
        model.perform(.sessionAction)
        source.answer(.denied)
        #expect(Notice(model) == .accessDenied)
        model.perform(.sessionAction)
        #expect(model.readout.sessionState == .paused)
        model.perform(.sessionAction)
        #expect(model.readout.sessionState == .paused)
        #expect(model.prompt == .locationDenied)
    }

    @Test("TD-21 : l'écran suit la mesure ; TD-13, I-17 : relancée, l'application revient en pause")
    func measureThenRelaunch() async throws {
        model.perform(.sessionAction)
        #expect(Notice(model) == .measurementSuspended)
        try await drive(model, source, fixes: 16)
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.readout.totalDistanceMeters > 40)
        #expect(model.display.signalText == "GPS OK")
        #expect(Notice(model) == nil)
        model.perform(.adjustPartialPlus100)
        let (total, partial) = (model.readout.totalDistanceMeters, model.readout.partialDistanceMeters)
        #expect(abs(partial - total - 100) < 1e-6)

        let (relaunched, relaunchedSource) = relaunch()
        #expect(relaunched.readout.sessionState == .paused)
        #expect(relaunched.readout.totalDistanceMeters == total)
        #expect(relaunched.readout.partialDistanceMeters == partial)
        #expect(relaunched.hasInterruptedSession)
        #expect(Notice(relaunched) == .interruptedSession)
        #expect(relaunchedSource.isPaused == true)
        relaunched.perform(.sessionAction)
        #expect(!relaunched.hasInterruptedSession)
    }

    @Test("Interdiction ferme : la trace n'existe qu'après l'arrêt")
    func traceIsPublishedAfterStop() async throws {
        model.perform(.sessionAction)
        try await drive(model, source, fixes: 4)
        model.perform(.sessionAction)
        #expect(model.archive.traces().isEmpty)
        model.perform(.stop)
        #expect(model.pendingPublications == 1)
        for _ in 0..<50 where model.pendingPublications > 0 { try await Task.sleep(for: .milliseconds(100)) }
        let trace = try #require(model.archive.traces().first)
        #expect(model.archive.track(of: trace).points.count == 4)
        #expect(model.archive.files(of: trace).count == 2)
    }

    @Test("Un journal resté en attente est publié au lancement suivant, session arrêtée seulement")
    func pendingLogIsPublishedAtLaunch() async throws {
        model.perform(.sessionAction)
        try await drive(model, source, fixes: 3)
        model.saveNow()
        let (relaunched, _) = relaunch()
        #expect(relaunched.pendingPublications == 0) // en pause : rien n'est publié
        relaunched.perform(.stop)
        #expect(relaunched.pendingPublications == 1)
    }

    @Test("La calibration est conservée et ne change que l'affichage")
    func calibration() {
        model.perform(.adjustPartialPlus100)
        model.adjustCalibration(byPerMille: 10)
        model.adjustCalibration(byPerMille: 10)
        #expect(model.display.partialText == "0.10 km")
        #expect(model.readout.partialDistanceMeters == 100)
        #expect(relaunch().0.calibration.perMille == 1_020)
        model.resetCalibration()
        #expect(relaunch().0.calibration == .neutral)
    }

    @Test("Calibration illisible : valeur neutre et alerte de sauvegarde")
    func corruptedCalibration() throws {
        try FileManager.default.createDirectory(at: storage.privateDirectory, withIntermediateDirectories: true)
        try Data("?".utf8).write(to: storage.privateDirectory.appending(path: "calibration.json"))
        let (model, _) = relaunch()
        #expect(model.calibration == .neutral)
        #expect(Notice(model) == .persistenceFailure)
    }
}

struct PlatformTests {
    @Test("Conversion Core Location : millisecondes, valeurs négatives conservées puis écartées")
    func locationConversion() {
        let location = CLLocation(
            coordinate: .init(latitude: 44.86, longitude: -0.56), altitude: 12, horizontalAccuracy: 4.5, verticalAccuracy: -1,
            course: -1, courseAccuracy: -1, speed: -1, speedAccuracy: -1,
            timestamp: Date(timeIntervalSince1970: 1_790_000_000.1234)
        )
        let fix = RawLocationFix(location)
        #expect(fix.timestampMillis == 1_790_000_000_123)
        #expect(fix.altitudeMeters == nil)
        #expect(fix.speed == -1)
        #expect(fix.sample?.speedMetersPerSecond == nil)
        #expect(fix.sample?.accuracyMeters == 4.5)
    }

    @Test("Déclarations sans lesquelles l'acquisition serait refusée ou suspendue")
    func infoPlist() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["UIBackgroundModes"] as? [String] == ["location"])
        #expect((info["NSLocationWhenInUseUsageDescription"] as? String)?.isEmpty == false)
        let purposes = info["NSLocationTemporaryUsageDescriptionDictionary"] as? [String: String]
        #expect(purposes?["DistanceMeasurement"]?.isEmpty == false)
        #expect(info["UIFileSharingEnabled"] as? Bool == true)
        #expect((info["UISupportedInterfaceOrientations"] as? [String])?.count == 3)
        #expect(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy") != nil)
    }

    @Test("Trace dessinée sans déformation : 100 m est et 100 m nord font la même longueur")
    func projectionKeepsProportions() {
        let north = 100 / 111_194.9266
        let east = north / cos(44.86 * .pi / 180)
        let track = [
            GpxTrackPoint(latitude: 44.86, longitude: -0.56, timeMillis: nil),
            GpxTrackPoint(latitude: 44.86, longitude: -0.56 + east, timeMillis: nil),
            GpxTrackPoint(latitude: 44.86 + north, longitude: -0.56 + east, timeMillis: nil),
        ]
        let points = TrackProjection(track).points(in: CGSize(width: 300, height: 500))
        let horizontal = points[1].x - points[0].x
        let vertical = points[1].y - points[2].y
        #expect(abs(horizontal - vertical) < 0.05)
        #expect(abs(horizontal - 300 * 0.84) < 0.01)
        #expect(points.allSatisfy { (0...300).contains($0.x) && (0...500).contains($0.y) })
    }

    @Test("Parcours immobile : un point au centre, pas de division par zéro")
    func motionlessTrack() {
        let point = GpxTrackPoint(latitude: 44.86, longitude: -0.56, timeMillis: nil)
        let points = TrackProjection([point, point]).points(in: CGSize(width: 100, height: 60))
        #expect(points == [CGPoint(x: 50, y: 30), CGPoint(x: 50, y: 30)])
    }

    @Test("Durées", arguments: [(Int64(0), "0m00s"), (65_000, "1m05s"), (3_600_000, "1h00m00s"), (45_296_000, "12h34m56s")])
    func durations(millis: Int64, text: String) {
        #expect(TraceFormat.duration(millis) == text)
    }
}
