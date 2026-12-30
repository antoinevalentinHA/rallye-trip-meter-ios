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
    public struct Decision: Equatable, Sendable {
        public var outcome: AdmissionOutcome
        /// Présent pour toute position exploitable : mesurée, intercalée ou relue.
        public var sample: LocationSample?
        public var reset: ReferenceResetReason?

        init(_ outcome: AdmissionOutcome, sample: LocationSample? = nil, reset: ReferenceResetReason? = nil) {
            self.outcome = outcome
            self.sample = sample
            self.reset = reset
        }
    }

    private let policy: AcquisitionPolicy
    private var sourceClock = SourceClock()
    private var lastAdmitted: LocationSample?
    private var lastMeasuredMillis: Int64?
    /// Début de la phase active en cours, sur l'horloge monotone.
    private var measuringSinceMillis = Int64.min
    /// Tolérance de lecture de l'horloge murale lors de la détection d'un recul.
    private let clockToleranceMillis: Int64 = 1_000

    public init(policy: AcquisitionPolicy = AcquisitionPolicy()) {
        self.policy = policy
    }

    /// Départ ou reprise : une position datée d'avant ne doit pas servir de référence,
    /// sinon le trajet qui précède serait compté (TC-15, I-10).
    public mutating func beginMeasuring(atMonotonicMillis now: Int64) {
        measuringSinceMillis = now
        lastMeasuredMillis = nil
    }

    public mutating func evaluate(
        _ fix: RawLocationFix, wallMillis: Int64, monotonicMillis: Int64
    ) -> Decision {
        guard let sample = fix.sample else { return Decision(.invalidCoordinates) }
        let sourceNow = sourceClock.now(
            for: fix.timestampMillis, wallMillis: wallMillis, monotonicMillis: monotonicMillis,
            maxAgeMillis: policy.maxLocationAgeMillis
        )
        guard let sourceNow, sourceNow - fix.timestampMillis <= elapsedMeasuring(monotonicMillis) else {
            return Decision(.staleLocation)
        }
        if sample == lastAdmitted { return Decision(.duplicate, sample: sample) }
        guard fix.horizontalAccuracy <= policy.maxAccuracyDegradedMeters else {
            return Decision(.accuracyTooPoor)
        }
        var reset: ReferenceResetReason?
        if let last = lastAdmitted?.point.timestampMillis {
            if fix.timestampMillis <= last {
                // Un dernier échantillon daté du futur trahit un recul de l'horloge
                // murale ; sans ce cas, le compteur resterait figé jusqu'au rattrapage.
                guard last > sourceNow + clockToleranceMillis else {
                    return Decision(.nonMonotonicTimestamp)
                }
                reset = .clockChange
            } else if fix.timestampMillis - last > policy.discontinuityGapMillis {
                reset = .timeGap
            }
        }
        lastAdmitted = sample
        if reset == nil, let lastMeasuredMillis,
           fix.timestampMillis - lastMeasuredMillis < policy.samplingIntervalMillis {
            return Decision(.betweenSamples, sample: sample)
        }
        lastMeasuredMillis = fix.timestampMillis
        return Decision(.measured, sample: sample, reset: reset)
    }

    private func elapsedMeasuring(_ monotonicMillis: Int64) -> Int64 {
        measuringSinceMillis == .min ? .max : monotonicMillis - measuringSinceMillis
    }
}

/// Heure de la source de positions, déduite de celle de l'iPhone.
///
/// Un équipage règle parfois son iPhone sur l'heure officielle du rallye. Si les
/// positions restent datées à l'heure GPS, toutes paraîtraient périmées. Un flux régulier
/// dont les dates avancent au rythme de l'horloge monotone est vivant : son décalage est
/// alors appris. Une position en cache (date fixe) ou un lot en retard (dates livrées
/// d'un coup) ne remplissent jamais cette condition.
private struct SourceClock: Sendable {
    private struct Observation {
        var timestampMillis: Int64
        var monotonicMillis: Int64
    }

    private static let learningMillis: Int64 = 3_000
    private static let steadinessMillis: Int64 = 500
    private static let maxSpacingMillis: Int64 = 5_000

    private var offsetMillis: Int64 = 0
    /// Première et dernière positions du flux régulier en cours d'observation.
    private var flow: (first: Observation, last: Observation)?

    /// - Returns: `nil` si la position est périmée, ou datée du futur.
    mutating func now(
        for timestamp: Int64, wallMillis: Int64, monotonicMillis: Int64, maxAgeMillis: Int64
    ) -> Int64? {
        // Une date négative ou nulle n'a pas de sens, et ferait déborder les calculs.
        guard timestamp > 0 else { return nil }
        if abs(wallMillis + offsetMillis - timestamp) <= maxAgeMillis {
            flow = nil
            return wallMillis + offsetMillis
        }
        let seen = Observation(timestampMillis: timestamp, monotonicMillis: monotonicMillis)
        guard let flow, continues(flow, with: seen) else {
            flow = (seen, seen)
            return nil
        }
        guard monotonicMillis - flow.first.monotonicMillis >= Self.learningMillis else {
            self.flow = (flow.first, seen)
            return nil
        }
        offsetMillis = timestamp - wallMillis
        self.flow = nil
        return timestamp
    }

    private func continues(_ flow: (first: Observation, last: Observation), with seen: Observation) -> Bool {
        let advance = seen.timestampMillis - flow.first.timestampMillis
        let elapsed = seen.monotonicMillis - flow.first.monotonicMillis
        return seen.timestampMillis > flow.last.timestampMillis
            && seen.monotonicMillis - flow.last.monotonicMillis <= Self.maxSpacingMillis
            && abs(advance - elapsed) <= Self.steadinessMillis
    }
}
