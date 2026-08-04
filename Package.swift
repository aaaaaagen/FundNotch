// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FundNotch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "FundNotch", targets: ["FundNotch"]),
        .executable(name: "FundNotchWidgetExtension", targets: ["FundNotchWidgetExtension"])
    ],
    targets: [
        .executableTarget(
            name: "FundNotch",
            resources: [
                .copy("Resources/holdings.json"),
                .copy("Resources/traffic-red.png"),
                .copy("Resources/traffic-yellow.png"),
                .copy("Resources/traffic-green.png")
            ]
        ),
        .executableTarget(
            name: "FundNotchWidgetExtension"
        )
    ]
)
