// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Qualité du signal présentée à l'utilisateur (contrat DistanceEngine §6).
public enum GpsSignal: Equatable, Sendable {
    /// Acquisition arrêtée.
    case unknown
    /// Aucune position exploitable depuis le début de l'acquisition.
    case searching
    case ok(accuracyMeters: Double)
    case degraded(accuracyMeters: Double)
    /// La dernière position reçue a été refusée : aucune distance n'est mesurée.
    case invalid(accuracyMeters: Double?)
    /// Plus de position exploitable depuis `gpsLostAfterMillis`.
    case lost

    var loggedStatus: GpsStatus {
        switch self {
        case .unknown: .unavailable
        case .ok, .degraded: .fixed
        case .searching, .invalid, .lost: .searching
        }
    }
}

/// Suivi actif de la réception (contrat LocationEngine §7) : un GPS muet n'émet
/// aucun événement, sa perte se constate donc sur une horloge monotone.
struct SignalMonitor {
    private struct Reception {
        var atMillis: Int64
        var accuracyMeters: Double?
        var speedMetersPerSecond: Double?
    }

    private let policy: AcquisitionPolicy
    private var isAcquiring = false
    private var admitted: Reception?
    private var refused: Reception?
    private var hasReportedLoss = false

    init(policy: AcquisitionPolicy) {
        self.policy = policy
    }

    mutating func start() {
        guard !isAcquiring else { return }
        self = SignalMonitor(policy: policy)
        isAcquiring = true
    }

    mutating func stop() { self = SignalMonitor(policy: policy) }

    mutating func didAdmit(_ sample: LocationSample, atMillis now: Int64) {
        admitted = Reception(
            atMillis: now,
            accuracyMeters: sample.accuracyMeters,
            speedMetersPerSecond: sample.speedMetersPerSecond
        )
        refused = nil
        hasReportedLoss = false
    }

    mutating func didRefuse(accuracyMeters: Double?, atMillis now: Int64) {
        refused = Reception(atMillis: now, accuracyMeters: accuracyMeters)
    }

    /// Vrai une seule fois par perte.
    mutating func pollLoss(atMillis now: Int64) -> Bool {
        guard !hasReportedLoss, let admitted, isLost(admitted, now) else { return false }
        hasReportedLoss = true
        return true
    }

    func signal(atMillis now: Int64) -> GpsSignal {
        guard isAcquiring else { return .unknown }
        if let refused, !isLost(refused, now) {
            return .invalid(accuracyMeters: refused.accuracyMeters)
        }
        guard let admitted else { return .searching }
        guard !isLost(admitted, now) else { return .lost }
        let accuracy = admitted.accuracyMeters ?? .infinity
        return accuracy <= policy.maxAccuracyOkMeters
            ? .ok(accuracyMeters: accuracy)
            : .degraded(accuracyMeters: accuracy)
    }

    /// Vitesse présentable : absente si périmée, nulle sous le plancher stationnaire.
    func speedMetersPerSecond(atMillis now: Int64) -> Double? {
        guard let admitted, now - admitted.atMillis <= policy.speedTimeoutMillis,
              let speed = admitted.speedMetersPerSecond
        else { return nil }
        return speed < policy.stationarySpeedMetersPerSecond ? 0.0 : speed
    }

    /// Âge de la dernière réception, admise ou non.
    func millisSinceReception(atMillis now: Int64) -> Int64? {
        [admitted, refused].compactMap { $0?.atMillis }.max().map { now - $0 }
    }

    private func isLost(_ reception: Reception, _ now: Int64) -> Bool {
        now - reception.atMillis > policy.gpsLostAfterMillis
    }
}
