// swift-tools-version:5.9
import PackageDescription

// Готовая сборка transcribe.cpp с Metal: движок GigaAM внутри процесса приложения.
// Чтобы обновить версию, поменяйте URL и контрольную сумму:
//   swift package compute-checksum TranscribeCpp.xcframework.zip
let package = Package(
    name: "TranscribeCppBinary",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "CTranscribe", targets: ["CTranscribe"])
    ],
    targets: [
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
            checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
        )
    ]
)
