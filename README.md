# ObjectScan 3D

Native iPhone scanning and CAD export project.

## v0.1.0 — first scanner (device testing pending)

Guided Object Capture, camera permission, on-device photogrammetry, reconstruction progress, local USDZ storage and sharing. Scans are stored in the app Documents/Scans directory. Capture images are retained locally for future processing. Cancelled scans may leave partial files. No server or cloud upload is implemented. STL/OBJ export, calibration and mesh editing are future milestones.

## Build and install

GitHub Actions generates an unsigned IPA using XcodeGen and Xcode on macOS. Download the objectscan3d-ios-unsigned artifact ZIP, extract the IPA and sign/install using Sideloadly on Windows. Keep the same signing account and bundle ID to preserve app data. Free provisioning generally expires after seven days. Never commit signing credentials.

v0.0.1 was successfully launched on the physical iPhone and reported Object Capture support. v0.1.0 requires a new device test.

## First scan

Use a matte, textured object in even lighting. Tap New Scan, Detect object, Start scanning, move slowly around the object and tap Finish scan. Keep the app open during reconstruction. Share the USDZ model when complete.

## v0.2.0 — device testing pending

Adds compact scan library, thumbnails, rename/delete, interactive SceneKit preview with textured/solid/wireframe modes, compact completion screen, photo count and additional scan passes. Existing scan folders are unchanged. Reconstruction remains reduced detail pending device quality support validation. Native iOS share sheet sizing is system controlled.
