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
        /// Temps écoulé depuis la date de la position, autant que l'heure permette de le savoir.
        public var ageMillis: Int64

        init(
            _ outcome: AdmissionOutcome, sample: LocationSample? = nil, reset: ReferenceResetReason? = nil,
            ageMillis: Int64 = 0
        ) {
            self.outcome = outcome
            self.sample = sample
            self.reset = reset
            self.ageMillis = ageMillis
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

    /// Départ, reprise ou nouveau parcours : une position datée d'avant ne doit pas servir
    /// de référence, sinon le trajet qui précède serait compté (TC-15, I-10).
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
        guard let sourceNow, wasMeasuring(at: fix.timestampMillis, sourceNow, monotonicMillis) else {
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
        // Une estimation plus juste de l'heure peut révéler que la référence datait
        // d'avant START ou REPRISE : rien de ce qui la suit n'a été perdu.
        if let lastMeasuredMillis, !wasMeasuring(at: lastMeasuredMillis, sourceNow, monotonicMillis) {
            reset = .staleReference
        }
        lastAdmitted = sample
        if reset == nil, let lastMeasuredMillis,
           fix.timestampMillis - lastMeasuredMillis < policy.samplingIntervalMillis {
            return Decision(.betweenSamples, sample: sample)
        }
        lastMeasuredMillis = fix.timestampMillis
        return Decision(
            .measured, sample: sample, reset: reset, ageMillis: max(0, sourceNow - fix.timestampMillis)
        )
    }

    /// Vrai si la mesure était en cours à cette date, compte tenu du doute sur l'heure.
    private func wasMeasuring(at date: Int64, _ sourceNow: Int64, _ monotonicMillis: Int64) -> Bool {
        guard measuringSinceMillis != .min else { return true }
        return sourceNow - date + sourceClock.uncertaintyMillis <= monotonicMillis - measuringSinceMillis
    }
}

/// Heure de la source de positions, déduite de celle de l'iPhone (contrat A-5).
///
/// Un équipage règle parfois son iPhone sur l'heure officielle du rallye. Si les
/// positions restent datées à l'heure GPS, elles paraîtraient périmées, ou venues du
/// futur. L'écart se lit sur la position livrée le plus vite : aucune ne précède sa date.
/// Mais cette position a pu mettre jusqu'à `slowDeliveryMillis` à arriver, et rien ne le
/// dit : dans le doute, une position est jugée plus ancienne qu'elle ne paraît. L'erreur
/// inverse compterait de la distance roulée en pause.
private struct SourceClock: Sendable {
    /// Positions observées depuis un instant donné.
    private struct Observation {
        var firstApparentOffset: Int64
        var fastestOffset: Int64
        var sinceMillis: Int64
        var lastAtMillis: Int64

        init(_ apparentOffset: Int64, atMillis now: Int64) {
            (firstApparentOffset, fastestOffset) = (apparentOffset, apparentOffset)
            (sinceMillis, lastAtMillis) = (now, now)
        }

        mutating func add(_ apparentOffset: Int64, atMillis now: Int64) {
            fastestOffset = max(fastestOffset, apparentOffset)
            lastAtMillis = now
        }

        var durationMillis: Int64 { lastAtMillis - sinceMillis }
    }

    private static let refreshMillis: Int64 = 5_000
    private static let slowDeliveryMillis: Int64 = 2_000
    /// Écart ordinaire d'un iPhone réglé automatiquement.
    private static let trustedOffsetMillis: Int64 = 200
    private static let learningMillis: Int64 = 3_000
    private static let steadinessMillis: Int64 = 1_500
    private static let maxSpacingMillis: Int64 = 5_000

    /// Heure de la source moins heure de l'iPhone.
    private var offsetMillis: Int64 = 0
    /// Positions récentes d'âge plausible : elles affinent l'écart.
    private var plausible: Observation?
    /// Positions d'âge invraisemblable : un flux régulier est vivant malgré ses dates.
    /// Une position en cache (date fixe) ou un lot en retard (dates livrées d'un coup)
    /// ne sont jamais réguliers.
    private var implausible: Observation?

    /// - Returns: `nil` si la position est périmée, ou datée du futur.
    mutating func now(
        for timestamp: Int64, wallMillis: Int64, monotonicMillis now: Int64, maxAgeMillis: Int64
    ) -> Int64? {
        // Une date négative ou nulle n'a pas de sens, et ferait déborder les calculs.
        guard timestamp > 0 else { return nil }
        let apparentOffset = timestamp - wallMillis
        if abs(timestamp - (wallMillis + offsetMillis)) <= maxAgeMillis {
            implausible = nil
            refine(with: apparentOffset, atMillis: now)
        } else if !learn(from: apparentOffset, atMillis: now) {
            return nil
        }
        return wallMillis + offsetMillis
    }

    /// De combien une position peut être plus ancienne que l'écart retenu ne le dit.
    var uncertaintyMillis: Int64 {
        abs(offsetMillis) <= Self.trustedOffsetMillis ? 0 : Self.slowDeliveryMillis
    }

    private mutating func refine(with apparentOffset: Int64, atMillis now: Int64) {
        plausible?.add(apparentOffset, atMillis: now)
        let observation = plausible ?? Observation(apparentOffset, atMillis: now)
        plausible = observation
        offsetMillis = max(offsetMillis, apparentOffset)
        if observation.durationMillis >= Self.refreshMillis {
            if offsetMillis - observation.fastestOffset > Self.slowDeliveryMillis {
                offsetMillis = observation.fastestOffset
            }
            plausible = Observation(apparentOffset, atMillis: now)
        }
    }

    /// Vrai quand le flux est reconnu vivant.
    private mutating func learn(from apparentOffset: Int64, atMillis now: Int64) -> Bool {
        guard var flow = implausible, now - flow.lastAtMillis <= Self.maxSpacingMillis,
              abs(apparentOffset - flow.firstApparentOffset) <= Self.steadinessMillis
        else {
            implausible = Observation(apparentOffset, atMillis: now)
            return false
        }
        flow.add(apparentOffset, atMillis: now)
        implausible = flow
        guard flow.durationMillis >= Self.learningMillis else { return false }
        offsetMillis = flow.fastestOffset
        (plausible, implausible) = (nil, nil)
        return true
    }
}
