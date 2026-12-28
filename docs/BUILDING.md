# Building SONORA

SONORA requires macOS and Xcode to generate and build its iOS project. Windows supports source editing and portable script checks, but not XcodeGen, iOS SDK builds, or simulator tests.

## Local macOS setup

Install Xcode 16 or later with the iOS 17 SDK, then install XcodeGen:

```sh
brew install xcodegen
xcodegen generate
xcodebuild -resolvePackageDependencies -project SONORA.xcodeproj -scheme Amp
xcodebuild test -project SONORA.xcodeproj -scheme Amp -destination 'platform=iOS Simulator,name=iPhone 16'
```

The `Amp` scheme and target names remain internal project identifiers. The installed app display name is SONORA. Project target identifiers and app-group settings are documented in the repository README.

## GitHub Actions

The existing iOS workflows run on macOS runners. They build the app and widget, check audio/library behaviors, validate branding assets, package an unsigned development IPA, and optionally run simulator UI tests. CI is the authoritative place to validate an iOS build from Windows-authored changes.

A successful macOS build and device check are still required to verify Xcode project generation, the iOS asset catalog, entitlement provisioning, and cross-version widget behavior. Ad hoc signatures do not grant App Group permissions on a device.
