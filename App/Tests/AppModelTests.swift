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
    private(set) var starts = 0

    init(access: LocationAccess = .granted) { self.access = access }

    func requestAccess() { accessRequests += 1 }
    func requestPreciseAccess(completion: @escaping @MainActor () -> Void) {
        preciseRequests += 1
        preciseCompletion = completion
    }
    func start(isPaused: Bool) {
        self.isPaused = isPaused
        starts += 1
    }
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

/// Horloge avancée par l'essai : 20 s de route sans attendre 20 s.
final class FakeClock: RuntimeClock {
    var wallMillis = Int64(Date.now.timeIntervalSince1970 * 1000)
    var monotonicMillis: Int64 = 1_000_000
    /// Distance parcourue par le véhicule simulé.
    var traveledMeters = 0.0

    func advance(byMillis step: Int64) {
        wallMillis += step
        monotonicMillis += step
    }
}

@MainActor
struct AppModelTests {
    let source: FakeLocationSource
    let storage: AppModel.Storage
    let clock = FakeClock()
    let model: AppModel

    init() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        storage = .init(privateDirectory: root.appending(path: "private"), publishedDirectory: root.appending(path: "gpslogs"))
        source = FakeLocationSource()
        model = AppModel(source: source, storage: storage, clock: clock)
    }

    func relaunch(access: LocationAccess = .granted) -> (AppModel, FakeLocationSource) {
        let source = FakeLocationSource(access: access)
        return (AppModel(source: source, storage: storage, clock: clock), source)
    }

    /// Une position par seconde, plein nord.
    func drive(_ source: FakeLocationSource, fixes: Int, speed: Double = 25) {
        for _ in 0..<fixes {
            clock.advance(byMillis: 1000)
            clock.traveledMeters += speed
            source.onFix?(RawLocationFix(
                latitude: 44.86 + clock.traveledMeters / 111_194.9, longitude: -0.56,
                timestampMillis: clock.wallMillis, horizontalAccuracy: 5, speed: speed, speedAccuracy: 1
            ))
        }
    }

    /// Laisse passer un rafraîchissement d'écran.
    func refresh() async throws { try await Task.sleep(for: .milliseconds(700)) }

    func write(_ text: String, to name: String) throws {
        try FileManager.default.createDirectory(at: storage.privateDirectory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: storage.privateDirectory.appending(path: name))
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

    @Test("Autorisation rendue en cours de session : l'acquisition repart")
    func accessReturnsDuringSession() {
        model.perform(.sessionAction)
        source.answer(.denied)
        #expect(source.starts == 1)
        source.answer(.granted)
        #expect(source.starts == 2 && source.isPaused == false)
        #expect(model.readout.sessionState == .running)
        model.perform(.stop)
        source.answer(.granted)
        #expect(source.isPaused == nil)
    }

    @Test("TD-21 : l'écran suit la mesure ; TD-13, I-17 : relancée, l'application revient en pause")
    func measureThenRelaunch() async throws {
        model.perform(.sessionAction)
        #expect(Notice(model) == .measurementSuspended)
        drive(source, fixes: 21)
        try await refresh()
        #expect(abs(model.readout.totalDistanceMeters - 500) < 0.1)
        #expect(model.display.totalText == "0.50 km" && model.display.speedText == "90 km/h")
        #expect(model.display.signalText == "GPS OK")
        #expect(Notice(model) == nil)
        model.perform(.adjustPartialPlus100)
        let (total, partial) = (model.readout.totalDistanceMeters, model.readout.partialDistanceMeters)
        #expect(abs(partial - total - 100) < 1e-6)

        // L'alerte reste jusqu'à ce que l'utilisateur reprenne la main, même après un
        // second lancement ou une correction.
        for _ in 0..<2 {
            let (relaunched, relaunchedSource) = relaunch()
            #expect(relaunched.readout.sessionState == .paused)
            #expect(relaunched.readout.totalDistanceMeters == total)
            #expect(relaunched.readout.partialDistanceMeters == partial)
            #expect(Notice(relaunched) == .interruptedSession)
            #expect(relaunchedSource.isPaused == true)
        }
        let (relaunched, _) = relaunch()
        relaunched.perform(.adjustPartialPlus10)
        #expect(Notice(relaunched) == .interruptedSession)
        relaunched.perform(.sessionAction)
        #expect(Notice(relaunched) == .measurementSuspended)
    }

    @Test("TD-09 : ce qui empêche de mesurer passe avant le reste ; la pause est signalée")
    func noticePriority() async throws {
        model.perform(.sessionAction)
        drive(source, fixes: 2, speed: 0) // en roulant, la pause ferait perdre 50 m
        model.perform(.sessionAction)
        #expect(Notice(model) == .paused)
        try write("?", to: "calibration.json")
        let (relaunched, relaunchedSource) = relaunch()
        #expect(relaunched.isCalibrationUnreadable)
        #expect(Notice(relaunched) == .paused)

        // Écriture impossible : un fichier occupe la place du dossier.
        try FileManager.default.removeItem(at: storage.privateDirectory)
        try Data().write(to: storage.privateDirectory)
        relaunched.perform(.adjustPartialPlus10)
        #expect(Notice(relaunched) == .persistenceFailure)
        relaunched.perform(.sessionAction)
        #expect(Notice(relaunched) == .measurementSuspended)
        relaunchedSource.answer(.reduced)
        #expect(Notice(relaunched) == .preciseLocationRequired)
        relaunchedSource.answer(.denied)
        #expect(Notice(relaunched) == .accessDenied)

        relaunchedSource.answer(.granted)
        try FileManager.default.removeItem(at: storage.privateDirectory)
        drive(relaunchedSource, fixes: 6) // sauvegarde périodique retentée
        try await refresh()
        #expect(!relaunched.hasPersistenceFailure)
        #expect(relaunched.readout.isLogInterrupted)
    }

    @Test("A-10, A-11 : distance perdue ou douteuse annoncée à l'écran")
    func unreliableDistance() async throws {
        model.perform(.sessionAction)
        drive(source, fixes: 12, speed: 1)
        try await refresh()
        #expect(Notice(model) == .uncertainDistance)
        drive(source, fixes: 20)
        try await refresh()
        #expect(Notice(model) == nil)
        clock.advance(byMillis: 30_000)
        clock.traveledMeters += 750
        drive(source, fixes: 2)
        try await refresh()
        #expect(Notice(model) == .missingDistance)
        model.perform(.adjustPartialPlus100)
        #expect(Notice(model) == nil)
    }

    @Test("Compteurs illisibles : zéro, et une alerte jusqu'à la prochaine session")
    func corruptedState() throws {
        try write("{", to: "trip-state.json")
        let (model, _) = relaunch()
        #expect(model.isStopped && model.readout.totalDistanceMeters == 0)
        #expect(Notice(model) == .unreadableState)
        model.perform(.sessionAction)
        drive(source, fixes: 1)
        #expect(model.readout.incident == nil)
    }

    @Test("Interdiction ferme : la trace n'existe qu'après l'arrêt")
    func traceIsPublishedAfterStop() async throws {
        model.perform(.sessionAction)
        drive(source, fixes: 4)
        model.perform(.sessionAction)
        #expect(model.archive.traces().isEmpty)
        model.perform(.stop)
        #expect(model.pendingPublications == 1)
        for _ in 0..<50 where model.pendingPublications > 0 { try await Task.sleep(for: .milliseconds(100)) }
        let trace = try #require(model.archive.traces().first)
        #expect(model.archive.track(of: trace).points.count == 4)
        #expect(model.archive.files(of: trace).count == 2)
        #expect(model.unpublishedLogs == 0)
        #if canImport(Darwin)
        // Les trajets ne partent pas dans la sauvegarde iCloud.
        for directory in [model.archive.workDirectory, model.archive.publishedDirectory] {
            #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
        #endif
    }

    @Test("Trace impossible à enregistrer : comptée, puis publiée au lancement suivant")
    func unpublishedLogIsCounted() async throws {
        try Data().write(to: storage.publishedDirectory) // un fichier occupe la place du dossier
        model.perform(.sessionAction)
        drive(source, fixes: 3)
        model.perform(.stop)
        for _ in 0..<50 where model.pendingPublications > 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(model.unpublishedLogs == 1)
        try FileManager.default.removeItem(at: storage.publishedDirectory)
        let (relaunched, _) = relaunch()
        for _ in 0..<50 where relaunched.pendingPublications > 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(relaunched.unpublishedLogs == 0 && relaunched.archive.traces().count == 1)
    }

    @Test("Un journal resté en attente est publié au lancement suivant, session arrêtée seulement")
    func pendingLogIsPublishedAtLaunch() {
        model.perform(.sessionAction)
        drive(source, fixes: 3)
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

    @Test("Calibration illisible : valeur neutre, alerte jusqu'au prochain réglage")
    func corruptedCalibration() throws {
        try write("?", to: "calibration.json")
        let (model, _) = relaunch()
        #expect(model.calibration == .neutral)
        #expect(Notice(model) == .unreadableCalibration)
        model.adjustCalibration(byPerMille: 1)
        #expect(Notice(model) == nil)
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
        #expect(BuildInfo.revision.contains(/^\d+\.\d+\.\d+\+[0-9a-f]{7,}/), "\(BuildInfo.revision)")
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
