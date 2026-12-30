// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Applique un échantillon (ou son absence) à l'état métier.
///
/// Portage de `TripRuntime.applyLocationEngineSample` : recopie des grandeurs GPS,
/// verdicts de niveau runtime (`IGNORED_NO_SAMPLE`, `IGNORED_DUPLICATE`), sinon
/// délégation au filtre. C'est la fonction comparée tick à tick avec Android.
public struct MeasurementPipeline: Sendable {
    public let filter: GpsAccumulationFilter

    public init(filter: GpsAccumulationFilter = GpsAccumulationFilter()) {
        self.filter = filter
    }

    public struct Outcome: Equatable, Sendable {
        public var state: TripState
        public var filterState: FilterState
        public var verdict: SampleVerdict
        /// Ancre avant application (champ `prev_ts_ms` du JSONL).
        public var previousAnchor: LocationSample?
        public var sampleIsNew: Bool?
        public var deltaTotalMeters: Double
    }

    public func process(
        sample: LocationSample?,
        gpsStatus: GpsStatus,
        state: TripState,
        filterState: FilterState
    ) -> Outcome {
        var state = state
        state.gpsStatus = gpsStatus
        state.accuracyMeters = sample?.accuracyMeters
        state.speedMetersPerSecond = sample?.speedMetersPerSecond

        guard let sample else {
            return Outcome(
                state: state, filterState: filterState, verdict: .ignoredNoSample,
                previousAnchor: filterState.anchor, sampleIsNew: nil, deltaTotalMeters: 0.0
            )
        }
        if sample == filterState.anchor {
            return Outcome(
                state: state, filterState: filterState, verdict: .ignoredDuplicate,
                previousAnchor: filterState.anchor, sampleIsNew: false, deltaTotalMeters: 0.0
            )
        }
        let result = filter.apply(to: state, filterState: filterState, sample: sample)
        return Outcome(
            state: result.state,
            filterState: result.nextState,
            verdict: result.verdict,
            previousAnchor: filterState.anchor,
            sampleIsNew: true,
            deltaTotalMeters: result.state.totalDistanceMeters - state.totalDistanceMeters
        )
    }
}
