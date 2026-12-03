// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Orbit42",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Orbit42", targets: ["Orbit42"]),
        .executable(name: "orbit-cool", targets: ["orbit-cool"]),
    ],
    targets: [
        // Engine + full sphere
        .target(name: "Orbit42Core", path: "Engine/Sources/Orbit42Core", swiftSettings: [.swiftLanguageMode(.v6)]),
        // 12-03 cool42 併進 Orbit42（docs/cool42-merge-plan.md）：SMC 讀寫（C）＋取樣／設定／策略，原樣搬自 cool42
        .target(name: "CSMC", path: "Engine/Sources/CSMC"),
        .target(name: "Cool42Core", dependencies: ["CSMC"], path: "Engine/Sources/Cool42Core",
                swiftSettings: [.swiftLanguageMode(.v5)], linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "Orbit42App", dependencies: ["Orbit42Core", "Cool42Core"], path: "Engine/Sources/Orbit42App", swiftSettings: [.swiftLanguageMode(.v6)]),
        // 12-03 P2：cool42 指令＋風扇守門員（orbit-cool guard 由 App 內建的 LaunchDaemon 以 root 執行；原樣搬自 cool42 的 Sources/cool42）
        .executableTarget(name: "orbit-cool", dependencies: ["Cool42Core"], path: "Engine/Sources/orbit-cool", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "orbit", dependencies: ["Orbit42Core"], path: "Engine/Sources/orbit", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "Orbit42CoreTests", dependencies: ["Orbit42Core"], path: "Engine/Tests/Orbit42CoreTests", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "Cool42CoreTests", dependencies: ["Cool42Core"], path: "Engine/Tests/Cool42CoreTests", exclude: ["Fixtures"], swiftSettings: [.swiftLanguageMode(.v5)]),   // 12-03 搬自 cool42
        .executableTarget(
            name: "Orbit42",
            dependencies: ["Orbit42Core", "Orbit42App"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "Orbit42Tests", dependencies: ["Orbit42"]),
    ]
)
