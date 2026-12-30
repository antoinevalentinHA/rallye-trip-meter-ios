// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

/// Distance sphérique (Haversine) entre deux points, en mètres. Altitude ignorée.
///
/// L'ordre des opérations reproduit exactement `HaversineDistanceEngine.kt` : c'est
/// ce qui rend les écarts Android/iOS bornés par les seules bibliothèques `libm`
/// (voir docs/conformite/tolerances.md). Ne pas « simplifier » l'expression.
public enum Haversine {
    static let earthRadiusMeters = 6_371_000.0

    /// Constante de `java.lang.Math.toRadians` (OpenJDK 9 et suivants).
    private static let degreesToRadians = 0.017453292519943295

    public static func distanceMeters(from previous: GeoPoint, to current: GeoPoint) -> Double {
        let previousLatitude = previous.latitude * degreesToRadians
        let currentLatitude = current.latitude * degreesToRadians
        let latitudeDelta = (current.latitude - previous.latitude) * degreesToRadians
        let longitudeDelta = (current.longitude - previous.longitude) * degreesToRadians

        let latitudeTerm = sin(latitudeDelta / 2.0) * sin(latitudeDelta / 2.0)
        let longitudeTerm = cos(previousLatitude) * cos(currentLatitude)
            * sin(longitudeDelta / 2.0) * sin(longitudeDelta / 2.0)
        let haversine = latitudeTerm + longitudeTerm

        let angularDistance = 2.0 * atan2(haversine.squareRoot(), (1.0 - haversine).squareRoot())
        return earthRadiusMeters * angularDistance
    }
}
