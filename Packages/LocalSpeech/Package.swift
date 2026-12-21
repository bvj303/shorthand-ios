// swift-tools-version: 6.2
import PackageDescription

// A package of its own because FluidAudio's traits can only be turned off from
// a package manifest. Without them it brings in text-to-speech, speaker
// detection and a prebuilt binary that Shorthand doesn't use.
let package = Package(
    name: "LocalSpeech",
    platforms: [.iOS("27.0")],
    products: [.library(name: "LocalSpeech", targets: ["LocalSpeech"])],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
    ],
    targets: [.target(name: "LocalSpeech", dependencies: ["FluidAudio"])]
)
