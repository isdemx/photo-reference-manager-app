# Camera capability / FOV device matrix

This file is the durable evidence record for C12. It is deliberately kept
separate from the product's focal presets: values are obtained per **actual
capture module** at runtime and are never inferred from a phone marketing name.

## Record contract

Each physical-device run records the following values emitted by
`refma/camera_capabilities`:

| Field | Meaning |
| --- | --- |
| device model | Hardware identifier from the native OS (`uname` on iOS; manufacturer/model on Android). |
| module ID | `AVCaptureDevice.uniqueID` (iOS) or Camera2 camera ID (Android); must match the `camera` plugin module name. |
| source | `AVCaptureDevice.activeFormat.videoFieldOfView` or Camera2 physical sensor/focal metadata. |
| horizontal / vertical FOV | Measured native angle at the module's widest physical focal setting. |
| supported 35 mm-equivalent range | The native physical range, expanded only by the controller's actual zoom range. Values below its lower bound must be unavailable in C13. |
| OS / app build / date | Reproducibility context. |

## Baseline execution records

| Environment | Module result | Supported range | Evidence status |
| --- | --- | --- | --- |
| CI iOS Simulator, Debug, 2026-10-10 | No physical `AVCaptureDevice` module supplied by Simulator. | Unavailable | Build-only: validates the iOS adapter compiles; **not FOV evidence**. |
| Flutter widget test fake module, 2026-10-10 | `camera-id-7`, 73.74° × 53.13°, 24–52 mm native-equivalent. | 24–52 mm; 24–72 mm after verified 1–3× controller zoom. | Contract fixture only: verifies parsing and C13 filtering; **not a physical-device record**. |

## Physical-device sign-off procedure

Before a release that enables C13 lens choices, append one row per tested rear
and front module with the exact emitted record and a screenshot/log captured
from a release/profile build. Confirm the following against the runtime
record, not against a web specification:

1. The module ID matches `CameraDescription.name` shown by the camera plugin.
2. FOV and the 35 mm-equivalent range are non-null and plausible for that
   module; wide values are not copied onto tele/front modules.
3. C13 offers only focal values inside `supportedFilmFocalLengths`; values
   wider than the module are labelled unavailable rather than digitally
   invented.
4. The same device on a new OS/app build is re-recorded if its native camera
   metadata changes.

Until a physical row exists, the UI must remain explicitly uncalibrated. This
is intentional: a simulator or an unverified device table is not photography
calibration evidence.
