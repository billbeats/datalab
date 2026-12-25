// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DataLab",
    platforms: [.macOS("26.0")],
    targets: [
        // LAME, the MP3 encoder: header here, library in Vendor/lame.
        .target(name: "CLame", linkerSettings: [
            .unsafeFlags(["-L\(Context.packageDirectory)/Vendor/lame"]), .linkedLibrary("mp3lame"), .linkedLibrary("mpg123"),
        ]),
        // libkeyfinder, the key detector from the Mixxx DJ app (GPL 3), using Accelerate in place of FFTW.
        .target(name: "CKeyFinder", linkerSettings: [.linkedFramework("Accelerate")]),
        .target(name: "DataLabCore", dependencies: ["CLame", "CKeyFinder"]),
        .executableTarget(name: "DataLab", dependencies: ["DataLabCore"]),
        .testTarget(name: "DataLabCoreTests", dependencies: ["DataLabCore"]),
    ],
    cxxLanguageStandard: .cxx14
)
