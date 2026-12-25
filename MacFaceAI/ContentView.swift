import SwiftUI
import AVFoundation

private enum SetupStep {
    case welcome, permission, camera, enroll, verify, protection, done
}


private enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case faces
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .faces: "Face profiles"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "viewfinder"
        case .faces: "person.crop.rectangle.stack"
        case .settings: "gearshape"
        }
    }
}

private enum CaptureFlow: Equatable {
    case idle
    case enrolling
    case recognizing
}

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @AppStorage("setupComplete") private var setupComplete = false
    @AppStorage("cameraID") private var cameraID = ""
    @AppStorage("floatingScan") private var floatingScan = true
    @AppStorage("scanMetrics") private var scanMetrics = false
    @AppStorage("showCapsule") private var showCapsule = true
    @State private var session: DemoSession?
    @State private var confirmReplacement = false
    @AppStorage("sessionSeconds") private var sessionSeconds = 60
    @AppStorage("strictTurns") private var strictTurns = false
    @State private var setup = SetupStep.welcome
    @State private var verificationTarget: UUID?
    @State private var settingsStore = SettingsStore()
    @State private var library = FaceLibrary(keychain: KeychainStore(service: "com.macfaceai.MacFaceAI"))
    @State private var passwordService = PasswordService(keychain: KeychainStore(service: "com.macfaceai.MacFaceAI"))
    @State private var section: AppSection? = .overview
    @State private var flow = CaptureFlow.idle
    @State private var captureID: UUID?
    @State private var isCameraActive = false
    @State private var profileName = ""
    @State private var enrollmentSamples: [EnrollmentSample] = []
    @State private var lastEnrollmentSampleTime: TimeInterval = -.greatestFiniteMagnitude
    @State private var livenessDetector = LivenessDetector()
    @State private var livenessPhase: LivenessPhase = .waitingForFace
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmation = MatchConfirmation()
    @State private var matchDecision: MatchDecision?
    @State private var statusMessage = ""
    @State private var touchIDMessage = ""
    @State private var isTouchIDRunning = false
    @State private var pendingDelete: FaceProfile?
    @State private var protectedProfiles = true
    @State private var protectionError = ""
    private let protectionStore = KeychainStore(service: "com.macfaceai.MacFaceAI")
    private let protectionAccount = "profiles.requireTouchID"
    @State private var biometricService = BiometricAuthService()
    @State private var hasAppPassword = false
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var passwordConfirmation = ""
    @State private var passwordMessage = ""

    private let enrollmentSampleLimit = 6

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(AppSection.allCases) { item in
                    Label(item.title, systemImage: item.symbol)
                        .tag(Optional(item))
                }
            }
            .navigationTitle("MacFace AI")
            .listStyle(.sidebar)
            .frame(minWidth: 190)
        } detail: {
            Group {
                switch section ?? .overview {
                case .overview:
                    overview
                case .faces:
                    profiles
                case .settings:
                    settings
                }
            }
            .frame(minWidth: 620, minHeight: 520)
        }
        .task(id: session) {
            guard let current = session else { return }
            do { try await Task.sleep(until: current.expires, clock: .continuous) }
            catch { return }
            if session == current { endSession() }
        }
        .onChange(of: scanSignal) { _, signal in
            if let signal { appState.scanPanel.show(signal) }
        }
        .onChange(of: floatingScan) { if !floatingScan { appState.scanPanel.hide() } }
        .onChange(of: sessionSeconds) { endSession() }
        .task(id: captureID) {
            guard let id = captureID else { return }
            do { try await Task.sleep(for: .seconds(flow == .idle ? 90 : 45)) }
            catch { return }
            guard captureID == id else { return }
            finishScan(false, detail: "Camera timed out. Restart when ready.")
            statusMessage = "Camera timed out. Check lighting and start again."
        }
        .tint(.cyan)
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                stopCapture()
                endSession()
                currentPassword = ""
                newPassword = ""
                passwordConfirmation = ""
            }
        }
        .onChange(of: section) { _, destination in
            if isCameraActive && destination != (flow == .enrolling ? .faces : .overview) { stopCapture() }
        }
        .onChange(of: camera.status) { _, status in
            switch status {
            case .denied, .failed:
                statusMessage = camera.dashboardStatus
                finishScan(false, detail: "Camera unavailable. Check the dashboard.")
            default: break
            }
        }
        .onChange(of: camera.frameID) { _, _ in
            processLatestSnapshot()
        }
        .onChange(of: appState.pendingRecognitionCommand) { _, _ in
            handlePendingRecognitionCommand()
        }
        .onAppear {
            refreshProtection()
            handlePendingRecognitionCommand()
        }
        .confirmationDialog(
            "Delete \(pendingDelete?.displayName ?? "this profile")?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Face Profile", role: .destructive) {
                if let profile = pendingDelete {
                    authorizeProfileChange { deleteProfile(profile) }
                }
            }
        } message: {
            Text("The encrypted face template will be removed from this Mac.")
        }
        .onDisappear {
            stopCapture()
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                pageHeader(
                    title: "Face recognition",
                    subtitle: "Private, on-device face matching for this app."
                )

                if !setupComplete { setupGuide }
                if session != nil {
                    HStack {
                        Label("In-app demo active", systemImage: "checkmark.shield")
                        Button("End session") { endSession() }
                    }
                }
                HStack(spacing: 16) {
                    metricCard(title: "Enrolled faces", value: "\(library.profiles.count)", symbol: "person.2")
                    metricCard(title: "Camera", value: camera.status == .running ? "Active" : "Standby", symbol: "camera")
                    metricCard(title: "Successful checks", value: "\(settingsStore.settings.successfulAuthentications)", symbol: "checkmark.shield")
                }

                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Live camera")
                                .font(.headline)
                            Spacer()
                            Circle()
                                .fill(camera.status == .running ? .green : .secondary.opacity(0.45))
                                .frame(width: 8, height: 8)
                            Text(camera.dashboardStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        CameraPreview(session: camera.session)
                            .frame(minHeight: 290)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                            }
                            .overlay(alignment: .top) {
                                statusCapsule
                                    .padding(.top, 12)
                            }
                            .overlay(alignment: .bottomLeading) {
                                if let snapshot = camera.snapshot, snapshot.hasSingleFace {
                                    Label("Face detected", systemImage: "viewfinder")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(.regularMaterial, in: Capsule())
                                        .padding(12)
                                }
                            }

                        if let snapshot = camera.snapshot, let note = snapshot.statusNote {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        measurements
                        Button(isCameraActive ? "Stop camera" : "Start camera") {
                            isCameraActive ? stopCapture() : startPreview()
                        }
                        .buttonStyle(.bordered)
                        .disabled(flow != .idle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 16) {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 12) {
                                Label("Recognize a face", systemImage: "faceid")
                                    .font(.headline)
                                Text("Run an on-device comparison against your enrolled profiles.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if settingsStore.settings.requireLiveness || setup == .verify {
                                    livenessProgress
                                }
                                Button(flow == .recognizing ? "Stop recognition" : "Start recognition") {
                                    flow == .recognizing ? stopCapture() : beginRecognition()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(library.profiles.isEmpty && flow != .recognizing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let decision = matchDecision {
                            matchResult(decision)
                        }

                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Touch ID", systemImage: "touchid")
                                    .font(.headline)
                                Text(biometricService.availability().detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button(isTouchIDRunning ? "Waiting for Touch ID…" : "Verify with Touch ID") {
                                    verifyWithTouchID()
                                }
                                .disabled(isTouchIDRunning || !settingsStore.settings.allowTouchID || !biometricService.availability().isAvailable)
                                if !touchIDMessage.isEmpty {
                                    Text(touchIDMessage)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(width: 270)
                }

                if !statusMessage.isEmpty {
                    Label(statusMessage, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text("This prototype only verifies identity inside MacFace AI. It cannot unlock the macOS login window. Camera-based liveness checks reduce some replay risks but cannot guarantee protection against sophisticated spoofing.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(28)
        }
    }

    private var profiles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                pageHeader(
                    title: "Face profiles",
                    subtitle: "Enroll multiple people. Templates are encrypted and stored locally."
                )

                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        if !setupComplete && setup == .enroll {
                            Label("Step 4 · Register, blink and turn when prompted", systemImage: "person.viewfinder")
                        }
                        Text("Register a face")
                            .font(.headline)
                        Text("Complete the movement check, then face forward for six samples.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack {
                            TextField("Profile name", text: $profileName)
                                .textFieldStyle(.roundedBorder)
                                .disabled(flow == .enrolling)
                            Button(flow == .enrolling ? "Cancel" : "Start registration") {
                                if flow == .enrolling { stopCapture() } else if profileExists {
                                    confirmReplacement = true
                                } else {
                                    authorizeProfileChange { beginEnrollment() }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .confirmationDialog("Replace this profile after successful enrollment?", isPresented: $confirmReplacement) {
                                Button("Replace profile", role: .destructive) {
                                    authorizeProfileChange { beginEnrollment() }
                                }
                            }
                            .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && flow != .enrolling)
                        }
                        if flow == .enrolling {
                            livenessProgress
                            measurements
                            Text(camera.snapshot?.statusNote ?? camera.dashboardStatus)
                            ProgressView(value: Double(enrollmentSamples.count), total: Double(enrollmentSampleLimit))
                            Text("Captured \(enrollmentSamples.count) of \(enrollmentSampleLimit) samples")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            CameraPreview(session: camera.session)
                                .frame(height: 250)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(alignment: .top) {
                                    statusCapsule
                                        .padding(.top, 12)
                                }
                        }
                        if !statusMessage.isEmpty {
                            Text(statusMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let error = library.loadError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }

                VStack(spacing: 10) {
                    if library.profiles.isEmpty {
                        ContentUnavailableView(
                            "No enrolled faces",
                            systemImage: "person.crop.rectangle",
                            description: Text("Register a face to enable local recognition.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        ForEach(library.profiles) { profile in
                            HStack(spacing: 14) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 4) {
                                    if profile.samples.contains(where: { $0.alignmentVersion != 2 }) {
                                        Text("Older alignment · Register again to match").foregroundStyle(.orange)
                                    }
                                    Text(profile.displayName)
                                        .font(.headline)
                                    Text("\(profile.samples.count) samples · Updated \(profile.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(profile.paused == true ? "Resume" : "Pause") {
                                    authorizeProfileChange {
                                        stopCapture()
                                        endSession()
                                        do {
                                            try library.setPaused(profile.paused != true, id: profile.id)
                                            statusMessage = profile.paused == true ? "Profile resumed." : "Profile paused."
                                        } catch { statusMessage = error.localizedDescription }
                                    }
                                }
                                .disabled(isCameraActive || isTouchIDRunning || setup == .verify)
                                Button(role: .destructive) {
                                    pendingDelete = profile
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .labelStyle(.iconOnly)
                                .help("Delete \(profile.displayName)")
                            }
                            .padding(14)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }
            .padding(28)
        }
    }

    private var settings: some View {
        Form {
            pageHeader(title: "Settings", subtitle: "Tune local matching and app appearance.")

            Section("Camera") {
                cameraPicker
                Toggle("Floating scan guidance", isOn: $floatingScan)
                Toggle("Live scan measurements", isOn: $scanMetrics)
                Toggle("Top-center preview status", isOn: $showCapsule)
                Button("Review setup") {
                    setupComplete = false
                    setup = .welcome
                    section = .overview
                }
            }
            Section("Session") {
                Picker("End demo after", selection: $sessionSeconds) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                }
                Toggle("Launch at login", isOn: Binding(
                    get: { appState.launchAtLoginStatus == .enabled },
                    set: { appState.setLaunchAtLogin($0) }
                ))
                Text(appState.launchAtLoginError ?? appState.launchAtLoginStatus.title)
            }
            Section("Diagnostics") {
                Text(camera.dashboardStatus)
                Text("Vision revision \(FaceEmbedder.preferredRevision) · \(library.profiles.count) encrypted profiles")
                if let error = library.loadError { Text(error).foregroundStyle(.orange) }
                Button("Reload saved profiles") { library.reload() }
                Text("If capture stops, reconnect the camera and retry. Use even lighting and avoid glare on glasses.")
            }
            Section("Recognition") {
                Toggle("Require wider head turns", isOn: $strictTurns)
                Text("Disabling movement checks allows a photo to match in demo mode. Enrollment and setup verification always require movement.")
                Toggle("Require blink and head-turn liveness check", isOn: $settingsStore.settings.requireLiveness)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Similarity threshold")
                        Spacer()
                        Text(settingsStore.settings.similarityThreshold, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    }
                    Slider(value: $settingsStore.settings.similarityThreshold, in: 0.50...0.98, step: 0.01)
                    Text("A higher threshold is stricter. Vision feature-print scores are not calibrated for secure account authentication.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Authentication") {
                protectionControl
                Toggle("Allow Touch ID verification in this app", isOn: $settingsStore.settings.allowTouchID)
                LabeledContent("Biometrics", value: biometricService.availability().detail)
                Text("Touch ID authorizes actions inside this app only; macOS controls system login authentication.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("App password") {
                if hasAppPassword {
                    SecureField("Current password", text: $currentPassword)
                }
                SecureField(hasAppPassword ? "New password" : "Password", text: $newPassword)
                SecureField("Confirm password", text: $passwordConfirmation)
                HStack {
                    Button(hasAppPassword ? "Change password" : "Set password") {
                        saveAppPassword()
                    }
                    .disabled(newPassword.isEmpty || passwordConfirmation.isEmpty || (hasAppPassword && currentPassword.isEmpty))
                    if hasAppPassword {
                        Button("Remove password", role: .destructive) {
                            removeAppPassword()
                        }
                        .disabled(currentPassword.isEmpty)
                    }
                }
                if !passwordMessage.isEmpty {
                    Text(passwordMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Only a salted PBKDF2 hash is stored in Keychain. The password is not saved as plain text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Appearance") {
                Picker("Color scheme", selection: $settingsStore.settings.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Privacy") {
                Button("Manage or delete face profiles") { section = .faces }
                Button("Clear local check history") {
                    settingsStore.settings.lastResult = nil
                    settingsStore.settings.successfulAuthentications = 0
                    AuditLogStore().clear()
                    endSession()
                }
                Label("Face analysis and template matching run locally.", systemImage: "iphone.and.lock")
                Label("Encrypted templates are kept in the app's Application Support folder; the encryption key is in Keychain.", systemImage: "lock.doc")
                Text("The recognizer uses Apple's Vision image feature prints. This project does not include an ArcFace Core ML model.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(24)
        .frame(maxWidth: 780)
        .onAppear {
            refreshPasswordStatus()
        }
    }

    private var livenessProgress: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "livephoto")
                Text(livenessPhase.title)
                    .font(.caption.weight(.semibold))
            }
            Text(livenessPhase.instruction)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var cameraPicker: some View {
        Picker("Camera", selection: $cameraID) {
            Text("Automatic").tag("")
            ForEach(CameraEngine.devices, id: \.uniqueID) { device in
                Text(device.localizedName).tag(device.uniqueID)
            }
        }
        .disabled(isCameraActive)
    }

    private var setupGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch setup {
            case .welcome:
                Text("Welcome to MacFace AI").font(.title2.bold())
                Text("Try face matching inside this app. Images stay in memory. Encrypted templates stay on this Mac. A webcam can be fooled by replay. This cannot unlock macOS.")
                Button("Set up this Mac") { setup = .permission }
            case .permission:
                Text("2 · Allow the camera for live analysis").font(.headline)
                Text("If blocked, open System Settings → Privacy & Security → Camera, enable MacFace AI and reopen it.")
                Button("Check camera permission") {
                    Task {
                        if await AVCaptureDevice.requestAccess(for: .video) { setup = .camera }
                    }
                }
            case .camera:
                Text("3 · Choose a camera").font(.headline)
                cameraPicker
                Text(camera.dashboardStatus)
                Button("Continue to registration") { setup = .enroll; section = .faces }
                    .disabled(CameraEngine.devices.isEmpty)
            case .enroll:
                Button("Return to registration") { section = .faces }
            case .verify:
                Text("6 · Verify the new profile").font(.headline)
                Text("Look straight ahead, then follow the movement prompts below.")
                Button("Verify my face") { beginRecognition() }.disabled(isCameraActive)
            case .protection:
                Text("7 · Optional protection").font(.headline)
                protectionControl
                Button("Finish and open dashboard") { setupComplete = true; setup = .done }
                    .disabled(isTouchIDRunning)
            case .done: EmptyView()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var statusCapsule: some View {
        if showCapsule {
            HStack(spacing: 10) {
                if flow != .idle {
                    ProgressView(value: Double(livenessPhase.stepIndex), total: 4)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                    Text(livenessPhase.title)
                } else if let decision = matchDecision {
                    Label(decision.accepted ? "Matched" : "No match",
                          systemImage: decision.accepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(decision.accepted ? Color.mint : Color.orange)
                } else {
                    Label(isCameraActive ? "Preview" : "Standby", systemImage: "viewfinder")
                }
            }
            .font(.caption.bold())
            .foregroundStyle(.cyan)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(.black.opacity(0.86), in: Capsule())
            .overlay(Capsule().stroke(.cyan.opacity(0.35)))
            .animation(.easeInOut(duration: 0.25), value: livenessPhase)
        }
    }

    private func pageHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metricCard(title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(value)
                    .font(.headline)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func matchResult(_ decision: MatchDecision) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    decision.accepted ? "Match found" : "No match",
                    systemImage: decision.accepted ? "checkmark.shield.fill" : "xmark.shield"
                )
                .font(.headline)
                .foregroundStyle(decision.accepted ? .green : .primary)
                if let name = decision.displayName {
                    Text(name)
                        .font(.title3.weight(.semibold))
                }
                Text("Similarity \(decision.similarity, format: .percent.precision(.fractionLength(1)))")
                    .font(.caption.monospacedDigit())
                Text(decision.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch settingsStore.settings.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    private var camera: CameraService { appState.camera }

    @ViewBuilder private var measurements: some View {
        if scanMetrics, flow != .idle, let frame = camera.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                Text("Live measurements").font(.headline)
                HStack {
                    Text("Faces \(frame.facesCount)")
                    Text("Quality \(metric(frame.quality))")
                    Text("Yaw \(metric(frame.yaw)) rad")
                    Text("Eyes \(metric(frame.eyeOpenness))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Text("Eye openness is a ratio. Quality is Vision’s image score.")
                    .font(.caption2)
            }
        }
    }

    private func metric(_ value: Float?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—"
    }

    private var scanSignal: ScanSignal? {
        guard floatingScan, isCameraActive, flow != .idle else { return nil }
        let title = flow == .enrolling ? "Enrollment" : "In-app verification"
        let challenge = flow == .enrolling || setup == .verify || settingsStore.settings.requireLiveness
        if challenge && livenessPhase != .passed {
            let guidance = livenessPhase == .waitingForFace ? camera.snapshot?.statusNote : nil
            return ScanSignal(title: title, detail: guidance ?? livenessPhase.instruction,
                              progress: 0.08 + Double(livenessPhase.stepIndex) * 0.16)
        }
        let fraction = flow == .enrolling ? Double(enrollmentSamples.count) / 6 : Double(confirmation.count) / 3
        let base = challenge ? 0.7 : 0.08
        return ScanSignal(title: title, detail: camera.snapshot?.statusNote ?? "Face forward and hold still.",
                          progress: base + (1 - base) * fraction)
    }

    private func finishScan(_ success: Bool, detail: String) {
        stopCapture()
        if floatingScan {
            appState.scanPanel.show(ScanSignal(title: success ? "Check complete" : "Try again",
                                              detail: detail, progress: 1,
                                              result: success ? .success : .failure))
        }
    }

    private func startPreview() {
        guard !isCameraActive else { return }
        captureID = UUID()
        camera.acquire(deviceID: cameraID, analyze: flow != .idle)
        isCameraActive = true
    }

    private func stopCapture() {
        appState.scanPanel.hide()
        flow = .idle
        captureID = nil
        enrollmentSamples.removeAll()
        if isCameraActive { camera.release() }
        isCameraActive = false
        appState.setRecognitionActive(false)
    }

    private func handlePendingRecognitionCommand() {
        guard let command = appState.pendingRecognitionCommand else { return }
        appState.consume(command)
        switch command.action {
        case .start:
            section = .overview
            beginRecognition()
        case .stop:
            stopCapture()
        }
    }

    private var profileExists: Bool {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.profiles.contains { $0.displayName.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func endSession() {
        session = nil
        matchDecision = nil
        touchIDMessage = ""
        statusMessage = ""
    }

    private func beginEnrollment() {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        stopCapture()
        enrollmentSamples = []
        lastEnrollmentSampleTime = -.greatestFiniteMagnitude
        matchDecision = nil

        endSession()
        livenessDetector = LivenessDetector(turnThreshold: strictTurns ? 0.40 : 0.28)
        livenessPhase = .waitingForFace
        flow = .enrolling
        startPreview()
    }

    private func beginRecognition() {
        guard library.loadError == nil, library.profiles.contains(where: \.canMatch) else {
            statusMessage = library.loadError ?? "Resume a profile or enroll a face before starting recognition."
            appState.setRecognitionActive(false)
            return
        }
        stopCapture()
        matchDecision = nil
        endSession()
        livenessDetector = LivenessDetector(turnThreshold: strictTurns ? 0.40 : 0.28)
        livenessPhase = .waitingForFace
        statusMessage = settingsStore.settings.requireLiveness
            ? "Follow the blink and head-turn instructions."
            : "Keep one face in frame for local matching."
        confirmation = MatchConfirmation()
        flow = .recognizing
        startPreview()
        appState.setRecognitionActive(true)
    }

    private func processLatestSnapshot() {
        guard let snapshot = camera.snapshot else { return }
        if !snapshot.hasSingleFace || snapshot.statusNote != nil { confirmation = MatchConfirmation() }

        if flow != .idle && (flow == .enrolling || setup == .verify || settingsStore.settings.requireLiveness) {
            livenessPhase = livenessDetector.ingest(
                PoseSample(
                    time: snapshot.time,
                    facePresent: snapshot.hasSingleFace,
                    box: snapshot.boundingBox,
                    yaw: snapshot.yaw,
                    pitch: snapshot.pitch,
                    roll: snapshot.roll,
                    eyeOpenness: snapshot.eyeOpenness
                )
            )
            if case .failed(let reason) = livenessPhase {
                statusMessage = reason
                finishScan(false, detail: reason)
                return
            }
            guard livenessPhase == .passed else { return }
        }

        switch flow {
        case .idle:
            break
        case .enrolling:
            captureEnrollmentSample(from: snapshot)
        case .recognizing:
            processRecognitionFrame(snapshot)
        }
    }

    private func captureEnrollmentSample(from snapshot: FaceSnapshot) {
        guard snapshot.hasSingleFace,
              let featurePrint = snapshot.featurePrint,
              let geometry = snapshot.geometry,
              snapshot.time - lastEnrollmentSampleTime >= 0.45 else {
            return
        }
        if let first = enrollmentSamples.first,
           Similarity.cosine(first.featurePrint, featurePrint) < 0.72 {
            statusMessage = "Samples changed too much. Try again in steady light."
            finishScan(false, detail: statusMessage)
            return
        }
        lastEnrollmentSampleTime = snapshot.time
        enrollmentSamples.append(
            EnrollmentSample(
                featurePrint: featurePrint,
                geometry: geometry,
                quality: snapshot.quality ?? 0,
                capturedAt: Date(), alignmentVersion: 2
            )
        )
        guard enrollmentSamples.count >= enrollmentSampleLimit else { return }

        do {
            try library.upsert(displayName: profileName, samples: Array(enrollmentSamples.prefix(enrollmentSampleLimit)))
            statusMessage = "\(profileName.trimmingCharacters(in: .whitespacesAndNewlines)) was enrolled on this Mac."
            if !setupComplete {
                let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
                verificationTarget = library.profiles.first { $0.displayName == name }?.id
                setup = .verify
                section = .overview
            }
            profileName = ""
            finishScan(true, detail: "Profile saved on this Mac.")
        } catch {
            statusMessage = error.localizedDescription
            finishScan(false, detail: "Profile could not be saved.")
        }
    }

    private func processRecognitionFrame(_ snapshot: FaceSnapshot) {
        guard snapshot.hasSingleFace, let feature = snapshot.featurePrint,
              let geometry = snapshot.geometry else { return }
        var decision = MatchPolicy.decide(
            probe: ProbeEmbedding(featurePrint: feature, geometry: geometry),
            profiles: library.profiles,
            threshold: settingsStore.settings.similarityThreshold
        )
        if setup == .verify, decision.accepted, decision.profileID != verificationTarget {
            decision.accepted = false
            decision.profileID = nil
            decision.displayName = nil
            decision.reason = "This face does not match the profile being set up."
        }
        if decision.accepted, let id = decision.profileID,
           !confirmation.accept(id, at: snapshot.time) {
            statusMessage = "Hold still · Confirming \(confirmation.count) of 3"
            return
        }
        if setup == .verify, decision.accepted, decision.profileID == verificationTarget {
            setup = .protection
        }
        matchDecision = decision
        settingsStore.settings.lastResult = LastAuthResult(
            date: Date(),
            success: decision.accepted,
            method: .face,
            detail: decision.accepted ? "Face matched" : "No match",
            similarity: decision.similarity
        )
        if decision.accepted {
            session = DemoSession(seconds: sessionSeconds)
            settingsStore.settings.successfulAuthentications += 1
        }
        statusMessage = decision.reason
        finishScan(decision.accepted, detail: decision.accepted ? "Face verified in MacFace AI." : "Face did not match.")
    }

    private func verifyWithTouchID() {
        guard settingsStore.settings.allowTouchID else { return }
        isTouchIDRunning = true
        touchIDMessage = ""
        Task {
            defer { isTouchIDRunning = false }
            do {
                try await biometricService.authenticate()
                guard NSApp.isActive else { return }
                session = DemoSession(seconds: sessionSeconds)
                touchIDMessage = "Touch ID verified for MacFace AI."
                settingsStore.settings.lastResult = LastAuthResult(
                    date: Date(),
                    success: true,
                    method: .touchID,
                    detail: touchIDMessage,
                    similarity: nil
                )
                settingsStore.settings.successfulAuthentications += 1
            } catch {
                touchIDMessage = error.localizedDescription
                settingsStore.settings.lastResult = LastAuthResult(
                    date: Date(),
                    success: false,
                    method: .touchID,
                    detail: touchIDMessage,
                    similarity: nil
                )
            }
        }
    }

    private func refreshPasswordStatus() {
        do {
            hasAppPassword = try passwordService.hasPassword()
        } catch {
            passwordMessage = "Could not read the app password from Keychain: \(error.localizedDescription)"
        }
    }

    private func saveAppPassword() {
        do {
            if hasAppPassword {
                try passwordService.change(
                    old: currentPassword,
                    new: newPassword,
                    confirmation: passwordConfirmation
                )
            } else {
                try passwordService.create(password: newPassword, confirmation: passwordConfirmation)
            }
            currentPassword = ""
            newPassword = ""
            passwordConfirmation = ""
            passwordMessage = hasAppPassword ? "App password changed." : "App password set."
            refreshPasswordStatus()
        } catch {
            passwordMessage = error.localizedDescription
        }
    }

    private func removeAppPassword() {
        do {
            guard try passwordService.verify(currentPassword) else {
                passwordMessage = "The current app password is incorrect."
                return
            }
            try passwordService.delete()
            currentPassword = ""
            newPassword = ""
            passwordConfirmation = ""
            hasAppPassword = false
            passwordMessage = "App password removed."
        } catch {
            passwordMessage = error.localizedDescription
        }
    }

    private var protectionControl: some View {
        VStack(alignment: .leading) {
            Toggle("Require Touch ID to edit profiles", isOn: Binding(
                get: { protectedProfiles },
                set: { value in
                    authorizeProfileChange(force: true) {
                        do {
                            try protectionStore.set(Data([value ? 1 : 0]), account: protectionAccount)
                            refreshProtection()
                        } catch { protectionError = error.localizedDescription }
                    }
                }
            ))
            .disabled(isTouchIDRunning)
            Text("If enabled, editing profiles or turning off protection requires Touch ID.")
                .font(.caption)
            if !protectionError.isEmpty { Text(protectionError).foregroundStyle(.orange) }
        }
    }

    private func refreshProtection() {
        do {
            protectedProfiles = try protectionStore.data(account: protectionAccount).map { $0 != Data([0]) } ?? false
            protectionError = ""
        } catch {
            protectedProfiles = true
            protectionError = error.localizedDescription
        }
    }

    private func authorizeProfileChange(force: Bool = false, action: @escaping @MainActor () -> Void) {
        guard !isTouchIDRunning else { return }
        refreshProtection()
        guard protectionError.isEmpty else { statusMessage = protectionError; return }
        guard protectedProfiles || force else { action(); return }
        let origin = section
        isTouchIDRunning = true
        Task {
            defer { isTouchIDRunning = false }
            do {
                try await biometricService.authenticate()
                guard section == origin, NSApp.isActive else {
                    statusMessage = "Return to MacFace AI and retry."
                    return
                }
                action()
            } catch {
                protectionError = error.localizedDescription
                statusMessage = protectionError
            }
        }
    }

    private func deleteProfile(_ pendingDelete: FaceProfile) {
        do {
            stopCapture()
            endSession()
            try library.delete(id: pendingDelete.id)
            matchDecision = nil
            settingsStore.settings.lastResult = nil
            statusMessage = "Deleted \(pendingDelete.displayName)'s face profile."
        } catch {
            statusMessage = "Could not delete the profile: \(error.localizedDescription)"
        }
        self.pendingDelete = nil
    }
}
