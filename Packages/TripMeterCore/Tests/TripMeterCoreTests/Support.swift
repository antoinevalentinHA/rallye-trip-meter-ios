// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import Testing
@testable import TripMeterCore

let epoch: Int64 = 1_790_000_000_000

/// Position à `north`/`east` mètres d'un point de base. La conversion est faite ici
/// avec une longueur de degré écrite en dur, indépendante de `Haversine`.
func point(north: Double = 0, east: Double = 0, at millis: Int64? = epoch) -> GeoPoint {
    let metersPerDegree = 111_194.92664455873
    let latitude = 44.86 + north / metersPerDegree
    return GeoPoint(
        latitude: latitude,
        longitude: -0.56 + east / (metersPerDegree * cos(44.86 * .pi / 180)),
        timestampMillis: millis
    )
}

func sample(
    north: Double = 0, east: Double = 0, second: Double = 0,
    accuracy: Double? = 5, speed: Double? = 10
) -> LocationSample {
    LocationSample(
        point: point(north: north, east: east, at: epoch + Int64(second * 1000)),
        accuracyMeters: accuracy,
        speedMetersPerSecond: speed
    )
}

/// Application complète pilotée à la seconde, sans Core Location.
final class Bench {
    let clock = ScriptedClock(wallMillis: epoch)
    let store: MemoryStore
    let recorder = MemoryRecorder()
    let runtime: TripRuntime
    var north = 0.0

    init(restoring snapshot: TripStateSnapshot? = nil) {
        store = MemoryStore(snapshot)
        runtime = TripRuntime(store: store, recorder: recorder, clock: clock)
    }

    var total: Double { runtime.state.totalDistanceMeters }
    var partial: Double { runtime.state.partialDistanceMeters }

    /// Livre une position datée de `age` millisecondes.
    func fix(accuracy: Double = 5, speed: Double = 15, age: Int64 = 100, east: Double = 0) {
        let position = point(north: north, east: east)
        runtime.receive(RawLocationFix(
            latitude: position.latitude, longitude: position.longitude,
            timestampMillis: clock.wallMillis - age,
            horizontalAccuracy: accuracy, speed: speed, speedAccuracy: 0.5
        ))
    }

    /// START ou REPRISE, puis une première position à l'arrêt une seconde plus tard.
    func start() {
        runtime.perform(.sessionAction)
        tick()
        fix(speed: 0)
    }

    var signal: GpsSignal { runtime.readout.signal }
    var lastTick: (entry: TickLogEntry, annotations: TickLogAnnotations) { recorder.ticks.last! }

    /// Une seconde passe ; le battement d'horloge a lieu.
    func tick(_ seconds: Int = 1) {
        for _ in 0..<seconds {
            clock.advance(byMillis: 1000)
            runtime.heartbeat()
        }
    }

    func drive(seconds: Int, speed: Double = 15, accuracy: Double = 5) {
        for _ in 0..<seconds {
            tick()
            north += speed
            fix(accuracy: accuracy, speed: speed)
        }
    }

    func stand(seconds: Int) {
        for _ in 0..<seconds { tick(); fix(speed: 0) }
    }
}

/// Un générateur reproductible, indépendant de la plateforme (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }

    /// Loi normale centrée réduite (Box-Muller).
    mutating func gaussian() -> Double {
        let radius = (-2 * log(Double.random(in: 1e-12...1, using: &self))).squareRoot()
        return radius * cos(2 * .pi * .random(in: 0..<1, using: &self))
    }
}

/// Dossier `conformance/` du dépôt.
let conformanceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("conformance")

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("trip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
