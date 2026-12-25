// swift-tools-version:6.0
import PackageDescription

// libtorrent has to be built first: scripts/build-deps.sh leaves it in vendor/.
let package = Package(
    name: "Magnetar",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")],
    targets: [
        .target(name: "Lingo"),
        .target(name: "MagnetarUI", dependencies: ["Lingo"]),
        .target(
            name: "TorrentBridge",
            cxxSettings: [
                // The app is given to other people: no path of this computer goes into it.
                .unsafeFlags(["-ffile-prefix-map=\(Context.packageDirectory)/="]),
                .headerSearchPath("../../vendor/include"),
                // Exactly what the library was built with (vendor/lib/pkgconfig/libtorrent-rasterbar.pc): its classes change shape with these.
                .define("TORRENT_ABI_VERSION", to: "100"), .define("TORRENT_USE_OPENSSL"), .define("TORRENT_USE_LIBCRYPTO"), .define("TORRENT_SSL_PEERS"),
                .define("BOOST_ASIO_NO_DEPRECATED"), .define("BOOST_SYSTEM_USE_UTF8"),
                .define("OPENSSL_NO_SSL2"), .define("OPENSSL_NO_SSL3"), .define("OPENSSL_NO_TLS1"), .define("OPENSSL_NO_TLS1_1"), .define("OPENSSL_NO_DTLS1"),
            ],
            linkerSettings: [
                .unsafeFlags(["-Lvendor/lib"]),
                .linkedLibrary("torrent-rasterbar"), .linkedLibrary("datachannel-static"), .linkedLibrary("juice-static"), .linkedLibrary("usrsctp"), .linkedLibrary("boost_charconv"), .linkedLibrary("ssl"), .linkedLibrary("crypto"), .linkedLibrary("c++"),
                .linkedFramework("CoreFoundation"), .linkedFramework("SystemConfiguration"), .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Magnetar",
            dependencies: ["TorrentBridge", "MagnetarUI", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),

        .testTarget(name: "LingoTests", dependencies: ["Lingo"]),
        .testTarget(name: "TorrentBridgeTests", dependencies: ["TorrentBridge"]),
        .testTarget(name: "MagnetarTests", dependencies: ["Magnetar"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
