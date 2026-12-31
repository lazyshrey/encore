// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Encore",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Encore", targets: ["Encore"])],
    targets: [
        // Codec libraries, vendored unchanged from Blue Bloom (see licenses/)
        .target(name: "CLDAC", path: "Sources/CLDAC",
                exclude: ["LICENSE", "NOTICE", "VERSION",
                          "src/bitalloc_ldac.c", "src/bitalloc_sub_ldac.c", "src/encode_ldac.c", "src/func_fixp_ldac.c",
                          "src/ldacBT_api.c", "src/ldacBT_internal.c", "src/ldaclib_api.c", "src/mdct_fixp_ldac.c",
                          "src/mdct_ldac.c", "src/memory_ldac.c", "src/pack_ldac.c", "src/quant_fixp_ldac.c",
                          "src/quant_ldac.c", "src/setpcm_fixp_ldac.c", "src/setpcm_ldac.c", "src/sigana_fixp_ldac.c",
                          "src/sigana_ldac.c", "src/tables_ldac.c", "src/tables_sigproc_fixp_ldac.c", "src/tables_sigproc_ldac.c"],
                publicHeadersPath: "include",
                cSettings: [.headerSearchPath("."), .headerSearchPath("inc"), .headerSearchPath("abr/inc"), .unsafeFlags(["-O2", "-w"])]),
        // -ffp-contract=off keeps the bitstream identical to the reference encoder
        .target(name: "CLHDC", path: "Sources/CLHDC",
                exclude: ["LICENSE", "LICENSE.kissfft", "VERSION"],
                publicHeadersPath: "public",
                cSettings: [.headerSearchPath("."), .headerSearchPath("include"), .unsafeFlags(["-O2", "-ffp-contract=off", "-w"])]),
        .target(name: "CSBC", path: "Sources/CSBC", publicHeadersPath: "include",
                cSettings: [.headerSearchPath("."), .headerSearchPath("encoder/include"), .unsafeFlags(["-O2", "-w"])]),
        // Bluetooth streaming engine from Blue Bloom, plus Encore's control link
        .target(name: "Engine", dependencies: ["CLDAC", "CLHDC", "CSBC"], path: "Sources/Engine",
                publicHeadersPath: "include",
                cSettings: [.headerSearchPath("."), .unsafeFlags(["-O2"])],
                linkerSettings: ["Foundation", "IOBluetooth", "AVFoundation", "CoreAudio", "AudioToolbox", "CoreWLAN", "IOKit"].map { .linkedFramework($0) }),
        // Wire format and device model: no UI, no Bluetooth, fully testable
        .target(name: "EncoreCore", path: "Sources/EncoreCore"),
        .executableTarget(name: "Encore", dependencies: ["Engine", "EncoreCore"], path: "Sources/Encore",
                          swiftSettings: [.swiftLanguageMode(.v5)],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-ObjC"])]),
        .testTarget(name: "EncoreCoreTests", dependencies: ["EncoreCore"], path: "Tests/EncoreCoreTests"),
    ]
)
