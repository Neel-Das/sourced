// swift-tools-version: 6.0
import PackageDescription

/// Search, ranking and paper reading, run on the phone instead of a server.
let package = Package(
    name: "SearchEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SearchEngine", targets: ["SearchModels", "PaperSources", "SearchPipeline", "PaperWriting", "EvidenceMap"]),
    ],
    targets: [
        .target(name: "SearchModels"),
        .target(name: "PaperSources", dependencies: ["SearchModels"]),
        .target(name: "SearchPipeline", dependencies: ["SearchModels"]),
        .target(name: "PaperWriting", dependencies: ["SearchModels"]),
        .target(name: "EvidenceMap", dependencies: ["SearchModels", "PaperSources", "SearchPipeline"]),
        .testTarget(name: "EvidenceMapTests", dependencies: ["EvidenceMap"]),
        .testTarget(name: "PaperSourcesTests", dependencies: ["PaperSources"],
                    resources: [.copy("Fixtures")]),
        .testTarget(name: "SearchPipelineTests", dependencies: ["SearchPipeline"],
                    resources: [.copy("Fixtures")]),
        .testTarget(name: "PaperWritingTests", dependencies: ["PaperWriting"],
                    resources: [.copy("Fixtures")]),
    ]
)
