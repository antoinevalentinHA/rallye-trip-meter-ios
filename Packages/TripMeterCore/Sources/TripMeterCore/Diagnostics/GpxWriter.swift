// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Écriture GPX 1.1 d'un journal de session, a posteriori. Portage de `GpxWriter.kt`.
public enum GpxWriter {
    public static let creator = "rallye-trip-meter-ios"

    /// `nil` si aucun point n'est traçable.
    public static func gpx(
        from entries: [TickLogEntry],
        trackName: String,
        creator: String = Self.creator
    ) -> String? {
        var body = ""
        for entry in entries {
            guard let latitude = entry.latitude, let longitude = entry.longitude,
                  isValidCoordinate(latitude: latitude, longitude: longitude)
            else { continue }
            body += "      <trkpt lat=\"\(DecimalNotation.fixed(latitude, decimals: 7))\""
            body += " lon=\"\(DecimalNotation.fixed(longitude, decimals: 7))\">"
            if let timestamp = entry.sampleTimestampMillis {
                body += "<time>\(UTCTimestamp.iso8601(epochMillis: timestamp))</time>"
            }
            body += "</trkpt>\n"
        }
        guard !body.isEmpty else { return nil }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="\(creator)" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(escaped(trackName))</name>
            <trkseg>
        \(body)    </trkseg>
          </trk>
        </gpx>

        """
    }

    private static func escaped(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
    // Les comparaisons sont fausses pour NaN et ±∞ : rejetés.
    (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude)
}
