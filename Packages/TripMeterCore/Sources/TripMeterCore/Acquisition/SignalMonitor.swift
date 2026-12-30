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
    /// Les positions reçues sont refusées : aucune distance n'est mesurée.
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
    /// Vitesses des dernières positions mesurées, la plus récente à la fin.
    private var recentSpeeds: [Double?] = []

    init(policy: AcquisitionPolicy) {
        self.policy = policy
    }

    mutating func start() {
        guard !isAcquiring else { return }
        self = SignalMonitor(policy: policy)
        isAcquiring = true
    }

    mutating func stop() { self = SignalMonitor(policy: policy) }

    mutating func didAdmit(_ sample: LocationSample, isMeasured: Bool, atMillis now: Int64) {
        admitted = Reception(
            atMillis: now,
            accuracyMeters: sample.accuracyMeters,
            speedMetersPerSecond: sample.speedMetersPerSecond
        )
        if isMeasured { recentSpeeds = (recentSpeeds + [sample.speedMetersPerSecond]).suffix(policy.speedReviewWindow) }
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
        recentSpeeds = []
        return true
    }

    func signal(atMillis now: Int64) -> GpsSignal {
        guard isAcquiring else { return .unknown }
        // Une position refusée isolée, entre deux bonnes, n'interrompt pas la mesure.
        if let refused, !isLost(refused, now), !isRecent(admitted, now) {
            return .invalid(accuracyMeters: refused.accuracyMeters)
        }
        guard let admitted else { return .searching }
        guard !isLost(admitted, now) else { return .lost }
        let accuracy = admitted.accuracyMeters ?? .infinity
        return accuracy <= policy.maxAccuracyOkMeters && !lacksSpeed
            ? .ok(accuracyMeters: accuracy)
            : .degraded(accuracyMeters: accuracy)
    }

    private var lacksSpeed: Bool {
        recentSpeeds.filter { $0 == nil }.count > policy.maxSpeedlessSamples
    }

    /// Vrai quand la vitesse reçue ne permet pas au filtre de distinguer un arrêt d'un
    /// déplacement lent : la distance peut être sous-comptée ou, à l'arrêt, inventée.
    var isDistanceUncertain: Bool {
        lacksSpeed || recentSpeeds.filter {
            $0.map(policy.ambiguousSpeedMetersPerSecond.contains) ?? false
        }.count > policy.maxAmbiguousSamples
    }

    /// Vitesse présentable : absente si périmée, nulle sous le plancher stationnaire.
    func speedMetersPerSecond(atMillis now: Int64) -> Double? {
        guard isRecent(admitted, now), let speed = admitted?.speedMetersPerSecond
        else { return nil }
        return speed < policy.stationarySpeedMetersPerSecond ? 0.0 : speed
    }

    /// Distance sans doute parcourue depuis la dernière position exploitable, à la
    /// dernière vitesse connue. Infinie si elle est inconnue, nulle tant qu'elle est récente.
    func unseenDistanceMeters(since start: Int64, atMillis now: Int64) -> Double {
        let silence = now - max(start, admitted?.atMillis ?? start)
        guard silence > policy.speedTimeoutMillis else { return 0.0 }
        return Double(silence) / 1_000 * (admitted?.speedMetersPerSecond ?? .infinity)
    }

    /// Âge de la dernière réception, admise ou non.
    func millisSinceReception(atMillis now: Int64) -> Int64? {
        [admitted, refused].compactMap { $0?.atMillis }.max().map { now - $0 }
    }

    private func isRecent(_ reception: Reception?, _ now: Int64) -> Bool {
        reception.map { now - $0.atMillis <= policy.speedTimeoutMillis } ?? false
    }

    private func isLost(_ reception: Reception, _ now: Int64) -> Bool {
        now - reception.atMillis > policy.gpsLostAfterMillis
    }
}
