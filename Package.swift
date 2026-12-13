// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "ComRaid",
  platforms: [
    .iOS(.v15),
  ],
  products: [
    .library(name: "ComRaid", targets: ["ComRaid"]),
    // The Live Activity that draws a timer's countdown. Add it to your Widget Extension only.
    .library(name: "ComRaidWidgets", targets: ["ComRaidWidgets"]),
  ],
  targets: [
    .target(name: "ComRaid", resources: [.copy("PrivacyInfo.xcprivacy")]),
    .target(name: "ComRaidWidgets", dependencies: ["ComRaid"]),
    .testTarget(name: "ComRaidTests", dependencies: ["ComRaid"]),
  ]
)
