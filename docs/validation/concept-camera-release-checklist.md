# Concept camera — C15 release checklist

This checklist is the hand-off record for the mobile-only camera path. It does
not claim device performance from simulator or widget tests; the final profile
measurements are recorded per release candidate below.

## Automated evidence

- `flutter test test/camera_capture_persistence_test.dart test/camera_viewfinder_screen_test.dart`
  covers one clean frozen still, independent explicit Refma/system-gallery
  saves, capture metadata, unavailable temporary files, and a retryable
  system-gallery permission failure.
- `flutter analyze` covers the camera persistence boundary and frozen-state
  controls.
- Android `:app:compileDebugKotlin` must validate the MediaStore channel. At
  hand-off it is blocked before C15 code is type-checked by the repository's
  Kotlin 1.8 compiler / resolved Kotlin 2.1 stdlib metadata mismatch; align
  that toolchain and rerun this check before release.
- iOS device `xcodebuild` without signing validates the Photo Library channel
  and the `NSPhotoLibraryAddUsageDescription` declaration.

## Device matrix — complete before release

| Check | iPhone / iOS | Android | Result / build |
| --- | --- | --- | --- |
| Fresh install: camera permission allow, deny, retry/settings |  |  |  |
| No camera / unavailable calibrated module state |  |  |  |
| Reference → overlay mode/flip/opacity → freeze → Continue |  |  |  |
| Freeze → **Save to Refma** → Gallery contains clean still + format/lens/reference metadata |  |  |  |
| Freeze → **Save to phone gallery** → system gallery contains clean still |  |  |  |
| Denied gallery-add permission and low-storage error show an actionable failure and allow retry |  |  |  |
| Background/interruption during preview and frozen state; app returns portrait-first |  |  |  |
| Large Concept / canvas / camera profile run: frame timing and memory recorded |  |  |  |

## Privacy and accessibility audit

- No capture, reference, location, or capture metadata leaves the device.
- System-gallery permission is requested only after the explicit export action;
  Refma save uses only its managed Gallery directory.
- Freeze, both save actions, and Continue have labels/tooltips and do not rely
  on long-press or drag.
- Reduce Motion continues to suppress C13 haptic/animation behaviour; C15 adds
  no fullscreen blur or per-frame disk writes.
