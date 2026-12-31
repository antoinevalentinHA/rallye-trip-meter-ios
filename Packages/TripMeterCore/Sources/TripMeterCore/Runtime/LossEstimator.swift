// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Estime la distance roulée que le compteur ne comptera jamais (contrat A-10).
///
/// La vitesse reçue suit les virages et ne dérive pas à l'arrêt, contrairement à la
/// position : multipliée par le temps, elle dit ce qui a été roulé. Le filtre dit ce qui
/// a été compté. L'écart ne sert qu'à l'alerte, jamais aux compteurs.
struct LossEstimator {
    private let policy: AcquisitionPolicy
    private let startedAtMillis: Int64
    private var lostMeters = 0.0
    private var countedMeters = 0.0
    /// Roulé depuis le dernier segment compté : le filtre peut encore le créditer.
    private var pendingMeters = 0.0
    /// Plus grande vitesse reçue pendant ce temps.
    private var pendingTopSpeed = 0.0
    private var last: (speed: Double, dateMillis: Int64?, atMillis: Int64)?
    /// Instant jusqu'auquel le temps écoulé est déjà pris en compte.
    private var elapsedUpToMillis: Int64
    private var countedUpTo: LocationSample?

    /// START, REPRISE ou NOUVEAU PARCOURS.
    init(policy: AcquisitionPolicy, atMillis now: Int64) {
        self.policy = policy
        (startedAtMillis, elapsedUpToMillis) = (now, now)
    }

    /// Le compteur suit la route à 1 % près : une perte plus petite ne dit rien.
    var isSignificant: Bool {
        lostMeters > policy.lossAlertMeters + policy.lossAlertShare * countedMeters
    }

    /// L'équipage a vu l'alerte.
    mutating func acknowledge() { (lostMeters, countedMeters, countedUpTo) = (0.0, 0.0, nil) }

    mutating func didMeasure(_ sample: LocationSample, _ outcome: MeasurementPipeline.Outcome, atMillis now: Int64) {
        // Vitesse absente : la dernière connue reste la meilleure estimation.
        var speed = sample.speedMetersPerSecond ?? last?.speed ?? 0.0
        if speed < policy.stationarySpeedMetersPerSecond { speed = 0.0 }
        let date = sample.point.timestampMillis
        if let last {
            // Les dates disent quand le véhicule roulait, même si les positions arrivent d'un
            // bloc. Un changement d'heure les fausse : elles reculent, avancent plus que le
            // temps écoulé, ou font paraître le déplacement impossible.
            var elapsed = now - elapsedUpToMillis
            if let date, let previous = last.dateMillis, date >= previous, outcome.verdict != .rejectedImplausibleJump {
                elapsed = min(elapsed, date - previous)
            }
            elapsedUpToMillis += elapsed
            pendingMeters += Double(elapsed) / 1_000 * (last.speed + speed) / 2
        } else {
            elapsedUpToMillis = now
            pendingMeters += silentMeters(since: startedAtMillis, atMillis: now, speed: speed)
        }
        last = (speed, date, now)
        pendingTopSpeed = max(pendingTopSpeed, speed)
        settle(sample, outcome)
        if pendingMeters == 0 { pendingTopSpeed = 0.0 }
    }

    private mutating func settle(_ sample: LocationSample, _ outcome: MeasurementPipeline.Outcome) {
        let credited = outcome.deltaTotalMeters
        if credited > 0 {
            keepPending(credited)
            countedMeters += credited
            (pendingMeters, countedUpTo) = (0.0, sample)
        } else if outcome.filterState.anchor == sample {
            // Le filtre repart de cette position : rien d'antérieur ne sera crédité.
            lostMeters += pendingMeters
            pendingMeters = 0.0
            // Une vitesse reçue nulle en roulant ne se voit que sur la position.
            if let start = countedUpTo, outcome.verdict != .rejectedImplausibleJump {
                let distance = Haversine.distanceMeters(from: start.point, to: sample.point)
                if distance > policy.driftMeters { (lostMeters, countedUpTo) = (lostMeters + distance, sample) }
            }
        } else if outcome.filterState.movingStreak == 0, let center = outcome.filterState.stationaryCenter {
            // Près du centre d'arrêt : soit le véhicule y est revenu et le trajet ne sera pas
            // crédité, soit il n'a pas bougé et de petites vitesses sont fausses.
            let remaining = Haversine.distanceMeters(from: center.point, to: sample.point)
            if pendingTopSpeed >= policy.certainMotionMetersPerSecond { keepPending(remaining) } else { pendingMeters = 0.0 }
        }
        countedUpTo = countedUpTo ?? sample
    }

    /// Seuls `meters` restent à créditer, ou viennent de l'être. Un segment suit la vitesse au
    /// bruit près : un plus grand écart est un virage ou des positions rejetées, enjambés.
    private mutating func keepPending(_ meters: Double) {
        if pendingMeters - meters > policy.lossNoiseMeters { lostMeters += pendingMeters - meters }
        pendingMeters = min(pendingMeters, meters)
    }

    /// PAUSE ou arrêt : ce qui attendait d'être compté ne le sera plus.
    mutating func finish(atMillis now: Int64) {
        if let last {
            pendingMeters += silentMeters(since: last.atMillis, atMillis: now, speed: last.speed)
        } else if now - startedAtMillis > policy.gpsLostAfterMillis {
            pendingMeters = .infinity // aucune position : rien ne dit que le véhicule était arrêté
        }
        lostMeters += pendingMeters
        pendingMeters = 0.0
    }

    /// Nulle tant que le silence est ordinaire.
    private func silentMeters(since start: Int64, atMillis now: Int64, speed: Double) -> Double {
        now - start > policy.ordinarySilenceMillis ? Double(now - start) / 1_000 * speed : 0.0
    }
}
