# MacFace AI

MacFace AI is a macOS app prototype for local face enrollment and recognition. It uses Apple's Vision framework to analyze camera frames and compare face feature prints. Touch ID can protect profile edits. The existing app password can be managed separately and does not authorize profile edits.

> **Prototype notice:** MacFace AI does not unlock or replace the macOS login window. Face matching scores are not calibrated for secure account authentication, and camera-based liveness checks cannot guarantee protection against sophisticated spoofing.

## Features

- Enroll a face from multiple camera samples and recognize it locally.
- Use a liveness prompt during enrollment and recognition.
- Optionally verify with Touch ID or configure an app-specific password.
- Adjust the face-match similarity threshold and app appearance.
- Keep encrypted face templates on the Mac, with the encryption key stored in Keychain.
- Use the menu bar to open the dashboard, start or stop recognition, and optionally enable launch at login.

Starting recognition from the menu bar opens the dashboard, where camera access and the existing recognition flow are managed. Enabling launch at login is an explicit user action; macOS may also require approval in Login Items settings.

Face analysis uses Apple's Vision image feature prints; this project does not include an ArcFace Core ML model. Camera analysis, feature extraction, and template matching run on-device.

## Requirements

- Apple Silicon with macOS 14 or later
- Xcode with Swift 6 (checked with Xcode 27.3)
- A Mac camera for face enrollment and recognition
- Touch ID hardware for Touch ID verification (optional)

## Build and run

1. Open `MacFaceAI.xcodeproj` in Xcode.
2. Select the **MacFaceAI** scheme and a Mac destination.
3. Build and run the app.
4. Allow camera access when prompted to use face enrollment and recognition.

You can also build from Terminal:

```sh
xcodebuild -project MacFaceAI.xcodeproj -scheme MacFaceAI -configuration Debug build
```

## Privacy and storage

Face processing and matching are performed locally. Encrypted face templates are stored in the app's Application Support directory, and the encryption key is stored in Keychain. The app requests camera access for live face analysis. Touch ID uses macOS LocalAuthentication and authorizes actions inside this app only.

## Local validation build

Use a stable signing identity when testing existing Keychain access. The following ad hoc build is for local evaluation. To avoid touching existing data, use a separate macOS test account.

```sh
swift test
swift test -c release
xcodebuild -project MacFaceAI.xcodeproj -scheme MacFaceAI -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY=- build
open build/Build/Products/Release/MacFaceAI.app
```

For login-item testing, copy the app into Applications using Finder without replacing an existing installation. Open it there and use Settings → Launch at login. Check System Settings → General → Login Items if macOS requests approval.

Start at Overview. Grant camera permission, choose a device, enter a new profile name and follow the blink and turn prompts. Face forward again for six samples, verify the new profile and optionally protect profile changes with Touch ID. Use Settings → Review setup to repeat. If permission is denied, enable MacFace AI in System Settings → Privacy & Security → Camera and reopen the app.

**Existing profiles** retain their encrypted data. A corrected crop centers the eyes before generating the feature print. Earlier samples lack an alignment version and are excluded from matching. Test with a new name first. Reusing a name and confirming replacement overwrites that profile after successful enrollment. Deleting the last profile also attempts to delete the template key. Deletion cannot erase backups or guarantee physical erasure on SSDs. Clear check history separately in Settings. No camera frames are written by the pipeline.

The optional Touch ID setting gates profile edits in the UI. The key itself is accessible to the app while the Keychain is available. Losing Touch ID access with protection enabled can block further edits. Demo sessions grant no system privileges and expire on inactivity of the app or at the selected time limit. The existing multi-profile library shares one encrypted database and one key. It provides no per-person security isolation.

See [validation notes and remaining tests](docs/Validation.md).

## Scan guidance and profile controls

- Choose **Floating scan guidance** in the menu bar or Camera settings. During a scan, a click-through panel appears near the top of the active display. A ring tracks challenge and capture progress. Results disappear after two seconds. The panel hides when the app becomes inactive.
- Enable **Live scan measurements** in Camera settings to inspect the number of faces, Vision quality, yaw in radians and eye openness during verification or enrollment. These measurements are transient.
- In **Face profiles**, choose **Pause** to exclude a profile from matching while retaining its encrypted samples. **Resume** restores eligibility. The same optional Touch ID check applies to these edits. Re-enrolling under an existing name replaces that record with an active profile.
- Verification requires three consecutive accepted probes for the same profile. Invalid frames, a change of candidate or a gap over one second reset progress. This consistency rule has no measured spoof-resistance or accuracy guarantee.
