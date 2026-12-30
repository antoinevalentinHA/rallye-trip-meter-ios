// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Journal de la session en cours. Une défaillance ne doit jamais affecter la mesure.
public protocol SessionRecorder: AnyObject {
    /// Ouvre un journal si aucun n'est ouvert.
    func begin(startedAtMillis: Int64)
    func record(_ entry: TickLogEntry, annotations: TickLogAnnotations)
    func flush()
    func finish()
    /// Vrai si le journal de la session en cours a cessé d'être écrit.
    var isInterrupted: Bool { get }
}

/// Ce que l'écran a le droit d'affirmer à un instant donné.
public struct TripReadout: Equatable, Sendable {
    public var sessionState: SessionState
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    /// `nil` : vitesse inconnue ou périmée. 0 hors session active (TD-12).
    public var speedMetersPerSecond: Double?
    public var signal: GpsSignal
    /// La dernière sauvegarde a échoué.
    public var hasPersistenceFailure: Bool
    public var incident: TripIncident?
    /// La vitesse reçue ne permet pas de compter la distance avec certitude.
    public var isDistanceUncertain: Bool
    public var isLogInterrupted: Bool

    public init(
        sessionState: SessionState = .stopped,
        totalDistanceMeters: Double = 0.0,
        partialDistanceMeters: Double = 0.0,
        speedMetersPerSecond: Double? = 0.0,
        signal: GpsSignal = .unknown,
        hasPersistenceFailure: Bool = false,
        incident: TripIncident? = nil,
        isDistanceUncertain: Bool = false,
        isLogInterrupted: Bool = false
    ) {
        self.sessionState = sessionState
        self.totalDistanceMeters = totalDistanceMeters
        self.partialDistanceMeters = partialDistanceMeters
        self.speedMetersPerSecond = speedMetersPerSecond
        self.signal = signal
        self.hasPersistenceFailure = hasPersistenceFailure
        self.incident = incident
        self.isDistanceUncertain = isDistanceUncertain
        self.isLogInterrupted = isLogInterrupted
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

    private let pipeline = MeasurementPipeline()
    private let policy = AcquisitionPolicy()
    private let store: any ValueStore<TripStateSnapshot>
    private let recorder: (any SessionRecorder)?
    private let clock: any RuntimeClock

    /// Lisible pour l'observation et le banc de conformité ; jamais pour décider.
    public private(set) var filterState = FilterState()
    private var admission: SampleAdmission
    private var monitor: SignalMonitor
    private var throttle = PeriodicSaveThrottle()
    private var lastMeasured: LocationSample?
    /// Distances déjà parcourues au moment d'une remise à zéro, alors que le départ
    /// n'était pas encore confirmé. Le filtre les créditera d'un bloc : elles seront
    /// retirées du compteur remis à zéro.
    private var beforeReset = (partial: 0.0, total: 0.0)
    /// Dernière position mesurée avant une rupture subie en route.
    private var beforeGap: LocationSample?
    private var unreportedReset: ReferenceResetReason?
    private var lastTickAtMillis: Int64?
    private var hasPersistenceFailure = false
    private var incident: TripIncident?

    public init(
        store: any ValueStore<TripStateSnapshot>,
        recorder: (any SessionRecorder)? = nil,
        clock: any RuntimeClock = SystemClock()
    ) {
        self.store = store
        self.recorder = recorder
        self.clock = clock
        admission = SampleAdmission(policy: policy)
        monitor = SignalMonitor(policy: policy)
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
            hasPersistenceFailure: hasPersistenceFailure,
            incident: incident,
            isDistanceUncertain: state.sessionState == .running && monitor.isDistanceUncertain,
            isLogInterrupted: recorder?.isInterrupted ?? false
        )
    }

    // MARK: - Commandes utilisateur

    public func perform(_ command: TripCommand) {
        let previousSession = state.sessionState
        state = TripController.apply(command, to: state)
        // L'équipage a la main. Seule une correction ne vaut pas reprise de session.
        if [.sessionAction, .stop, .newRun].contains(command) || incident == .missingDistance { incident = nil }
        switch command {
        case .resetPartial: beforeReset.partial = distanceAwaitingConfirmation
        case .resetTotal: beforeReset.total = distanceAwaitingConfirmation
        case .newRun: resetReference(.newRun)
        default: break
        }
        if state.sessionState != previousSession { sessionDidChange(from: previousSession) }
        persist()
    }

    /// Distance entre le centre d'arrêt et la dernière position, tant que le filtre
    /// hésite entre dérive et départ (I-CRÉDIT-DÉPART).
    private var distanceAwaitingConfirmation: Double {
        guard filterState.machineState == .stationary, filterState.movingStreak > 0,
              let center = filterState.stationaryCenter, let lastMeasured
        else { return 0.0 }
        return Haversine.distanceMeters(from: center.point, to: lastMeasured.point)
    }

    private func sessionDidChange(from previous: SessionState) {
        switch state.sessionState {
        case .running:
            resetReference(previous == .stopped ? .sessionStart : .resume)
            admission.beginMeasuring(atMonotonicMillis: clock.monotonicMillis)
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
        let wall = clock.wallMillis
        let decision = admission.evaluate(fix, wallMillis: wall, monotonicMillis: now)
        var note = TickLogAnnotations(admission: decision.outcome, unmeasured: fix)
        if fix.timestampMillis > 0 { note.ageMillis = wall - fix.timestampMillis }

        switch decision.outcome {
        case .measured, .betweenSamples:
            if monitor.pollLoss(atMillis: now) { resetReference(.gpsLost) }
            if let reset = decision.reset { resetReference(reset) }
            if let sample = decision.sample {
                monitor.didAdmit(sample, isMeasured: decision.outcome == .measured, atMillis: now)
            }
        case .accuracyTooPoor, .invalidCoordinates:
            let accuracy = fix.horizontalAccuracy
            monitor.didRefuse(accuracyMeters: accuracy >= 0 && accuracy.isFinite ? accuracy : nil, atMillis: now)
        case .duplicate, .staleLocation, .nonMonotonicTimestamp:
            break
        }
        switch decision.outcome {
        case .measured:
            note.unmeasured = nil
            measure(decision.sample, note)
        case .duplicate:
            note.unmeasured = nil
            if let sample = decision.sample { logDuplicate(sample, note) }
        default:
            measure(nil, note)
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
            measure(nil, TickLogAnnotations())
        }
        persistPeriodically()
    }

    private func measure(_ sample: LocationSample?, _ note: TickLogAnnotations) {
        // En pause, la position ne sert qu'au statut GPS : ni ancre, ni journal.
        guard state.sessionState == .running else { return }
        let previousTotal = state.totalDistanceMeters
        let wasMoving = filterState.machineState == .moving
        let outcome = pipeline.process(
            sample: sample,
            gpsStatus: monitor.signal(atMillis: clock.monotonicMillis).loggedStatus,
            state: state,
            filterState: filterState
        )
        state = outcome.state
        filterState = outcome.filterState
        if let sample {
            lastMeasured = sample
            if filterState.movingStreak == 0 { settleReset(credited: outcome.deltaTotalMeters) }
            // En mouvement, une position aberrante emporte les segments qui l'entourent.
            if hasMoved(since: beforeGap, to: sample) || (wasMoving && outcome.verdict == .rejectedImplausibleJump) {
                reportMissingDistance()
            }
            beforeGap = nil
        }
        log(sample, outcome.previousAnchor, outcome.sampleIsNew, outcome.verdict,
            state.totalDistanceMeters - previousTotal, note)
    }

    /// Départ confirmé ou abandonné : retire du compteur remis à zéro ce qui avait été
    /// parcouru avant la remise à zéro. `credited` se déduit du total, à un arrondi près :
    /// sans borne, le partiel pourrait devenir négatif (DE-02) et la sauvegarde serait
    /// refusée au lancement suivant.
    private func settleReset(credited: Double) {
        state.partialDistanceMeters = max(0.0, state.partialDistanceMeters - min(beforeReset.partial, credited))
        state.totalDistanceMeters = max(0.0, state.totalDistanceMeters - min(beforeReset.total, credited))
        beforeReset = (0.0, 0.0)
    }

    /// Vrai si l'écart entre les deux positions dépasse leur incertitude.
    private func hasMoved(since start: LocationSample?, to end: LocationSample) -> Bool {
        guard let start else { return false }
        return Haversine.distanceMeters(from: start.point, to: end.point)
            > (start.accuracyMeters ?? 0) + (end.accuracyMeters ?? 0)
    }

    private func reportMissingDistance() { incident = incident ?? .missingDistance }

    /// Relecture d'une position déjà traitée : aucun effet sur le filtre, y compris à
    /// l'arrêt où l'ancre est le centre et non le dernier échantillon.
    private func logDuplicate(_ sample: LocationSample, _ note: TickLogAnnotations) {
        guard state.sessionState == .running else { return }
        log(sample, filterState.anchor, false, .ignoredDuplicate, 0.0, note)
    }

    /// Rompt la continuité de mesure : la prochaine position admise ne servira que de
    /// référence, aucune distance n'est rattrapée (I-12, DE-10 à DE-13, TC-16).
    private func resetReference(_ reason: ReferenceResetReason) {
        beforeGap = reason.losesDistance ? beforeGap ?? lastMeasured : nil
        // Un départ non confirmé est abandonné avec la référence.
        if reason.losesDistance || reason == .resume, distanceAwaitingConfirmation > 0 { reportMissingDistance() }
        filterState = FilterState(
            machineState: reason.restartsMachine ? .stationary : filterState.machineState
        )
        lastMeasured = nil
        beforeReset = (0.0, 0.0)
        if state.sessionState == .running { unreportedReset = unreportedReset ?? reason }
    }

    // MARK: - Journal

    private func log(
        _ sample: LocationSample?,
        _ previousAnchor: LocationSample?,
        _ sampleIsNew: Bool?,
        _ verdict: SampleVerdict,
        _ delta: Double,
        _ note: TickLogAnnotations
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
        var note = note
        note.referenceReset = unreportedReset
        recorder?.record(entry, annotations: note)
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
            incident = snapshot.incident
        } catch {
            incident = .unreadableState
        }
        if state.sessionState == .running {
            // La mesure a été interrompue : l'afficher comme active serait mensonger.
            state.sessionState = .paused
            incident = .interruptedSession
            persist()
        }
        if needsAcquisition { monitor.start() }
    }

    private var snapshot: TripStateSnapshot {
        TripStateSnapshot(
            totalDistanceMeters: state.totalDistanceMeters,
            partialDistanceMeters: state.partialDistanceMeters,
            sessionState: state.sessionState,
            incident: incident
        )
    }

    private func persist() {
        do {
            try store.save(snapshot)
            throttle.didSave(snapshot)
            hasPersistenceFailure = false
        } catch {
            // L'état mémoire reste la source de vérité (TC-22) ; l'échec est affiché.
            hasPersistenceFailure = true
        }
    }

    private func persistPeriodically() {
        if throttle.shouldSave(snapshot, atMillis: clock.monotonicMillis) { persist() }
    }
}
