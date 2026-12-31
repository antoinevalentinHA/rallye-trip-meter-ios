// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Estime la distance roulée que le compteur ne comptera jamais (contrat A-10).
///
/// La vitesse reçue suit les virages et ne dérive pas à l'arrêt, contrairement à la
/// position : multipliée par le temps, elle dit ce qui a été roulé. Le filtre dit ce qui
/// a été compté. L'écart ne sert qu'à l'alerte, jamais aux compteurs.
struct LossEstimator {
    private let policy: AcquisitionPolicy

    // Depuis le départ de la session, pauses comprises.
    /// Perdu au-delà de l'écart ordinaire du compteur, qui suit la route à 1 % près. Jamais
    /// négatif : une longue route sans perte n'excuse pas un tunnel.
    private var lostMeters = 0.0

    // Reçu, y compris en pause.
    private var latest: (sample: LocationSample, atMillis: Int64)?
    private var latestSpeed: (value: Double, atMillis: Int64)?

    // Depuis START ou REPRISE.
    private var startedAtMillis: Int64 = 0
    /// Roulé depuis le dernier segment compté : le filtre peut encore le créditer.
    private var pendingMeters = 0.0
    /// Plus grande vitesse reçue pendant ce temps.
    private var pendingTopSpeed = 0.0
    /// Part de `pendingMeters` qu'une vitesse certaine a prouvée.
    private var provenMeters = 0.0
    private var last: (speed: Double, dateMillis: Int64?)?
    /// Instant jusqu'auquel le temps écoulé est déjà pris en compte : celui où le véhicule
    /// était à la dernière position, et non celui où elle est arrivée.
    private var elapsedUpToMillis: Int64 = 0
    /// Attente de la première position, tant qu'aucune vitesse ne dit ce qu'elle a coûté.
    private var unpricedWait: (millis: Int64, atMillis: Int64)?
    private var countedUpTo: LocationSample?

    init(policy: AcquisitionPolicy) { self.policy = policy }

    var isSignificant: Bool { lostMeters > policy.lossAlertMeters }

    /// Nouvelle session, nouveau parcours, ou alerte vue par l'équipage.
    mutating func clear() { (lostMeters, countedUpTo, unpricedWait) = (0.0, nil, nil) }

    /// START, REPRISE ou NOUVEAU PARCOURS. Une position reçue juste avant dit à quelle
    /// vitesse roule le véhicule, et d'où il part.
    mutating func begin(atMillis now: Int64) {
        (startedAtMillis, elapsedUpToMillis, unpricedWait) = (now, now, nil)
        (pendingMeters, pendingTopSpeed, provenMeters) = (0.0, 0.0, 0.0)
        (countedUpTo, last) = (latest?.sample, nil)
        if let latest, now - latest.atMillis <= policy.speedTimeoutMillis {
            last = (speed(atMillis: now) ?? 0.0, nil)
        }
    }

    mutating func didReceive(_ sample: LocationSample, atMillis now: Int64) {
        latest = (sample, now)
        if let speed = sample.speedMetersPerSecond { latestSpeed = (speed, now) }
    }

    /// `didReceive` doit précéder.
    mutating func didMeasure(
        _ sample: LocationSample, _ outcome: MeasurementPipeline.Outcome, ageMillis: Int64, atMillis now: Int64
    ) {
        let (knownSpeed, date) = (speed(atMillis: now), sample.point.timestampMillis)
        let speed = knownSpeed ?? 0.0
        var elapsed = max(0, now - ageMillis - elapsedUpToMillis)
        if let last {
            // Les dates disent quand le véhicule roulait, même si les positions arrivent d'un
            // bloc. Un changement d'heure les fausse : elles reculent, avancent plus que le
            // temps écoulé, ou font paraître le déplacement impossible.
            if let date, let previous = last.dateMillis, date >= previous, outcome.verdict != .rejectedImplausibleJump {
                elapsed = min(elapsed, date - previous)
            }
            pendingMeters += Double(elapsed) / 1_000 * (last.speed + speed) / 2
        } else {
            // Repris sans signal : seule une longue attente laisse supposer que le déplacement
            // n'a pas eu lieu pendant la pause.
            if now - startedAtMillis <= policy.gpsLostAfterMillis { countedUpTo = nil }
            pendingMeters += Double(elapsed) / 1_000 * speed
            if knownSpeed == nil { unpricedWait = (elapsed, now) }
        }
        elapsedUpToMillis = now - ageMillis
        if let wait = unpricedWait, let knownSpeed {
            if now - wait.atMillis <= policy.speedTimeoutMillis { lostMeters += Double(wait.millis) / 1_000 * knownSpeed }
            unpricedWait = nil
        }
        last = (speed, date)
        pendingTopSpeed = max(pendingTopSpeed, speed)
        settle(sample, outcome)
        if pendingMeters == 0 { (pendingTopSpeed, provenMeters) = (0.0, 0.0) }
    }

    /// PAUSE ou arrêt : ce qui attendait d'être compté ne le sera plus.
    mutating func finish(atMillis now: Int64) {
        if let last {
            pendingMeters += Double(max(0, now - elapsedUpToMillis)) / 1_000 * last.speed
        } else if now - startedAtMillis > policy.gpsLostAfterMillis {
            pendingMeters = .infinity // aucune position : rien ne dit que le véhicule était arrêté
        }
        lostMeters += pendingMeters
        pendingMeters = 0.0
    }

    private mutating func settle(_ sample: LocationSample, _ outcome: MeasurementPipeline.Outcome) {
        let credited = outcome.deltaTotalMeters
        if credited > 0 {
            keepPending(credited)
            lostMeters = max(0, lostMeters - policy.ordinaryLossShare * credited)
            (pendingMeters, countedUpTo) = (0.0, sample)
        } else if outcome.filterState.anchor == sample {
            // Le filtre repart de cette position : rien d'antérieur ne sera crédité.
            var missing = pendingMeters
            // Une vitesse reçue nulle en roulant ne se voit que sur la position.
            if let start = countedUpTo, outcome.verdict != .rejectedImplausibleJump {
                let distance = Haversine.distanceMeters(from: start.point, to: sample.point)
                if distance > policy.driftMeters { (missing, countedUpTo) = (max(missing, distance), sample) }
            }
            lostMeters += missing
            pendingMeters = 0.0
        } else if outcome.filterState.movingStreak == 0, let center = outcome.filterState.stationaryCenter {
            // Près du centre d'arrêt : soit le véhicule y est revenu et le trajet ne sera pas
            // crédité, soit il n'a pas bougé et de petites vitesses sont fausses.
            let remaining = Haversine.distanceMeters(from: center.point, to: sample.point)
            if pendingTopSpeed >= policy.certainMotionMetersPerSecond {
                keepPending(remaining)
                provenMeters = pendingMeters
            }
            pendingMeters = min(pendingMeters, provenMeters)
            pendingTopSpeed = 0.0 // ce mouvement est jugé : il ne rend pas crédibles les vitesses suivantes
        }
        countedUpTo = countedUpTo ?? sample
    }

    /// Seuls `meters` restent à créditer, ou viennent de l'être. Un segment suit la vitesse au
    /// bruit près : un plus grand écart est un virage ou des positions rejetées, enjambés.
    private mutating func keepPending(_ meters: Double) {
        if pendingMeters - meters > policy.lossNoiseMeters { lostMeters += pendingMeters - meters }
        pendingMeters = min(pendingMeters, meters)
    }

    /// Une vitesse absente est remplacée par la dernière reçue, si elle est récente.
    private func speed(atMillis now: Int64) -> Double? {
        guard let latestSpeed, now - latestSpeed.atMillis <= policy.speedTimeoutMillis else { return nil }
        return latestSpeed.value >= policy.stationarySpeedMetersPerSecond ? latestSpeed.value : 0.0
    }
}
