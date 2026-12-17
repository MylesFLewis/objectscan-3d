# ObjectScan 3D

A native iPhone object-scanning application for exporting physical objects to CAD and 3D-printing workflows.

## Current milestone: v0.0.1

This bootstrap builds a SwiftUI iOS application and checks whether Apple's Object Capture API is supported on the running device. **Scanning, reconstruction, STL/OBJ export and installation are not implemented yet.**

### Build from Windows via GitHub Actions

1. Open the repository's **Actions** tab.
2. Select **iOS Build** and run the workflow, or push a change.
3. Confirm the macOS runner compiles the application.
4. Download the workflow artifact ZIP and extract ObjectScan3D-unsigned.ipa.

The workflow packages an unsigned IPA with the standard Payload directory. It is not directly installable until signed and provisioned. On Windows, try Sideloadly with your own Apple account and connected iPhone. Free provisioning generally expires after seven days. Never upload Apple credentials or signing secrets to this repository. Device installation has not yet been verified.

### Local build with Xcode

On a compatible Mac, install Xcode and XcodeGen:

```bash
brew install xcodegen
xcodegen generate
open ObjectScan3D.xcodeproj
```

### Stack

- SwiftUI and RealityKit (iOS 17+)
- XcodeGen for a text-defined Xcode project
- GitHub Actions macOS runner for CI
- Optional future Unraid backend for mesh conversion and storage

### Planned milestones

- v0.0.2: Camera and Object Capture capability checks
- v0.1.0: Guided photo capture and photogrammetry
- v0.2.0: 3D preview
- v0.3.0: STL / OBJ exports
- Later: calibration, mesh repair, Unraid support and CAD reconstruction

## Privacy

Object capture and reconstruction will be designed to run locally where possible. No scans or photographs are uploaded by this bootstrap.
