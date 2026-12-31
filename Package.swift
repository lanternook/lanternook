// swift-tools-version:5.9
// 仅用于在 macOS / Linux 上单独跑 core-parser 的 Swift 移植测试；iOS App 本身由 XcodeGen + xcodebuild 构建。
// 用法（在仓库根目录）：swift test
// 若想同时跑真机样本测试，把 hipda-next-ng 克隆到本仓库同级目录，或设置 NG_SAMPLES_DIR 指向其 samples/thread_detail。
import PackageDescription

let package = Package(
    name: "HiPDAiOSCoreParser",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.6.0")
    ],
    targets: [
        .target(
            name: "CoreParser",
            dependencies: [.product(name: "SwiftSoup", package: "SwiftSoup")],
            path: "Sources/CoreParser",
            // BlockContentRenderer 依赖 UIKit，只进 iOS App target
            exclude: ["BlockContentRenderer.swift"]
        ),
        .testTarget(
            name: "CoreParserTests",
            dependencies: ["CoreParser", .product(name: "SwiftSoup", package: "SwiftSoup")],
            path: "Tests/CoreParserTests"
        )
    ]
)
