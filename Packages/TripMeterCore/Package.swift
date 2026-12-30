// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TripMeterCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TripMeterCore", targets: ["TripMeterCore"]),
        .executable(name: "tripmeter-conformance", targets: ["tripmeter-conformance"]),
    ],
    targets: [
        // Domaine pur : aucun import Apple hors Foundation, compilable sous Linux.
        .target(name: "TripMeterCore"),
        // Banc de conformité Android/iOS : lit scénarios et traces de référence.
        .target(name: "ConformanceKit", dependencies: ["TripMeterCore"]),
        .executableTarget(name: "tripmeter-conformance", dependencies: ["ConformanceKit"]),
        .testTarget(
            name: "TripMeterCoreTests",
            dependencies: ["TripMeterCore", "ConformanceKit"]
        ),
    ]
)
