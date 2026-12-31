// swift-tools-version: 6.0

import Foundation
import PackageDescription

let package = Package(
  name: "Tinyasr",
  platforms: [.iOS("15.1")],
  products: [
    .library(name: "Tinyasr", targets: ["Tinyasr"]),
  ],
  dependencies: [
    .package(name: "ReactNative", path: "../../../../xcframeworks"),
    .package(name: "React-GeneratedCode", path: "../../../ios"),
  ],
  targets: [
    .target(
      name: "Tinyasr",
      dependencies: [
        "TinyasrCore",
        .product(name: "ReactHeaders", package: "ReactNative"),
        .product(name: "ReactNativeHeaders", package: "ReactNative"),
        .product(name: "ReactNativeDependenciesHeaders", package: "ReactNative"),
        .product(name: "ReactAppHeaders", package: "React-GeneratedCode"),
      ],
      path: ".",
      exclude: ["example", "node_modules", "ios/TinyasrCore.xcframework"].filter {
        FileManager.default.fileExists(atPath: "\(Context.packageDirectory)/\($0)")
      },
      sources: ["ios"],
      publicHeadersPath: "ios/include",
      cxxSettings: [
        .define("DEBUG", .when(configuration: .debug)),
        .define("NDEBUG", .when(configuration: .release)),
      ],
      linkerSettings: [
        .linkedLibrary("z"),
        .linkedFramework("AVFoundation"),
        .linkedFramework("AudioToolbox"),
        .linkedFramework("CoreMedia"),
      ]
    ),
    .binaryTarget(name: "TinyasrCore", path: "ios/TinyasrCore.xcframework"),
  ],
  cxxLanguageStandard: .cxx20
)
