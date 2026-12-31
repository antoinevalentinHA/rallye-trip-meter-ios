// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import CoreLocation
import TripMeterCore

/// Ce que l'utilisateur a autorisé, vu depuis la mesure.
enum LocationAccess: Equatable {
    case undetermined
    /// Refus, restriction ou service de localisation coupé.
    case denied
    /// Position approximative (plusieurs kilomètres) : inutilisable pour mesurer.
    case reduced
    case granted
}

/// Source de positions. Seule `CoreLocationSource` connaît Core Location.
@MainActor
protocol LocationSource: AnyObject {
    var access: LocationAccess { get }
    var onFix: ((RawLocationFix) -> Void)? { get set }
    var onAccessChange: (() -> Void)? { get set }
    func requestAccess()
    /// `completion` est appelée une fois la réponse donnée, quelle qu'elle soit.
    func requestPreciseAccess(completion: @escaping @MainActor () -> Void)
    /// - Parameter isPaused: la position ne sert alors qu'au statut GPS.
    func start(isPaused: Bool)
    func stop()
}

/// Acquisition Core Location (docs/contrats/acquisition_ios.md). Ne filtre rien et
/// ne calcule aucune distance : chaque position reçue est transmise telle quelle.
@MainActor
final class CoreLocationSource: NSObject, LocationSource {
    var onFix: ((RawLocationFix) -> Void)?
    var onAccessChange: (() -> Void)?

    private static let preciseLocationPurpose = "DistanceMeasurement"
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.distanceFilter = kCLDistanceFilterNone
        // Véhicule, mais sans recalage sur la route réservé à `.automotiveNavigation` :
        // la distance mesurée doit être celle du GPS, pas celle d'une carte.
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    var access: LocationAccess {
        switch manager.authorizationStatus {
        case .notDetermined: .undetermined
        case .authorizedAlways, .authorizedWhenInUse:
            manager.accuracyAuthorization == .fullAccuracy ? .granted : .reduced
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    func requestAccess() { manager.requestWhenInUseAuthorization() }

    func requestPreciseAccess(completion: @escaping @MainActor () -> Void) {
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: Self.preciseLocationPurpose) { @Sendable _ in
            Task { @MainActor in completion() }
        }
    }

    func start(isPaused: Bool) {
        manager.desiredAccuracy = isPaused ? kCLLocationAccuracyBest : kCLLocationAccuracyBestForNavigation
        // Sans ces deux lignes, verrouiller l'écran suspendrait l'application et la mesure.
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }
}

/// `CLLocationManager` rappelle sur le fil où il a été créé, ici le principal.
extension CoreLocationSource: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { onAccessChange?() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map(RawLocationFix.init)
        MainActor.assumeIsolated { fixes.forEach { onFix?($0) } }
    }

    /// Une erreur n'apporte aucune position : la perte du signal est déjà constatée par
    /// la surveillance du cœur, et un refus d'autorisation arrive par l'autre méthode.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

extension RawLocationFix {
    init(_ location: CLLocation) {
        self.init(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitudeMeters: location.verticalAccuracy > 0 ? location.altitude : nil,
            timestampMillis: Int64((location.timestamp.timeIntervalSince1970 * 1000).rounded()),
            horizontalAccuracy: location.horizontalAccuracy,
            speed: location.speed,
            speedAccuracy: location.speedAccuracy
        )
    }
}
