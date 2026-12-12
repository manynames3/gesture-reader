# Gesture Reader for Apple platforms

These are native development builds for iOS/iPadOS 17+ and macOS 14+. The public 1.3.0 Mac DMG is the separate Electron edition. There is no App Store or TestFlight release yet.

## Build

Open `apple/GestureReader.xcodeproj` in Xcode. Choose **GestureReader-iOS** and an iPhone/iPad simulator or **GestureReader-Mac** and My Mac, then Run. Device builds require an authorized signing team and provisioned device. If building your own copy, change the team and bundle identifier on both targets. No external packages are required. After adding source files, regenerate the checked-in project with `xcodegen generate --spec apple/project.yml` from the repository root.

## Read

Choose PDFs with **+**. Tap a title to open it. The reader fits one page at a time. Use the arrows or keyboard to navigate, the bookmark icon to save the current page, the sliders to jump, search or choose a gesture, and the expand button to hide the title bar. Removal deletes the app copy only.

**Gestures** requests video only. Face the screen while the app learns your neutral position. Tilt right to advance and left to return. Move back to center between turns. For palm mode, swipe sideways with an open hand, then let it settle near center or lower it out of view. The same button switches the camera off. Settings pauses capture and lets you change the default 8° threshold, mode and direction.

## Design and limitations

- SwiftUI handles navigation and settings. PDFKit renders, searches and unlocks documents. A document picker grants read access for import. CryptoKit hashes copies; each PDF has a separate atomic JSON reading record in Application Support, excluded from backups.
- AVFoundation captures frames on a serial queue. Vision estimates roll from the eye line or tracks hand joints. The native detector uses different measurements from MediaPipe, so browser recognition numbers are not evidence for Apple devices. Physical recognition, permission behavior and accessibility still need device testing.
- This preview uses the default camera and does not include the Electron edition’s camera picker, preview, thumbnail sidebar, printing or two-page layouts. Each app has an independent library. There is no network backend.

## Local checks

From the repository root on a Mac:

```sh
xcrun swiftc -target arm64-apple-macos14.0 apple/Shared/Detector.swift apple/Shared/Library.swift apple/Tests/Checks.swift -o /tmp/gesture-reader-checks
/tmp/gesture-reader-checks
```

Checks exercise repeated tilts, opposite swipes, tracking loss, synthetic quiet reading, import, deduplication, progress, bookmarks and removal with the 120-page fixture. Debug builds can import and open a test PDF at launch with the `GR_TEST_PDF` environment variable pointing to a file inside the app sandbox. This hook is absent from Release builds.

Never commit provisioning profiles, signing keys or device-specific packages. A development signature is not a public distribution signature.
