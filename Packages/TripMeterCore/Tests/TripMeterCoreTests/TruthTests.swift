// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import Testing
@testable import TripMeterCore

/// Sorties simulées, comparées à la distance réellement parcourue. Contrairement au banc,
/// rien ici ne vient des règles de l'application : ni le code Android, ni le contrat.
struct TruthTests {
    struct Hazards {
        /// Heure de l'iPhone moins heure des positions, en millisecondes.
        var clockError: Int64 = 0
        var clockChange = false
        /// Les positions sont datées à l'heure de l'iPhone, et non à l'heure GPS.
        var datedByPhone = false
        var redelivery = false
        var suspension = false
        var tunnel = false
        var cachedFix = false
        var pauses = false
        var missingSpeed = 0.0
        /// Retard de livraison, en secondes.
        var lag = 0
        /// Virages à angle droit et demi-tours, y compris au départ.
        var turns = false
        /// Écart type de la position, en mètres, corrélé sur une vingtaine de secondes.
        var noise = 0.0
        /// Secondes sans position après START.
        var searching = 0
    }

    /// Une sortie de 15 min : véhicule, récepteur et équipage tirés au hasard.
    struct Outing {
        /// Une position en route vers l'application.
        private struct Fix {
            var place: (north: Double, east: Double)
            /// Longueur du chemin suivi par les positions, bruit compris.
            var path: Double
            var speed: Double
            var dated: Int64
        }

        var measured = 0.0
        var truth = 0.0
        /// Écart admis, à raison d'une position par seconde : à chaque départ ou reprise, la
        /// première ne sert que de référence ; à chaque pause, celles encore en chemin sont
        /// perdues ; virages coupés et bruit comptent pour 1 %.
        var tolerance = 0.0
        /// Plus grande distance comptée depuis START ou REPRISE au-delà du chemin suivi par les
        /// positions. Sur la sortie entière, un excès à la reprise serait masqué par la perte
        /// à la pause.
        var worstExcess = 0.0
        /// L'écran a annoncé que la distance n'était pas, ou pas toute, comptée.
        var wasWarned: Bool { !warnings.isEmpty }
        var warnings: Set<String> = []
        var lowestCounter = 0.0

        init(seed: UInt64, _ hazards: Hazards) {
            var random = SeededGenerator(seed)
            let bench = Bench()
            var (speed, target) = (0.0, 0.0)
            var (place, received, path) = ((north: 0.0, east: 0.0), (north: 0.0, east: 0.0), 0.0)
            var (heading, turnLeft) = (0.0, 0.0)
            var noise = (north: 0.0, east: 0.0)
            var silentUntil = hazards.searching
            var suspended: [Fix] = []
            var onTheWay: [Fix] = []
            var phaseStart = (path: 0.0, total: 0.0)
            bench.clock.wallMillis += hazards.clockError
            func gpsNow() -> Int64 { hazards.datedByPhone ? bench.clock.wallMillis : bench.clock.monotonicMillis + epoch }
            func deliver(_ fix: Fix) {
                let position = point(north: fix.place.north, east: fix.place.east)
                let hasSpeed = Double.random(in: 0..<1, using: &random) >= hazards.missingSpeed
                bench.runtime.receive(RawLocationFix(
                    latitude: position.latitude, longitude: position.longitude, timestampMillis: fix.dated,
                    horizontalAccuracy: 12, speed: hasSpeed ? fix.speed : -1, speedAccuracy: hasSpeed ? 0.5 : -1
                ))
                guard bench.runtime.state.sessionState == .running else { return }
                // Une position en cache peut précéder le départ : rien n'est encore parcouru.
                let traveled = max(0, fix.path - phaseStart.path)
                worstExcess = max(worstExcess, bench.total - phaseStart.total - traveled)
            }
            func toggleSession() {
                bench.runtime.perform(.sessionAction)
                let isRunning = bench.runtime.state.sessionState == .running
                tolerance += isRunning ? 5 + 1.5 * speed : Double(1 + hazards.lag) * speed
                phaseStart = (path, bench.total)
            }

            toggleSession()
            if hazards.cachedFix { deliver(Fix(place: (-60, 0), path: -60, speed: 0, dated: gpsNow() - 4_000)) }
            for second in 1...900 {
                bench.clock.advance(byMillis: 900 + .random(in: 0...80, using: &random))
                bench.runtime.heartbeat()
                if second % 60 == 1 { target = [0, 8, 14, 25, 33].randomElement(using: &random)! }
                if hazards.turns, second % 40 == 5 { turnLeft = [90, 90, -90, -90, 180].randomElement(using: &random)! }
                speed += max(-3, min(2.5, target - speed))
                if turnLeft != 0 { // on tourne à 7 m/s au plus, 30° par seconde
                    speed = min(speed, 7)
                    let step = speed > 0 ? (turnLeft > 0 ? 30.0 : -30) : 0
                    (heading, turnLeft) = (heading + step, turnLeft - step)
                }
                let radians = heading * .pi / 180
                place = (place.north + speed * cos(radians), place.east + speed * sin(radians))
                if bench.runtime.state.sessionState == .running { truth += speed }
                noise.north = noise.north * 0.95 + 0.31 * hazards.noise * random.gaussian()
                noise.east = noise.east * 0.95 + 0.31 * hazards.noise * random.gaussian()

                let previous = received
                received = (place.north + noise.north, place.east + noise.east)
                path += hypot(received.north - previous.north, received.east - previous.east)
                let fix = Fix(place: received, path: path, speed: speed, dated: gpsNow())
                // Une application suspendue n'est pas à l'écran : personne ne peut la commander.
                if hazards.pauses, second % 77 == 0, !(hazards.suspension && second <= silentUntil) { toggleSession() }
                bench.clock.advance(byMillis: 1_000 - bench.clock.monotonicMillis % 1_000)
                if second > silentUntil, second % 50 == 40, .random(using: &random) {
                    if hazards.tunnel { silentUntil = second + .random(in: 5...60, using: &random) }
                    if hazards.suspension { silentUntil = second + .random(in: 3...30, using: &random) }
                }
                if second <= silentUntil {
                    if hazards.suspension { suspended.append(fix) }
                } else {
                    suspended.forEach(deliver)
                    suspended = []
                    onTheWay.append(fix)
                    if onTheWay.count > hazards.lag { deliver(onTheWay.removeFirst()) }
                    if hazards.redelivery, .random(in: 0..<5, using: &random) == 0 {
                        var again = fix
                        again.place.north += 0.4
                        deliver(again)
                    }
                }
                if hazards.clockChange, second % 200 == 150 {
                    bench.clock.wallMillis += [-3_600_000, -4_000, -1_500, 2_500, 60_000].randomElement(using: &random)!
                }

                let readout = bench.runtime.readout
                lowestCounter = min(lowestCounter, bench.total, bench.partial)
                guard readout.sessionState == .running else { continue }
                if case .degraded = readout.signal { warnings.insert("dégradé") }
                if let incident = readout.incident { warnings.insert("\(incident)") }
                if readout.isDistanceUncertain { warnings.insert("incertain") }
            }
            measured = bench.total
            tolerance += 0.01 * truth
        }
    }

    @Test("Aucune distance perdue ou inventée sans que l'écran le dise", arguments: [
        ("sans aléa", Hazards(), 100),
        ("iPhone en retard de 2 s, positions redonnées", .init(clockError: -2_000, redelivery: true), 100),
        ("iPhone en avance de 4 s, pauses", .init(clockError: 4_000, pauses: true), 0),
        ("iPhone décalé d'une minute, pauses", .init(clockError: 60_000, pauses: true), 0),
        ("positions livrées 1 s après, pauses", .init(pauses: true, lag: 1), 50),
        ("iPhone en retard, livraison lente, pauses", .init(clockError: -2_500, pauses: true, lag: 1), 0),
        ("iPhone en avance, livraison lente, pauses", .init(clockError: 1_500, pauses: true, lag: 1), 0),
        ("position en cache, iPhone en retard", .init(clockError: -4_500, cachedFix: true), 100),
        ("heure changée en route", .init(clockChange: true, redelivery: true), 0),
        ("heure changée en route, positions datées par l'iPhone", .init(clockChange: true, datedByPhone: true), 50),
        ("virages, demi-tours", .init(turns: true), 30),
        ("virages, demi-tours, position bruitée", .init(turns: true, noise: 4), 50),
        ("première position tardive", .init(searching: 25), 0),
        ("tunnels et virages", .init(tunnel: true, turns: true), 0),
        ("suspensions", .init(suspension: true), 0),
        ("vitesse absente une fois sur dix", .init(missingSpeed: 0.1), 0),
        ("vitesse absente une fois sur deux", .init(missingSpeed: 0.5), 0),
        ("vitesse toujours absente", .init(missingSpeed: 1), 0),
        ("tout à la fois", .init(
            clockError: -2_000, clockChange: true, redelivery: true, suspension: true, cachedFix: true, pauses: true, turns: true
        ), 0),
    ])
    func noSilentError(name: String, hazards: Hazards, expectedQuiet: Int) {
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
