// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Testing
@testable import TripMeterCore

/// Contrat GpsAccumulationFilter v0.1 §3 à §8. Le comportement chiffré est, lui,
/// comparé au moteur Android d'origine par `ConformanceTests`.
struct FilterContractTests {
    let filter = GpsAccumulationFilter()
    let running = TripState(sessionState: .running)

    /// Machine établie en mouvement, ancrée au point de base.
    func moving(anchor: LocationSample = sample()) -> FilterState {
        FilterState(anchor: anchor, machineState: .moving, stationaryCenter: anchor)
    }

    @Test("I-TUNING-FIGÉ : les seuils sont ceux du contrat §8")
    func defaultTuning() {
        let tuning = FilterTuning()
        #expect(tuning.noiseFloorMeters == 2.0)
        #expect(tuning.movingNoiseFloorMeters == 1.4)
        #expect(tuning.accuracyFloorFactor == 1.0)
        #expect(tuning.stationarySpeedMetersPerSecond == 0.5)
        #expect(tuning.maxPlausibleSpeedKmh == 200.0)
        #expect(tuning.movementTriggerMeters == 15.0)
        #expect(tuning.stillnessRadiusMeters == 1.0)
        #expect(tuning.detectionHysteresisSamples == 8)
    }

    @Test("I-DÉMARRAGE, DE-03, DE-04 : la première position ne sert que de référence")
    func firstSampleIsOnlyAReference() {
        let first = sample(north: 3)
        let result = filter.apply(to: running, filterState: FilterState(), sample: first)
        #expect(result.verdict == .ignoredNoAnchor)
        #expect(result.state == running)
        #expect(result.nextState.machineState == .stationary)
        #expect(result.nextState.anchor == first)
        #expect(result.nextState.stationaryCenter == first)
    }

    @Test("I-GEL-ARRÊT : une dérive sous le seuil n'accumule rien et ne déplace pas l'ancre")
    func stationaryDriftIsFrozen() {
        var state = running
        var memory = filter.apply(to: state, filterState: FilterState(), sample: sample()).nextState
        for second in 1...200 {
            let drift = Double(second % 15) // jamais plus de 14 m
            let result = filter.apply(to: state, filterState: memory, sample: sample(north: drift, second: Double(second)))
            #expect(result.verdict == .rejectedStationary)
            state = result.state
            memory = result.nextState
        }
        #expect(state.totalDistanceMeters == 0)
        #expect(memory.anchor == sample())
    }

    @Test("I-CRÉDIT-DÉPART : au huitième point hors du rayon, tout le trajet depuis le centre est crédité")
    func departureIsCreditedFromCenter() {
        var state = running
        var memory = filter.apply(to: state, filterState: FilterState(), sample: sample()).nextState
        for second in 1...8 {
            let result = filter.apply(to: state, filterState: memory, sample: sample(north: 10 + 10 * Double(second), second: Double(second)))
            #expect(result.verdict == (second < 8 ? .rejectedStationary : .acceptedSegment))
            #expect(result.nextState.machineState == (second < 8 ? .stationary : .moving))
            state = result.state
            memory = result.nextState
        }
        #expect(abs(state.totalDistanceMeters - 90) < 1e-6)
        #expect(state.partialDistanceMeters == state.totalDistanceMeters)
    }

    @Test("Un seul retour dans le rayon annule la confirmation de départ")
    func departureNeedsConsecutiveSamples() {
        var memory = filter.apply(to: running, filterState: FilterState(), sample: sample()).nextState
        for second in 1...40 {
            let north = second % 8 == 0 ? 0.0 : 20.0
            let result = filter.apply(to: running, filterState: memory, sample: sample(north: north, second: Double(second)))
            #expect(result.nextState.machineState == .stationary)
            #expect(result.state.totalDistanceMeters == 0)
            memory = result.nextState
        }
    }

    @Test("I-AVANCE-MOUV : en mouvement, l'ancre avance même sur rejet", arguments: [
        (sample(north: 1, second: 1), SampleVerdict.rejectedNoise),
        (sample(north: 20, second: 1, speed: 0.4), .rejectedStationary),
        (sample(north: 500, second: 1), .rejectedImplausibleJump),
        (sample(north: 20, second: 1), .acceptedSegment),
    ])
    func movingAnchorAlwaysAdvances(next: LocationSample, verdict: SampleVerdict) {
        let result = filter.apply(to: running, filterState: moving(), sample: next)
        #expect(result.verdict == verdict)
        #expect(result.nextState.anchor == next)
        #expect((result.state.totalDistanceMeters > 0) == (verdict == .acceptedSegment))
    }

    @Test("I-RETOUR-ARRÊT : huit pas de moins d'un mètre ramènent à l'arrêt")
    func sustainedStillnessReturnsToStationary() {
        var memory = moving()
        for second in 1...8 {
            memory = filter.apply(to: running, filterState: memory, sample: sample(second: Double(second), speed: 0)).nextState
            #expect(memory.machineState == (second < 8 ? .moving : .stationary))
            #expect(memory.stationaryStreak == (second < 8 ? second : 0))
        }
    }

    @Test("DE-22 : sous 0,5 m/s aucune distance ; à 0,5 m/s le segment est jugé sur sa longueur")
    func stationarySpeedGate() {
        let slow = filter.apply(to: running, filterState: moving(), sample: sample(north: 20, second: 1, speed: 0.499))
        let limit = filter.apply(to: running, filterState: moving(), sample: sample(north: 20, second: 1, speed: 0.5))
        #expect(slow.verdict == .rejectedStationary)
        #expect(limit.verdict == .acceptedSegment)
    }

    @Test("DE-16 : plancher de bruit de 1,4 m en mouvement, 2 m et précision sans vitesse", arguments: [
        (1.39, 10.0 as Double?, 5.0, SampleVerdict.rejectedNoise),
        (1.41, 10.0, 5.0, .acceptedSegment),
        (4.9, nil, 5.0, .rejectedNoise),
        (5.1, nil, 5.0, .acceptedSegment),
        (1.9, nil, 1.0, .rejectedNoise),
        (2.1, nil, 1.0, .acceptedSegment),
    ])
    func noiseFloor(distance: Double, speed: Double?, accuracy: Double, verdict: SampleVerdict) {
        let anchor = sample(accuracy: accuracy)
        let next = sample(north: distance, second: 1, accuracy: accuracy, speed: speed)
        #expect(filter.apply(to: running, filterState: moving(anchor: anchor), sample: next).verdict == verdict)
    }

    @Test("DE-16 : sans vitesse, la pire des deux précisions fixe le plancher", arguments: [(12.0, 3.0), (3.0, 12.0)])
    func noiseFloorUsesWorstAccuracy(previous: Double, current: Double) {
        let memory = moving(anchor: sample(accuracy: previous))
        for (distance, verdict) in [(11.9, SampleVerdict.rejectedNoise), (12.1, .acceptedSegment)] {
            let next = sample(north: distance, second: 1, accuracy: current, speed: nil)
            #expect(filter.apply(to: running, filterState: memory, sample: next).verdict == verdict)
        }
    }

    @Test("Une relecture de l'ancre est ignorée sans toucher au filtre")
    func duplicateOfAnchor() {
        let outcome = MeasurementPipeline().process(
            sample: sample(), gpsStatus: .fixed, state: running, filterState: moving()
        )
        #expect(outcome.verdict == .ignoredDuplicate)
        #expect(outcome.sampleIsNew == false)
        #expect(outcome.filterState == moving())
    }

    @Test("DE-07, DE-21 : au-delà de 200 km/h implicites le segment est rejeté", arguments: [
        (55.0, 1.0, SampleVerdict.acceptedSegment), // 198 km/h
        (56.0, 1.0, .rejectedImplausibleJump), // 201,6 km/h
        (56.0, 2.0, .acceptedSegment),
        (10.0, 0.0, .rejectedImplausibleJump), // durée nulle
        (10.0, -1.0, .rejectedImplausibleJump), // temps reculant
    ])
    func implausibleJump(distance: Double, seconds: Double, verdict: SampleVerdict) {
        let result = filter.apply(to: running, filterState: moving(), sample: sample(north: distance, second: seconds))
        #expect(result.verdict == verdict)
    }

    @Test("D-01 : une distance non finie n'est jamais créditée")
    func nonFiniteDistanceIsRejected() {
        var broken = sample(second: 1)
        broken.point.latitude = .nan
        let result = filter.apply(to: running, filterState: moving(), sample: broken)
        #expect(result.verdict == .rejectedImplausibleJump)
        #expect(result.state.totalDistanceMeters == 0)
    }

    @Test("DE-08, DE-09, I-10 : hors session active, aucune distance", arguments: [SessionState.stopped, .paused])
    func nothingOutsideRunning(session: SessionState) {
        let idle = TripState(sessionState: session, totalDistanceMeters: 12, partialDistanceMeters: 3)
        let result = filter.apply(to: idle, filterState: moving(), sample: sample(north: 20, second: 1))
        #expect(result.verdict == .ignoredNotRunning)
        #expect(result.state == idle)
    }

    @Test("DE-02 : quelle que soit l'entrée, le total ne décroît jamais et reste fini")
    func totalNeverDecreases() {
        var generator = SeededGenerator(7)
        var state = running
        var memory = FilterState()
        for _ in 0..<20_000 {
            let next = LocationSample(
                point: GeoPoint(
                    latitude: .random(in: -90...90, using: &generator),
                    longitude: .random(in: -180...180, using: &generator),
                    timestampMillis: .random(in: 0...10_000_000_000, using: &generator)
                ),
                accuracyMeters: Bool.random(using: &generator) ? .random(in: 0...100, using: &generator) : nil,
                speedMetersPerSecond: Bool.random(using: &generator) ? .random(in: 0...60, using: &generator) : nil
            )
            let result = filter.apply(to: state, filterState: memory, sample: next)
            #expect(result.state.totalDistanceMeters >= state.totalDistanceMeters)
            #expect(result.state.totalDistanceMeters.isFinite)
            state = result.state
            memory = result.nextState
        }
    }
}

struct HaversineTests {
    /// Références calculées hors du projet par produit vectoriel, R = 6 371 000 m.
    @Test(arguments: [
        (0.0, 0.0, 1.0, 0.0, 111_194.92664455873),
        (0.0, 0.0, 0.0, 180.0, 20_015_086.79602057),
        (48.8566, 2.3522, 44.8378, -0.5792, 499_297.62496354774),
        (0.0, 179.999, 0.0, -179.999, 222.38985329292754),
        (90.0, 0.0, 89.0, 137.0, 111_194.92664455873),
        (45.0, 5.0, 45.0, 5.0, 0.0),
    ])
    func knownDistances(lat1: Double, lon1: Double, lat2: Double, lon2: Double, expected: Double) {
        let from = GeoPoint(latitude: lat1, longitude: lon1)
        let to = GeoPoint(latitude: lat2, longitude: lon2)
        let distance = Haversine.distanceMeters(from: from, to: to)
        #expect(abs(distance - expected) <= max(1e-6, expected * 1e-12))
        #expect(Haversine.distanceMeters(from: to, to: from) == distance)
    }
}
