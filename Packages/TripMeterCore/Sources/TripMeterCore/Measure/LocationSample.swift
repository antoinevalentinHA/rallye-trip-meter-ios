// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Point géographique métier minimal (degrés décimaux, epoch en millisecondes).
///
/// Miroir de `domain/geo/GeoPoint.kt`. L'altitude est transportée mais jamais
/// utilisée par le calcul de distance.
public struct GeoPoint: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitudeMeters: Double?
    public var timestampMillis: Int64?

    public init(
        latitude: Double,
        longitude: Double,
        altitudeMeters: Double? = nil,
        timestampMillis: Int64? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.timestampMillis = timestampMillis
    }
}

/// Mesure de localisation exploitable par le domaine.
///
/// Une précision ou une vitesse absente vaut `nil` : elle n'est jamais fabriquée
/// (contrat LocationEngine, LE-05 et LE-06).
public struct LocationSample: Equatable, Sendable {
    public var point: GeoPoint
    public var accuracyMeters: Double?
    public var speedMetersPerSecond: Double?

    public init(
        point: GeoPoint,
        accuracyMeters: Double? = nil,
        speedMetersPerSecond: Double? = nil
    ) {
        self.point = point
        self.accuracyMeters = accuracyMeters
        self.speedMetersPerSecond = speedMetersPerSecond
    }
}
