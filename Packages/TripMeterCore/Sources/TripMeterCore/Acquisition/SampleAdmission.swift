// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Position telle que livrée par Core Location, conventions Apple comprises : une
/// valeur négative de précision ou de vitesse signifie « invalide ».
public struct RawLocationFix: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitudeMeters: Double?
    public var timestampMillis: Int64
    public var horizontalAccuracy: Double
    public var speed: Double
    public var speedAccuracy: Double

    public init(
        latitude: Double,
        longitude: Double,
        altitudeMeters: Double? = nil,
        timestampMillis: Int64,
        horizontalAccuracy: Double,
        speed: Double,
        speedAccuracy: Double
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.timestampMillis = timestampMillis
        self.horizontalAccuracy = horizontalAccuracy
        self.speed = speed
        self.speedAccuracy = speedAccuracy
    }

    /// `nil` si la position elle-même est invalide. Une vitesse invalide devient
    /// absente, jamais nulle : 0 signifierait « à l'arrêt » (LE-06).
    public var sample: LocationSample? {
        guard horizontalAccuracy >= 0, horizontalAccuracy.isFinite,
              isValidCoordinate(latitude: latitude, longitude: longitude)
        else { return nil }
        let hasSpeed = speed >= 0 && speed.isFinite && speedAccuracy >= 0
        return LocationSample(
            point: GeoPoint(
                latitude: latitude,
                longitude: longitude,
                altitudeMeters: altitudeMeters,
                timestampMillis: timestampMillis
            ),
            accuracyMeters: horizontalAccuracy,
            speedMetersPerSecond: hasSpeed ? speed : nil
        )
    }
}

/// Contrôle d'admission : décide si une position peut atteindre le filtre.
///
/// Core Location, contrairement au `GPS_PROVIDER` d'Android, rejoue sa dernière
/// position en cache au démarrage, mêle des positions Wi-Fi ou cellulaires peu
/// précises et peut livrer un lot après une suspension. Le filtre porté d'Android ne
/// se protège d'aucun de ces cas ; les contrats, eux, les interdisent.
public struct SampleAdmission: Sendable {
    public enum Decision: Equatable, Sendable {
        case admitted(LocationSample, reset: ReferenceResetReason?)
        case duplicate(LocationSample)
        case refused(AdmissionRefusal)
    }

    private let policy: AcquisitionPolicy
    private var lastAdmitted: LocationSample?
    /// Tolérance de lecture de l'horloge murale lors de la détection d'un recul.
    private let clockToleranceMillis: Int64 = 1_000

    public init(policy: AcquisitionPolicy = AcquisitionPolicy()) {
        self.policy = policy
    }

    public mutating func evaluate(_ fix: RawLocationFix, wallMillis: Int64) -> Decision {
        guard let sample = fix.sample else { return .refused(.invalidCoordinates) }
        guard abs(wallMillis - fix.timestampMillis) <= policy.maxLocationAgeMillis else {
            return .refused(.staleLocation)
        }
        if sample == lastAdmitted { return .duplicate(sample) }
        guard fix.horizontalAccuracy <= policy.maxAccuracyDegradedMeters else {
            return .refused(.accuracyTooPoor)
        }
        var reset: ReferenceResetReason?
        if let last = lastAdmitted?.point.timestampMillis {
            if fix.timestampMillis <= last {
                // Un dernier échantillon daté du futur trahit un recul de l'horloge
                // murale ; sans ce cas, le compteur resterait figé jusqu'au rattrapage.
                guard last > wallMillis + clockToleranceMillis else {
                    return .refused(.nonMonotonicTimestamp)
                }
                reset = .clockChange
            } else if fix.timestampMillis - last > policy.discontinuityGapMillis {
                reset = .timeGap
            }
        }
        lastAdmitted = sample
        return .admitted(sample, reset: reset)
    }
}
