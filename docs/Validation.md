# MacFace AI local validation

## Authentication boundary

1. In the app, Vision produces a demo decision. [LocalAuthentication](https://developer.apple.com/documentation/localauthentication/logging-a-user-into-your-app-with-face-id-or-touch-id) requests system biometric evaluation for app actions.
2. During an unlocked session, a menu command opens the dashboard for user-initiated capture. Capture stops on scene inactivity, navigation away from the workflow, timeout or cancellation.
3. In addition to the preview capsule, an optional nonactivating panel floats above the active app during scans. It has no privileged position over the login window. Apple documents a configurable [lock screen message](https://support.apple.com/en-md/guide/mac-help/mchl8e8b6a34/mac).
4. Apple documents password, Touch ID and Apple Watch for Mac unlock. [Platform SSO](https://support.apple.com/en-is/guide/deployment/dep7bbb05313/1/web/1.0) has separate managed identity requirements. No supported route was identified for a standalone sandboxed app to submit an arbitrary Vision score to unlock a locked session. This build does not attempt system authentication.

## Evidence by phase

Local arm64 Mac, macOS 27.4, Xcode and SDK 27.3, deployment target 14.0. The initial sandboxed build reported malformed responses from swift-plugin-server for State and Observable. The same baseline built outside the command sandbox. No deployed user records were inspected. Review covered source, schema and project settings.

### 1. a8e41aa fix: stabilize macOS face recognition and camera lifecycle

Preserved pending menu bar and login-item work. Fixed late permission callbacks, hidden capture and stale probes. Debug passed. Permission races still need live testing.

`MacFaceAI.xcodeproj/project.pbxproj`, `MacFaceAI/App/AppState.swift`, `MacFaceAI/Camera/CameraEngine.swift`, `MacFaceAI/Camera/CameraService.swift`, `MacFaceAI/ContentView.swift`, `MacFaceAI/MacFaceAIApp.swift`, `MacFaceAI/MenuBar/MenuBarView.swift`, `MacFaceAI/Services/FaceLibrary.swift`, `MacFaceAI/Services/LaunchAtLoginService.swift`, `README.md`

### 2. 25c5d95 fix: correct eye alignment and bound camera capture sessions

Corrected affine transform, added quality gates, interruption handling and timeout. Debug and one XCTest passed. Legacy samples require re-enrollment.

`.gitignore`, `MacFaceAI/Camera/CameraEngine.swift`, `MacFaceAI/Camera/CameraService.swift`, `MacFaceAI/ContentView.swift`, `MacFaceAI/FaceRecognition/FaceAnalyzer.swift`, `MacFaceAI/FaceRecognition/FaceImageProcessor.swift`, `MacFaceAI/FaceRecognition/MatchPolicy.swift`, `MacFaceAI/Models/AppModels.swift`, `MacFaceAITests/AlignmentTests.swift`, `Package.swift`

### 3. 629824e feat: enforce continuous movement checks and paired face matching

Bound matching checks to one sample and tracked movement through final capture. Debug passed. Spoof resistance is unmeasured.

`MacFaceAI/ContentView.swift`, `MacFaceAI/FaceRecognition/FaceAnalyzer.swift`, `MacFaceAI/FaceRecognition/FaceEmbedder.swift`, `MacFaceAI/FaceRecognition/LivenessDetector.swift`, `MacFaceAI/FaceRecognition/MatchPolicy.swift`

### 4. 7c873ec feat: guard profile edits with optional Touch ID and retire the last template key

Added optional Touch ID edit checks and last-key removal. Debug passed. Live Keychain and biometric prompts remain untested.

`MacFaceAI/Authentication/BiometricAuthService.swift`, `MacFaceAI/ContentView.swift`, `MacFaceAI/Services/EncryptedTemplateStore.swift`, `MacFaceAI/Services/FaceLibrary.swift`

### 5. 0747e95 feat: guide camera selection, enrollment and verification with a live status capsule

Added guided setup, camera selection and preview capsule. Debug passed. Window layout and interaction need a visual pass.

`MacFaceAI/Camera/CameraEngine.swift`, `MacFaceAI/Camera/CameraService.swift`, `MacFaceAI/ContentView.swift`, `MacFaceAI/Models/AppModels.swift`

### 6. d45197f feat: expire demo sessions and add diagnostics, login and privacy controls

Added demo expiry, strict turns and diagnostics. Debug passed. Login item registration remains untested.

`MacFaceAI/App/AppState.swift`, `MacFaceAI/ContentView.swift`

### 7. c5dcd75 test: cover capture recovery, liveness, matching and encrypted storage; skip idle inference

Skipped unnecessary rendering and preview embeddings. Signed Debug passed. Debug and Release test runs passed one XCTest and eight Swift Testing cases. Camera and UI state checks use service-level fixtures. No UI automation or physical launch loop was run.

`MacFaceAI/Authentication/BiometricAuthService.swift`, `MacFaceAI/Camera/CameraEngine.swift`, `MacFaceAI/Camera/CameraService.swift`, `MacFaceAI/ContentView.swift`, `MacFaceAI/FaceRecognition/FaceAnalyzer.swift`, `MacFaceAI/FaceRecognition/FaceImageProcessor.swift`, `MacFaceAITests/PipelineTests.swift`

### 8. build: harden local Release signing and document validation limits

Updated `MacFaceAI.xcodeproj/project.pbxproj`, `README.md` and `docs/Validation.md`. Ad hoc Release passed strict signature verification with sandbox and camera entitlements only. The camera description was present. Distribution signing, notarization and installation remain untested.

## Measurements and limitations

One optimized test run took 6.706 ms for 1,000 matcher calls on identical synthetic 768-element probes against one six-sample profile. The entire release test command including compilation used 30.66 s user CPU, 4.68 s system CPU and 623,345,664 bytes peak RSS. These figures exclude live capture and give no biometric accuracy estimate.

[Vision capture quality](https://developer.apple.com/documentation/Vision/selecting-a-selfie-based-on-capture-quality) combines blur, light and other factors. The score cutoff and motion limits are provisional. The demo uses generic image similarity, which can respond to background or lighting. A face-specific Core ML provider needs licensed weights, a distinct template version and evaluation on consented held-out identities. Compare both providers at fixed false-accept rates, track false rejects, failure to acquire, latency and memory by lighting, pose and glasses. No candidate weights or real dataset were available for comparison. No model was downloaded.

Movement checks can reject static images. They cannot identify a phone screen or print reliably, establish identity continuity, or prevent replay. No independent presentation detector is included.

## Hardware sign-off outstanding

Use a separate test account and synthetic profile names. Stop before changing real user data.

- Deny permission, enable it again, cancel while requesting access, disconnect an external camera and retry. Check the camera indicator after closing, switching away, locking and cancellation.
- Verify upright preview and centered capture, enrollment cancellation after partial sampling, success, incorrect-person rejection, two people, low light, glasses, static print, phone and replay. Record outcomes without saving images.
- Exercise every setup step and menu action, minimize and reopen repeatedly, check timeout, Touch ID refusal and success, Keychain persistence and deletion of a disposable test profile. Check launch at login after signing in again.
- Measure CPU and resident memory in Instruments during preview, challenge, matching and idle. Inspect for retained buffers and verify no background capture.
