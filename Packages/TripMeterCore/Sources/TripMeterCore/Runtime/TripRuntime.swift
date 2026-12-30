// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Journal de la session en cours. Une défaillance ne doit jamais affecter la mesure.
public protocol SessionRecorder: AnyObject {
    /// Ouvre un journal si aucun n'est ouvert.
    func begin(startedAtMillis: Int64)
    func record(_ entry: TickLogEntry, annotations: TickLogAnnotations)
    func flush()
    func finish()
}

/// Ce que l'écran a le droit d'affirmer à un instant donné.
public struct TripReadout: Equatable, Sendable {
    public var sessionState: SessionState
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    /// `nil` : vitesse inconnue ou périmée. 0 hors session active (TD-12).
    public var speedMetersPerSecond: Double?
    public var signal: GpsSignal
    /// La dernière sauvegarde a échoué, ou la précédente était illisible.
    public var hasPersistenceFailure: Bool

    public init(
        sessionState: SessionState = .stopped,
        totalDistanceMeters: Double = 0.0,
        partialDistanceMeters: Double = 0.0,
        speedMetersPerSecond: Double? = 0.0,
        signal: GpsSignal = .unknown,
        hasPersistenceFailure: Bool = false
    ) {
        self.sessionState = sessionState
        self.totalDistanceMeters = totalDistanceMeters
        self.partialDistanceMeters = partialDistanceMeters
        self.speedMetersPerSecond = speedMetersPerSecond
        self.signal = signal
        self.hasPersistenceFailure = hasPersistenceFailure
    }
}

/// Autorité unique de l'état du trip meter.
///
/// Assemble le moteur porté d'Android et les obligations que les contrats placent
/// autour de lui : admission des positions, ruptures de référence, perte GPS,
/// sauvegarde, journal. Toute rupture de continuité passe par `resetReference`.
///
/// Non protégé contre les accès concurrents : à utiliser depuis un seul contexte
/// d'exécution (le `MainActor` dans l'application).
public final class TripRuntime {
    public private(set) var state: TripState
    /// Vrai si une session active a été restaurée en pause (I-17).
    public private(set) var restoredInterruptedSession = false

    private let pipeline: MeasurementPipeline
    private let policy: AcquisitionPolicy
    private let store: any ValueStore<TripStateSnapshot>
    private let recorder: (any SessionRecorder)?
    private let clock: any RuntimeClock

    /// Lisible pour l'observation et le banc de conformité ; jamais pour décider.
    public private(set) var filterState = FilterState()
    private var admission: SampleAdmission
    private var monitor: SignalMonitor
    private var throttle: PeriodicSaveThrottle
    private var unreportedReset: ReferenceResetReason?
    private var lastTickAtMillis: Int64?
    private var hasPersistenceFailure = false

    public init(
        store: any ValueStore<TripStateSnapshot>,
        recorder: (any SessionRecorder)? = nil,
        clock: any RuntimeClock = SystemClock(),
        policy: AcquisitionPolicy = AcquisitionPolicy(),
        tuning: FilterTuning = FilterTuning()
    ) {
        self.store = store
        self.recorder = recorder
        self.clock = clock
        self.policy = policy
        pipeline = MeasurementPipeline(filter: GpsAccumulationFilter(tuning: tuning))
        admission = SampleAdmission(policy: policy)
        monitor = SignalMonitor(policy: policy)
        throttle = PeriodicSaveThrottle()
        state = TripState()
        restore()
    }

    /// L'acquisition tourne en session active et en pause, jamais à l'arrêt (LE-16).
    public var needsAcquisition: Bool { state.sessionState != .stopped }

    public var readout: TripReadout {
        let now = clock.monotonicMillis
        return TripReadout(
            sessionState: state.sessionState,
            totalDistanceMeters: state.totalDistanceMeters,
            partialDistanceMeters: state.partialDistanceMeters,
            speedMetersPerSecond: state.sessionState == .running
                ? monitor.speedMetersPerSecond(atMillis: now) : 0.0,
            signal: monitor.signal(atMillis: now),
            hasPersistenceFailure: hasPersistenceFailure
        )
    }

    // MARK: - Commandes utilisateur

    public func perform(_ command: TripCommand) {
        let previousSession = state.sessionState
        state = TripController.apply(command, to: state)
        if state.sessionState != previousSession {
            sessionDidChange(from: previousSession)
        } else if command == .newRun {
            resetReference(.newRun)
        }
        persist()
    }

    private func sessionDidChange(from previous: SessionState) {
        switch state.sessionState {
        case .running:
            resetReference(previous == .stopped ? .sessionStart : .resume)
            lastTickAtMillis = clock.monotonicMillis
            monitor.start()
            recorder?.begin(startedAtMillis: clock.wallMillis)
        case .paused:
            recorder?.flush()
        case .stopped:
            admission = SampleAdmission(policy: policy)
            monitor.stop()
            recorder?.finish()
        }
    }

    // MARK: - Acquisition

    public func receive(_ fix: RawLocationFix) {
        guard needsAcquisition else { return }
        let now = clock.monotonicMillis
        switch admission.evaluate(fix, wallMillis: clock.wallMillis) {
        case .admitted(let sample, let reset):
            if monitor.pollLoss(atMillis: now) { resetReference(.gpsLost) }
            if let reset { resetReference(reset) }
            monitor.didAdmit(sample, atMillis: now)
            measure(sample, refusal: nil)
        case .duplicate(let sample):
            logDuplicate(sample)
        case .refused(let refusal):
            if refusal == .accuracyTooPoor || refusal == .invalidCoordinates {
                let accuracy = fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil
                monitor.didRefuse(accuracyMeters: accuracy, atMillis: now)
            }
            measure(nil, refusal: refusal)
        }
        persistPeriodically()
    }

    /// À appeler au moins chaque seconde tant que `needsAcquisition` est vrai.
    public func heartbeat() {
        guard needsAcquisition else { return }
        let now = clock.monotonicMillis
        if monitor.pollLoss(atMillis: now) { resetReference(.gpsLost) }

        let silence = monitor.millisSinceReception(atMillis: now) ?? .max
        let sinceLastTick = now - (lastTickAtMillis ?? 0)
        if silence >= policy.silentTickAfterMillis, sinceLastTick >= 900 {
            measure(nil, refusal: nil)
        }
        persistPeriodically()
    }

    private func measure(_ sample: LocationSample?, refusal: AdmissionRefusal?) {
        // En pause, la position ne sert qu'au statut GPS : ni ancre, ni journal.
        guard state.sessionState == .running else { return }
        let outcome = pipeline.process(
            sample: sample,
            gpsStatus: monitor.signal(atMillis: clock.monotonicMillis).loggedStatus,
            state: state,
            filterState: filterState
        )
        state = outcome.state
        filterState = outcome.filterState
        log(sample, outcome.previousAnchor, outcome.sampleIsNew, outcome.verdict,
            outcome.deltaTotalMeters, refusal: refusal)
    }

    /// Relecture d'une position déjà traitée : aucun effet sur le filtre, y compris à
    /// l'arrêt où l'ancre est le centre et non le dernier échantillon.
    private func logDuplicate(_ sample: LocationSample) {
        guard state.sessionState == .running else { return }
        log(sample, filterState.anchor, false, .ignoredDuplicate, 0.0, refusal: nil)
    }

    /// Rompt la continuité de mesure : la prochaine position admise ne servira que de
    /// référence, aucune distance n'est rattrapée (I-12, DE-10 à DE-13, TC-16).
    private func resetReference(_ reason: ReferenceResetReason) {
        filterState = FilterState(
            machineState: reason.restartsMachine ? .stationary : filterState.machineState
        )
        if state.sessionState == .running { unreportedReset = unreportedReset ?? reason }
    }

    // MARK: - Journal

    private func log(
        _ sample: LocationSample?,
        _ previousAnchor: LocationSample?,
        _ sampleIsNew: Bool?,
        _ verdict: SampleVerdict,
        _ delta: Double,
        refusal: AdmissionRefusal?
    ) {
        lastTickAtMillis = clock.monotonicMillis
        let entry = TickLogEntry(
            tickElapsedMillis: clock.monotonicMillis,
            sampleTimestampMillis: sample?.point.timestampMillis,
            sampleIsNew: sampleIsNew,
            latitude: sample?.point.latitude,
            longitude: sample?.point.longitude,
            accuracyMeters: sample?.accuracyMeters,
            speedMetersPerSecond: sample?.speedMetersPerSecond,
            gpsStatus: state.gpsStatus,
            sessionState: state.sessionState,
            previousTimestampMillis: previousAnchor?.point.timestampMillis,
            verdict: verdict,
            deltaTotalMeters: delta,
            totalMeters: state.totalDistanceMeters
        )
        recorder?.record(entry, annotations: TickLogAnnotations(refusal: refusal, referenceReset: unreportedReset))
        unreportedReset = nil
    }

    // MARK: - Sauvegarde

    /// Force l'écriture (passage en arrière-plan, fermeture).
    public func flush() {
        persist()
        recorder?.flush()
    }

    private func restore() {
        do {
            guard let snapshot = try store.load() else { return }
            state = TripState(
                sessionState: snapshot.sessionState,
                totalDistanceMeters: snapshot.totalDistanceMeters,
                partialDistanceMeters: snapshot.partialDistanceMeters
            )
        } catch {
            hasPersistenceFailure = true
            return
        }
        if state.sessionState == .running {
            // La mesure a été interrompue : l'afficher comme active serait mensonger.
            state.sessionState = .paused
            restoredInterruptedSession = true
            persist()
        }
        if needsAcquisition { monitor.start() }
    }

    private func persist() {
        do {
            try store.save(TripStateSnapshot(state))
            hasPersistenceFailure = false
        } catch {
            // L'état mémoire reste la source de vérité (TC-22) ; l'échec est affiché.
            hasPersistenceFailure = true
        }
    }

    private func persistPeriodically() {
        if throttle.shouldSave(TripStateSnapshot(state), atMillis: clock.monotonicMillis) { persist() }
    }
}
