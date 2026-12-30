// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Testing
@testable import TripMeterCore

/// Sorties simulées, comparées à la distance réellement parcourue. Contrairement au banc,
/// rien ici ne vient des règles de l'application : ni le code Android, ni le contrat.
struct TruthTests {
    /// Une sortie : véhicule, récepteur et équipage tirés au hasard.
    struct Outing {
        struct Hazards {
            var clockError: Int64 = 0
            var clockChange = false
            var redelivery = false
            var suspension = false
            var tunnel = false
            var cachedFix = false
            var pauses = false
            var missingSpeed = 0.0
            /// Retard de livraison, en secondes.
            var lag = 0
        }

        var measured = 0.0
        var truth = 0.0
        /// Écart admis, à raison d'une position par seconde : à chaque départ ou reprise, la
        /// première ne sert que de référence ; à chaque pause, celles encore en chemin sont
        /// perdues ; le bruit de livraison compte pour 1 %.
        var tolerance = 0.0
        /// Plus grande distance comptée depuis START ou REPRISE au-delà de celle parcourue.
        /// Sur la sortie entière, un excès à la reprise serait masqué par la perte à la pause.
        var worstExcess = 0.0
        /// L'écran a annoncé que la distance n'était pas, ou pas toute, comptée.
        var wasWarned = false
        var lowestCounter = 0.0

        init(seed: UInt64, _ hazards: Hazards) {
            var random = SeededGenerator(seed)
            let bench = Bench()
            var speed = 0.0, target = 0.0, silentUntil = 0, blindSeconds = 0
            var suspended: [(north: Double, speed: Double, dated: Int64)] = []
            var onTheWay: [(north: Double, speed: Double, dated: Int64)] = []
            var phaseStart = (north: 0.0, total: 0.0)
            /// Heure de l'iPhone moins heure des positions.
            bench.clock.wallMillis += hazards.clockError
            func gpsNow() -> Int64 { bench.clock.monotonicMillis + epoch }
            func deliver(_ north: Double, _ speed: Double, dated: Int64) {
                let position = point(north: north)
                let hasSpeed = Double.random(in: 0..<1, using: &random) >= hazards.missingSpeed
                bench.runtime.receive(RawLocationFix(
                    latitude: position.latitude, longitude: position.longitude, timestampMillis: dated,
                    horizontalAccuracy: 12, speed: hasSpeed ? speed : -1, speedAccuracy: hasSpeed ? 0.5 : -1
                ))
                guard bench.runtime.state.sessionState == .running else { return }
                // Une position en cache peut précéder le départ : rien n'est encore parcouru.
                let traveled = max(0, north - phaseStart.north)
                worstExcess = max(worstExcess, bench.total - phaseStart.total - traveled)
            }
            func toggleSession() {
                bench.runtime.perform(.sessionAction)
                let isRunning = bench.runtime.state.sessionState == .running
                tolerance += isRunning ? 5 + 1.5 * speed : Double(1 + hazards.lag) * speed
                phaseStart = (bench.north, bench.total)
            }

            toggleSession()
            if hazards.cachedFix { deliver(-60, 0, dated: gpsNow() - 4_000) }
            for second in 1...900 {
                bench.clock.advance(byMillis: 900 + .random(in: 0...80, using: &random))
                bench.runtime.heartbeat()
                if second % 60 == 1 { target = [0, 8, 14, 25, 33].randomElement(using: &random)! }
                speed += max(-3, min(2.5, target - speed))
                bench.north += speed
                if bench.runtime.state.sessionState == .running { truth += speed }

                let (north, dated) = (bench.north, gpsNow())
                // Une application suspendue n'est pas à l'écran : personne ne peut la commander.
                if hazards.pauses, second % 77 == 0, !(hazards.suspension && second <= silentUntil) { toggleSession() }
                bench.clock.advance(byMillis: 1_000 - bench.clock.monotonicMillis % 1_000)
                if second > silentUntil, second % 50 == 40, .random(using: &random) {
                    if hazards.tunnel { silentUntil = second + .random(in: 5...60, using: &random) }
                    if hazards.suspension { silentUntil = second + .random(in: 3...30, using: &random) }
                }
                if second <= silentUntil {
                    if hazards.suspension { suspended.append((north, speed, dated)) }
                } else {
                    for late in suspended { deliver(late.north, late.speed, dated: late.dated) }
                    suspended = []
                    onTheWay.append((north, speed, dated))
                    if onTheWay.count > hazards.lag {
                        let arrived = onTheWay.removeFirst()
                        deliver(arrived.north, arrived.speed, dated: arrived.dated)
                    }
                    if hazards.redelivery, .random(in: 0..<5, using: &random) == 0 { deliver(north + 0.4, speed, dated: dated) }
                }
                if hazards.clockChange, second % 200 == 150 {
                    bench.clock.wallMillis += [-3_600_000, -4_000, -1_500, 2_500, 60_000].randomElement(using: &random)!
                }

                let readout = bench.runtime.readout
                lowestCounter = min(lowestCounter, bench.total, bench.partial)
                guard readout.sessionState == .running else { continue }
                switch readout.signal {
                case .ok: break
                case .degraded: wasWarned = true
                case .unknown, .searching, .invalid, .lost: blindSeconds += 1
                }
                if readout.incident != nil || readout.isDistanceUncertain || blindSeconds > 5 { wasWarned = true }
            }
            measured = bench.total
            tolerance += 0.01 * truth
        }
    }

    @Test("Aucune distance perdue ou inventée sans que l'écran le dise", arguments: [
        ("sans aléa", Outing.Hazards(), 100),
        ("iPhone en retard de 2 s, positions redonnées", .init(clockError: -2_000, redelivery: true), 100),
        ("iPhone en avance de 4 s, pauses", .init(clockError: 4_000, pauses: true), 70),
        ("iPhone décalé d'une minute, pauses", .init(clockError: 60_000, pauses: true), 70),
        ("positions livrées 1 s après, pauses", .init(pauses: true, lag: 1), 70),
        ("position en cache, iPhone en retard", .init(clockError: -4_500, cachedFix: true), 100),
        ("heure changée en route", .init(clockChange: true, redelivery: true), 0),
        ("tunnels", .init(tunnel: true), 0),
        ("suspensions", .init(suspension: true), 0),
        ("vitesse absente une fois sur deux", .init(missingSpeed: 0.5), 0),
        ("vitesse toujours absente", .init(missingSpeed: 1), 0),
        ("tout à la fois", .init(clockError: -2_000, clockChange: true, redelivery: true, suspension: true, cachedFix: true, pauses: true), 0),
    ])
    func noSilentError(name: String, hazards: Outing.Hazards, expectedQuiet: Int) {
        let outings = (0..<100).map { Outing(seed: UInt64(7_000 + $0), hazards) }
        for (index, outing) in outings.enumerated() {
            #expect(outing.lowestCounter >= 0)
            #expect(
                outing.worstExcess <= 5,
                "\(name), sortie \(index) : \(outing.worstExcess) m comptés sans avoir été parcourus"
            )
            #expect(
                outing.wasWarned || abs(outing.measured - outing.truth) <= outing.tolerance,
                "\(name), sortie \(index) : \(outing.measured) m comptés, \(outing.truth) m parcourus, aucune alerte"
            )
        }
        // Une pause pendant un départ non confirmé est annoncée à juste titre. Sans cette
        // condition, une application toujours en alerte réussirait l'essai.
        #expect(outings.count { !$0.wasWarned } >= expectedQuiet, "\(name) : \(outings.count { !$0.wasWarned }) sorties sans alerte")
    }
}
