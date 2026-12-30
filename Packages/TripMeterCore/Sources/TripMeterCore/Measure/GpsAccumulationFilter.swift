// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Filtre d'accumulation GPS : point de décision unique de la distance brute.
///
/// Portage de `DistanceTripProgressEngine.kt` (contrat GpsAccumulationFilter v0.1).
/// Fonction pure : mêmes entrées, mêmes sorties. Il ignore la calibration (I-SEP),
/// l'acquisition, la persistance et l'affichage.
///
/// Seul écart volontaire avec le Kotlin : une distance ou une vitesse implicite non
/// finie est rejetée au lieu d'être créditée (registre des divergences, D-01).
public struct GpsAccumulationFilter: Sendable {
    public let tuning: FilterTuning

    public init(tuning: FilterTuning = FilterTuning()) {
        self.tuning = tuning
    }

    public func apply(
        to tripState: TripState,
        filterState: FilterState,
        sample: LocationSample
    ) -> FilterResult {
        guard let anchor = filterState.anchor, tripState.sessionState == .running else {
            let pair = applyPair(to: tripState, previous: filterState.anchor, current: sample, moving: false)
            var next = filterState
            next.anchor = sample
            next.stationaryCenter = filterState.stationaryCenter ?? sample
            return FilterResult(state: pair.state, verdict: pair.verdict, nextState: next)
        }
        switch filterState.machineState {
        case .stationary:
            return applyWhileStationary(tripState, filterState, sample)
        case .moving:
            return applyWhileMoving(tripState, filterState, anchor, sample)
        }
    }

    // MARK: - Machine STATIONARY / MOVING

    private func applyWhileStationary(
        _ tripState: TripState,
        _ filterState: FilterState,
        _ sample: LocationSample
    ) -> FilterResult {
        let center = filterState.stationaryCenter ?? sample
        let displacement = Haversine.distanceMeters(from: center.point, to: sample.point)

        guard displacement > tuning.movementTriggerMeters else {
            return gated(tripState, center, movingStreak: 0, stationaryStreak: filterState.stationaryStreak)
        }
        let movingStreak = filterState.movingStreak + 1
        guard movingStreak >= tuning.detectionHysteresisSamples else {
            return gated(tripState, center, movingStreak: movingStreak, stationaryStreak: 0)
        }
        // Départ confirmé : le segment est crédité depuis le centre (I-CRÉDIT-DÉPART).
        let pair = applyPair(to: tripState, previous: center, current: sample, moving: false)
        return FilterResult(
            state: pair.state,
            verdict: pair.verdict,
            nextState: FilterState(anchor: sample, machineState: .moving, stationaryCenter: sample)
        )
    }

    /// Échantillon retenu à l'arrêt : aucun crédit, ancre gelée au centre (I-GEL-ARRÊT).
    private func gated(
        _ tripState: TripState,
        _ center: LocationSample,
        movingStreak: Int,
        stationaryStreak: Int
    ) -> FilterResult {
        FilterResult(
            state: tripState,
            verdict: .rejectedStationary,
            nextState: FilterState(
                anchor: center,
                machineState: .stationary,
                stationaryCenter: center,
                movingStreak: movingStreak,
                stationaryStreak: stationaryStreak
            )
        )
    }

    private func applyWhileMoving(
        _ tripState: TripState,
        _ filterState: FilterState,
        _ anchor: LocationSample,
        _ sample: LocationSample
    ) -> FilterResult {
        let pair = applyPair(to: tripState, previous: anchor, current: sample, moving: true)
        let previousPoint = filterState.stationaryCenter ?? anchor
        let step = Haversine.distanceMeters(from: previousPoint.point, to: sample.point)
        let stationaryStreak = step < tuning.stillnessRadiusMeters ? filterState.stationaryStreak + 1 : 0
        let isStill = stationaryStreak >= tuning.detectionHysteresisSamples

        // L'ancre avance même sur rejet (I-AVANCE-MOUV).
        return FilterResult(
            state: pair.state,
            verdict: pair.verdict,
            nextState: FilterState(
                anchor: sample,
                machineState: isStill ? .stationary : .moving,
                stationaryCenter: sample,
                movingStreak: 0,
                stationaryStreak: isStill ? 0 : stationaryStreak
            )
        )
    }

    // MARK: - Garde de cohérence par paire (contrat §6, ordre normatif)

    private func applyPair(
        to state: TripState,
        previous: LocationSample?,
        current: LocationSample,
        moving: Bool
    ) -> (state: TripState, verdict: SampleVerdict) {
        guard let previous else { return (state, .ignoredNoAnchor) }
        guard state.sessionState == .running else { return (state, .ignoredNotRunning) }

        if let speed = current.speedMetersPerSecond, speed < tuning.stationarySpeedMetersPerSecond {
            return (state, .rejectedStationary)
        }
        let distance = Haversine.distanceMeters(from: previous.point, to: current.point)
        if distance < movementFloor(previous, current, moving: moving) {
            return (state, .rejectedNoise)
        }
        if isImplausibleJump(previous, current, distance: distance) {
            return (state, .rejectedImplausibleJump)
        }
        var next = state
        next.totalDistanceMeters += distance
        next.partialDistanceMeters += distance
        return (next, .acceptedSegment)
    }

    private func movementFloor(
        _ previous: LocationSample,
        _ current: LocationSample,
        moving: Bool
    ) -> Double {
        if current.speedMetersPerSecond != nil {
            return moving ? tuning.movingNoiseFloorMeters : tuning.noiseFloorMeters
        }
        let worstAccuracy = max(previous.accuracyMeters ?? 0.0, current.accuracyMeters ?? 0.0)
        return max(tuning.noiseFloorMeters, worstAccuracy * tuning.accuracyFloorFactor)
    }

    private func isImplausibleJump(
        _ previous: LocationSample,
        _ current: LocationSample,
        distance: Double
    ) -> Bool {
        guard distance.isFinite else { return true } // D-01
        guard let previousMillis = previous.point.timestampMillis,
              let currentMillis = current.point.timestampMillis
        else { return false }
        let elapsedMillis = currentMillis &- previousMillis
        guard elapsedMillis > 0 else { return true }
        let elapsedSeconds = Double(elapsedMillis) / 1000.0
        let impliedKmh = distance / elapsedSeconds * 3.6
        return impliedKmh > tuning.maxPlausibleSpeedKmh
    }
}
