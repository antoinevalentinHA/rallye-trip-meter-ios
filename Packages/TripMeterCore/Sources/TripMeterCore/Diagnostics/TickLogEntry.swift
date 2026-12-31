// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Une ligne d'observabilité par tick (contrat JSONL v0.1, schéma 1).
public struct TickLogEntry: Equatable, Sendable {
    public var tickElapsedMillis: Int64
    public var sampleTimestampMillis: Int64?
    public var sampleIsNew: Bool?
    public var latitude: Double?
    public var longitude: Double?
    public var accuracyMeters: Double?
    public var speedMetersPerSecond: Double?
    public var gpsStatus: GpsStatus
    public var sessionState: SessionState
    public var previousTimestampMillis: Int64?
    public var segmentMeters: Double?
    public var verdict: SampleVerdict
    public var floorMeters: Double?
    public var impliedSpeedKmh: Double?
    public var deltaTotalMeters: Double
    public var totalMeters: Double

    public init(
        tickElapsedMillis: Int64,
        sampleTimestampMillis: Int64? = nil,
        sampleIsNew: Bool? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        accuracyMeters: Double? = nil,
        speedMetersPerSecond: Double? = nil,
        gpsStatus: GpsStatus,
        sessionState: SessionState,
        previousTimestampMillis: Int64? = nil,
        segmentMeters: Double? = nil,
        verdict: SampleVerdict,
        floorMeters: Double? = nil,
        impliedSpeedKmh: Double? = nil,
        deltaTotalMeters: Double,
        totalMeters: Double
    ) {
        self.tickElapsedMillis = tickElapsedMillis
        self.sampleTimestampMillis = sampleTimestampMillis
        self.sampleIsNew = sampleIsNew
        self.latitude = latitude
        self.longitude = longitude
        self.accuracyMeters = accuracyMeters
        self.speedMetersPerSecond = speedMetersPerSecond
        self.gpsStatus = gpsStatus
        self.sessionState = sessionState
        self.previousTimestampMillis = previousTimestampMillis
        self.segmentMeters = segmentMeters
        self.verdict = verdict
        self.floorMeters = floorMeters
        self.impliedSpeedKmh = impliedSpeedKmh
        self.deltaTotalMeters = deltaTotalMeters
        self.totalMeters = totalMeters
    }
}

/// Observations propres à iOS, émises en clés additionnelles tolérées par le schéma 1
/// (contrat JSONL, règle C2) : toujours présentes, `null` quand sans objet.
public struct TickLogAnnotations: Equatable, Sendable {
    /// Sort de la position reçue ; `nil` pour un tick sans position.
    public var admission: AdmissionOutcome?
    /// Motif de la dernière rupture de référence appliquée avant ce tick.
    public var referenceReset: ReferenceResetReason?
    /// Heure de l'iPhone à la réception, moins la date de la position.
    public var ageMillis: Int64?
    /// Position reçue mais non mesurée. Les champs communs restent alors `null` : une
    /// trace GPX ne doit contenir que ce qui a servi à la mesure.
    public var unmeasured: RawLocationFix?

    public init(
        admission: AdmissionOutcome? = nil,
        referenceReset: ReferenceResetReason? = nil,
        ageMillis: Int64? = nil,
        unmeasured: RawLocationFix? = nil
    ) {
        self.admission = admission
        self.referenceReset = referenceReset
        self.ageMillis = ageMillis
        self.unmeasured = unmeasured
    }
}

public struct TickLogMeta: Equatable, Sendable {
    /// Commit de build ou identifiant de version équivalent.
    public var commitHash: String
    public var device: String
    public var startedAtMillis: Int64

    public init(commitHash: String, device: String, startedAtMillis: Int64) {
        self.commitHash = commitHash
        self.device = device
        self.startedAtMillis = startedAtMillis
    }
}
