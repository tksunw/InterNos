// State machine wiring the pipeline: hotkey ↓ → record+stream → hotkey ↑ → finalize → insert.
// Fail-loud policy (PRD F4a/§9): any failure surfaces in the status icon + error sound and
// inserts nothing; on insertion failures the transcript is left on the clipboard so it isn't lost.
//
// Lifecycle invariants (build-and-repair IR-001…IR-004):
// - Insertions are serialized in recording order via `insertionChain`, even when
//   transcriptions finish out of order.
// - A superseded utterance (a newer recording started) may still insert, but must not
//   touch the icon, indicator, or sounds owned by the newer one (`uiOwner`).
// - Pause bumps `pauseEpoch`: work from an earlier epoch can never reach the inserter.
//   A transcript that completed before cancellation is preserved on the clipboard
//   without being injected.
// - The paste target is the app frontmost when recording stopped; TextInserter refuses
//   to paste if a different app is frontmost at insertion time.

import AppKit
import AVFoundation

@MainActor
final class DictationController {
    enum State: Equatable {
        case settingUp
        case idle
        case recording
        /// Command mode (v2): recording a spoken instruction for the captured selection.
        case commandRecording
        case finalizing
        case paused
        case setupFailed
    }

    private let hotkey: any HotkeyMonitoring
    private let recorder: any RecordingSource
    private let engine: any TranscriptionProviding
    private let inserter: any TextInserting
    private let statusItem: any StatusPresenting
    private let indicator: any IndicatorPresenting
    private let pipeline: any TranscriptProcessing
    /// Shared with the Settings window; nil in tests that inject processingSettings.
    private let customizations: CustomizationStore?
    private let processingSettings: @MainActor () -> ProcessingSettings
    private let playSound: @MainActor (String) -> Void
    private let frontmostPID: @MainActor () -> pid_t?
    private let onboardingPresenter: (@MainActor (_ needsRestart: Bool, _ onFinished: @escaping () -> Void) -> Void)?
    // Command mode (v2): selection capture, on-device transform, availability check.
    private let transformer: any TextTransforming
    private let selectionProvider: @MainActor () -> (text: String, pid: pid_t)?
    private let commandModeAvailable: @MainActor () -> Bool
    /// How long after command recording starts a cancel still counts as a slow
    /// shortcut and stays silent. Past it the user has been speaking, and a
    /// stray key or click that ends the recording has to say so.
    /// ponytail: one second is a guess at "slow shortcut" versus "mid-instruction".
    private let quietCancelWindow: Duration
    private var commandRecordingStarted: ContinuousClock.Instant?
    /// Selection captured when the command key went down; consumed on completion.
    private var commandContext: (selection: String, target: pid_t)?
    /// Why the current command-key hold couldn't start command mode; shown on release.
    private var pendingCommandFailure: String?
    /// The dictation that owned the UI and was still finalizing when a command
    /// recording took over, so a canceled command can hand the UI back. Cleared
    /// when that dictation completes.
    private var finalizingBeforeCommand: Int?
    private lazy var settingsWindow = SettingsWindowController()
    private lazy var onboarding = OnboardingWindowController()

    /// Last completed transcript, memory only (feature 2). Never persisted.
    let volatileStore = VolatileTranscriptStore()
    /// Last successful insertion, for the "scratch that" voice undo (v2).
    /// One-shot: consumed by a scratch, replaced by the next insertion.
    private(set) var lastInsertion: (characterCount: Int, target: pid_t?)?
    /// ponytail: backspace-count cap for scratch-that; per-character key events get
    /// slow past this. Raise if long-dictation scratching turns out to matter.
    static let maxScratchCharacters = 2000
    /// Most recent frontmost app that isn't Internos: the target for Paste Last
    /// Dictation, so opening the status menu can't redirect the paste to us.
    var lastExternalFrontmostPID: pid_t?
    private var workspaceObserver: NSObjectProtocol?

    /// The running app's controller, for App Intents (the system calls them
    /// in-process, with no route to AppDelegate's instance). Set by AppDelegate only.
    static weak var current: DictationController?

    private(set) var state: State = .settingUp
    /// The audio format of the ready pipeline and the language it is for. Kept
    /// as a pair and handed to every transcription together.
    private var analyzer: (format: AVAudioFormat, locale: Locale)?
    /// The recording in progress (dictation or command instruction) and the
    /// language it was started in.
    private var utterance: (task: Task<String, Error>, localeIdentifier: String)?
    // Bumped on every recording start, never rewound: names one utterance.
    private var utteranceGeneration = 0
    // The utterance whose completion may touch the icon/indicator/sounds: the
    // newest recording (rapid re-press supersedes the older one), or the
    // dictation a canceled command recording handed the UI back to.
    private var uiOwner = 0
    // Bumped on pause; completions from an earlier epoch are suppressed entirely.
    private var pauseEpoch = 0
    // FIFO insertion order: each finalization awaits the previous one before inserting.
    private var insertionChain: Task<Void, Never>?
    private var pipelineReady = false
    private var tapFailed = false
    // The tap survives locale re-initialization; it must be created only once.
    private var hotkeyStarted = false
    /// Locale the latest setup attempt was for, whether it is ready, still in
    /// flight, or failed (v2 multi-language). A pick that differs starts a new one.
    private var setupLocaleIdentifier: String?
    /// Bumped on every language change; a setup from an earlier one is abandoned.
    private var setupGeneration = 0
    /// The pause began mid-setup and that setup has not failed since.
    private var pausedDuringSetup = false

    init(
        hotkey: any HotkeyMonitoring = HotkeyMonitor(),
        recorder: any RecordingSource = AudioRecorder(),
        engine: any TranscriptionProviding = TranscriptionEngine(),
        inserter: any TextInserting = TextInserter(),
        statusItem: any StatusPresenting = StatusItemController(),
        indicator: any IndicatorPresenting = RecordingIndicator(),
        pipeline: any TranscriptProcessing = TranscriptPipeline(
            cleaner: SmartCleanupCoordinator(cleaner: FoundationModelCleaner()),
            s1Cleaner: SmartCleanupCoordinator(cleaner: S1MiniCleaner(), profile: .s1mini)),
        customizations: CustomizationStore? = nil,
        processingSettings: (@MainActor () -> ProcessingSettings)? = nil,
        playSound: (@MainActor (String) -> Void)? = nil,
        frontmostPID: (@MainActor () -> pid_t?)? = nil,
        onboardingPresenter: (@MainActor (Bool, @escaping () -> Void) -> Void)? = nil,
        transformer: any TextTransforming = CommandTransformCoordinator(transformer: FoundationModelTransformer()),
        selectionProvider: (@MainActor () -> (text: String, pid: pid_t)?)? = nil,
        commandModeAvailable: (@MainActor () -> Bool)? = nil,
        quietCancelWindow: Duration = .seconds(1)
    ) {
        self.hotkey = hotkey
        self.recorder = recorder
        self.engine = engine
        self.inserter = inserter
        self.statusItem = statusItem
        self.indicator = indicator
        self.pipeline = pipeline
        // Tests inject processingSettings; the app snapshots the live store + mode.
        let store = customizations
        self.customizations = store
        self.processingSettings = processingSettings ?? {
            guard let store else { return ProcessingSettings() }
            // The mode as set. `endUtterance` narrows it to what the utterance's
            // own language supports; gating here on the live setting as well could
            // only ever switch cleanup off for a language that does support it.
            // Spelling is gated on the live locale here as well, so the matcher's
            // triggers are normalized only when the text will be. `endUtterance`
            // re-gates both on the utterance's own locale.
            let settings = AppSettings.shared
            var snapshot = store.processingSnapshot(
                cleanupMode: settings.cleanupMode,
                spelling: settings.spellingConvention.effective(forLocaleIdentifier: settings.recognitionLocale))
            snapshot.cleanupEngine = settings.cleanupEngine
            return snapshot
        }
        self.playSound = playSound ?? { name in
            guard AppSettings.shared.playSounds else { return }
            NSSound(named: name)?.play()
        }
        self.frontmostPID = frontmostPID ?? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        self.onboardingPresenter = onboardingPresenter
        self.transformer = transformer
        self.selectionProvider = selectionProvider ?? { TextInserter.accessibilitySelectedText() }
        self.commandModeAvailable = commandModeAvailable ?? { CleanupAvailability.isAvailable }
        self.quietCancelWindow = quietCancelWindow
        // The keys the inserter posts (a paste, backspaces) are Internos's own,
        // not the user turning a command-key hold into a shortcut.
        inserter.willPostKeyPresses = { [hotkey] in hotkey.ownKeyPresses($0) }
        statusItem.onErrorDismissed = { [weak self] in self?.handleLocaleChangeIfNeeded() }
    }

    func start() async {
        statusItem.onTogglePause = { [weak self] in self?.togglePause() }
        statusItem.onOpenSettings = { [weak self] in self?.openSettings() }
        statusItem.onOpenSetup = { [weak self] in self?.showOnboarding() }
        statusItem.onCopyLast = { [weak self] in self?.copyLastDictation(raw: false) }
        statusItem.onCopyLastRaw = { [weak self] in self?.copyLastDictation(raw: true) }
        statusItem.onPasteLast = { [weak self] in self?.pasteLastDictation() }
        statusItem.onClearLast = { [weak self] in self?.volatileStore.clear() }
        statusItem.recoveryState = { [weak self] in
            guard let value = self?.volatileStore.current else { return RecoveryMenuState() }
            return RecoveryMenuState(
                hasTranscript: true,
                hasDistinctRaw: value.cleanupApplied && value.raw != value.final)
        }
        trackExternalFrontmostApplication()
        // Delivered on the main thread by AudioRecorder; assumeIsolated satisfies Swift 6.
        recorder.onLevel = { [weak self] level in
            MainActor.assumeIsolated { self?.indicator.pushLevel(level) }
        }

        // Starts Sparkle's scheduler (and runs the one-time legacy-preference
        // migration). No network call happens without user consent.
        _ = UpdateController.shared

        // A chosen S1-mini model loads now rather than under the first dictation:
        // its first load after an app update compiles Metal shaders (about 5 s,
        // measured 2026-12-05), longer than the cleanup deadline.
        pipeline.prepare(settings: processingSettings())

        let selected = TranscriptionEngine.selectedLocale
        let modelInstalled = await engine.modelStatus(locale: selected) == .installed
        if PermissionsService.allGranted && modelInstalled {
            await initializePipeline(locale: selected)
        } else {
            // First run (or a permission was revoked): walk the user through setup.
            setupLocaleIdentifier = selected.identifier
            statusItem.setState(.disabled)
            showOnboarding()
        }
    }

    /// `locale`: the language this setup is for. A caller that has just checked
    /// one (its model is installed) passes that one, not whatever is selected by
    /// the time this runs.
    func initializePipeline(locale: Locale = TranscriptionEngine.selectedLocale) async {
        guard !pipelineReady else { return }
        // A change while the model calls are in flight starts a newer setup, and
        // this one must not finish over it.
        let generation = setupGeneration
        let format: Result<AVAudioFormat, Error>
        do {
            try await engine.ensureModel(locale: locale)
            format = .success(try await engine.analyzerFormat(locale: locale))
        } catch {
            format = .failure(error)
        }
        // Superseded by a newer language pick, or beaten to it by another call
        // (the setup window finished while this ran). The winner's language is
        // the one on record, so a later pick is compared against what is loaded.
        guard generation == setupGeneration, !pipelineReady else { return }
        setupLocaleIdentifier = locale.identifier
        switch format {
        case .success(let format):
            analyzer = (format, locale)
        case .failure(let error):
            Log.error("model setup failed: \(error)")
            enterSetupFailed()
            return
        }

        hotkey.onKeyDown = { [weak self] in self?.hotkeyDown() }
        hotkey.onKeyUp = { [weak self] in self?.hotkeyUp() }
        hotkey.onSecondaryDown = { [weak self] in self?.commandKeyDown() }
        hotkey.onSecondaryUp = { [weak self] in self?.commandKeyUp() }
        hotkey.onSecondaryCancel = { [weak self] in self?.commandKeyCancel() }
        if !hotkeyStarted && !hotkey.start() {
            // Input Monitoring granted after launch doesn't reach an existing process;
            // the onboarding window offers a restart in this state.
            Log.error("event tap creation failed — restart needed after Input Monitoring grant")
            tapFailed = true
            enterSetupFailed()
            // Not behind a menu that says paused; the failure icon shows on resume
            // and the setup window is one menu item away.
            if state != .paused { showOnboarding() }
        } else {
            hotkeyStarted = true
            Log.info("ready")
            pipelineReady = true
            statusItem.refreshHotkeyHint()
            // Paused while setup was in flight: stay paused. Resume reads `pipelineReady`.
            guard state != .paused else { return }
            rest(in: .idle, icon: .idle)
        }
    }

    /// The one way into a resting state. A language picked while a recording, a
    /// finalization, or a pause owned `state` is applied here, so no path back to
    /// rest can forget it.
    private func rest(in resting: State, icon: AppState) {
        statusItem.setState(icon)
        state = resting
        // Setup would replace an error icon at once. A failure is seen first: the
        // status item says when its time is up (`onErrorDismissed`, wired in
        // init), and a dictation started meanwhile stays in the loaded language.
        if icon != .error { handleLocaleChangeIfNeeded() }
    }

    /// A recognition-language change needs a new analyzer format and possibly a new
    /// model asset. Re-initialize; if the model for the new language isn't installed,
    /// the setup window's download step takes over. Never from under a recording,
    /// a finalization, or a pause: those own `state` until they end, and `rest`
    /// calls back here when they do, so the change is deferred, not lost. A setup
    /// already under way for an earlier pick is superseded (`setupGeneration`).
    func handleLocaleChangeIfNeeded() {
        let selected = TranscriptionEngine.selectedLocale
        // A failed event tap needs a relaunch; no language can fix that, and
        // restarting setup would only take the failure indicator down (IR-007).
        guard let current = setupLocaleIdentifier, selected.identifier != current, !tapFailed,
              state == .idle || state == .setupFailed || state == .settingUp else { return }
        Log.info("recognition language changed — reinitializing pipeline")
        beginSetup(for: selected)
    }

    /// Starts setup for `locale` over whatever setup came before it.
    private func beginSetup(for locale: Locale) {
        pipelineReady = false
        setupGeneration += 1
        setupLocaleIdentifier = locale.identifier
        let generation = setupGeneration
        state = .settingUp
        statusItem.setState(.disabled)
        Task {
            let installed = await engine.modelStatus(locale: locale) == .installed
            guard generation == setupGeneration else { return }
            // The same gate as start(): the setup window owns missing permissions
            // as well as a missing model. (A tap that is already running proves
            // the permissions, and keeps this path testable without them.)
            if installed && (hotkeyStarted || PermissionsService.allGranted) {
                await initializePipeline(locale: locale)
            } else if state != .paused {
                showOnboarding()
            }
            // Paused meanwhile: no setup window behind a menu that says paused.
            // Resume starts this setup over.
        }
    }

    /// Persistent failure (IR-007): stays visible until a retry succeeds; never
    /// auto-reverts to an idle icon that would imply a working pipeline.
    private func enterSetupFailed() {
        pipelineReady = false
        // Paused while setup was in flight: stay paused. Resume shows the failure.
        pausedDuringSetup = false
        guard state != .paused else { return }
        rest(in: .setupFailed, icon: .setupFailed)
    }

    private func showOnboarding() {
        let onFinished: () -> Void = { [weak self] in
            guard let self else { return }
            if self.tapFailed {
                Self.relaunch()
            } else {
                Task { await self.initializePipeline() }
            }
        }
        if let onboardingPresenter {
            onboardingPresenter(tapFailed, onFinished)
        } else {
            onboarding.show(needsRestart: tapFailed, onFinished: onFinished)
        }
    }

    /// Relaunches the app (needed when Input Monitoring was granted after the tap failed).
    private static func relaunch() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    // MARK: - hotkey handling (push-to-talk vs toggle)

    func hotkeyDown() {
        guard state != .paused else { return }
        switch AppSettings.shared.mode {
        case .pushToTalk:
            beginUtterance()
        case .toggle:
            toggleDictation()
        }
    }

    /// Mode-independent start/stop, shared by the toggle-mode hotkey and App Intents.
    /// Returns false when nothing happened: the state can neither start nor stop a
    /// dictation (paused, setting up, command recording), or the recorder failed to start.
    @discardableResult
    func toggleDictation() -> Bool {
        guard state != .paused else { return false }
        if state == .recording {
            endUtterance()
            return true
        }
        beginUtterance()
        return state == .recording
    }

    func hotkeyUp() {
        guard state != .paused, AppSettings.shared.mode == .pushToTalk else { return }
        endUtterance()
    }

    func togglePause() {
        if state == .paused {
            statusItem.isPaused = false
            // Resume implies readiness only when the pipeline actually is (IR-004).
            if pipelineReady {
                rest(in: .idle, icon: .idle)
            } else if pausedDuringSetup {
                // Setup neither finished nor failed under the pause. Start it over
                // for the language selected now: the step that would have opened
                // the setup window stood down while paused.
                beginSetup(for: TranscriptionEngine.selectedLocale)
            } else {
                rest(in: .setupFailed, icon: .setupFailed)
            }
        } else {
            statusItem.isPaused = true
            pausedDuringSetup = state == .settingUp
            state = .paused
            statusItem.setState(.disabled)
            // Suppress every pending finalization and insertion (IR-004): completions
            // from before this point can no longer reach the inserter or the UI.
            pauseEpoch += 1
            abandonRecording()
            pendingCommandFailure = nil
            finalizingBeforeCommand = nil
            indicator.hide()
        }
    }

    /// Stops an in-flight recording (dictation or command) and throws it away.
    private func abandonRecording() {
        if let utterance {
            recorder.stop()
            utterance.task.cancel()
            self.utterance = nil
        }
        commandContext = nil
    }

    private func openSettings() {
        guard let customizations else { return }
        settingsWindow.show(customizations: customizations) { [weak self] in
            self?.hotkey.reloadSettings()
            self?.statusItem.refreshHotkeyHint()
            self?.handleLocaleChangeIfNeeded()
        }
    }

    // MARK: - insertion chain

    /// The one way anything reaches the inserter. FIFO: each link runs only after
    /// the one before it fully completed, even if its own `prepare` (transcription,
    /// cleanup, transform) would have finished first (IR-001). And before `complete`
    /// inserts or deletes, the key events of the previous link have been given
    /// time to land, so that invariant can't be forgotten at a call site.
    private func chainInsertion<Value>(
        after prepare: @escaping @MainActor () async -> Value,
        _ complete: @escaping @MainActor (DictationController, Value) -> Void
    ) {
        let previous = insertionChain
        insertionChain = Task { [weak self] in
            await previous?.value
            let value = await prepare()
            await self?.inserter.settlePendingEvents()
            guard let self else { return }
            complete(self, value)
        }
    }

    // MARK: - last-transcript recovery (feature 2)

    /// Tracks the most recent frontmost application that isn't Internos, via
    /// workspace activation notifications. Status-menu clicks must not make
    /// Internos the paste target.
    private func trackExternalFrontmostApplication() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalFrontmostPID = frontmost.processIdentifier
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            let pid = app.processIdentifier
            Task { @MainActor [weak self] in self?.lastExternalFrontmostPID = pid }
        }
    }

    /// Intentional clipboard operation: replaces the pasteboard, restores nothing.
    private func copyLastDictation(raw: Bool) {
        guard let value = volatileStore.current else { return }
        inserter.preserveOnClipboard(raw ? value.raw : value.final)
        Log.info("last dictation copied (\(raw ? "raw" : "final"))")
    }

    /// User-initiated re-insertion of the stored final value: same serialized
    /// inserter, same Secure Input/Accessibility/target checks, no reprocessing,
    /// and the stored value is kept regardless of outcome.
    func pasteLastDictation() {
        guard let value = volatileStore.current else { return }
        let target = lastExternalFrontmostPID
        let epoch = pauseEpoch
        chainInsertion(after: {}) { controller, _ in
            guard controller.pauseEpoch == epoch else { return }
            do {
                try controller.inserter.insert(value.final, target: target)
                Log.info("last dictation pasted")
                controller.lastInsertion = (value.final.count, target)
                controller.playSound("Purr")
            } catch {
                controller.handleInsertionFailure(error, transcript: value.final)
                controller.statusItem.setState(.error)
                controller.playSound("Basso")
            }
        }
    }

    // MARK: - utterance lifecycle

    func beginUtterance() {
        guard state == .idle || state == .finalizing, let (format, locale) = analyzer else {
            Log.info("keyDown ignored (state not ready for recording)")
            return
        }
        Log.info("recording started")
        // Let the cleanup engine load while the user is still speaking, so a
        // model that was unloaded for idleness is back before the deadline starts.
        var upcoming = processingSettings()
        upcoming.cleanupMode = upcoming.cleanupMode.effective(forLocaleIdentifier: locale.identifier)
        pipeline.prepare(settings: upcoming)
        do {
            let stream = try recorder.start(analyzerFormat: format, deviceUID: AppSettings.shared.inputDeviceUID)
            utteranceGeneration += 1
            uiOwner = utteranceGeneration
            pendingCommandFailure = nil // this dictation owns the feedback now
            let gen = utteranceGeneration
            // Transcription consumes buffers live during the hold; finalize unblocks on
            // release. Partial results drive the live preview (display only).
            let onPartial: @Sendable (String) -> Void = { [weak self] text in
                Task { @MainActor in self?.handlePartial(text, generation: gen) }
            }
            utterance = (Task { [engine] in
                try await engine.transcribe(input: stream, format: format, locale: locale, onPartial: onPartial)
            }, locale.identifier)
            state = .recording
            statusItem.setState(.recording)
            indicator.show(.recording)
            playSound("Pop")
        } catch {
            Log.error("audio start failed: \(error)")
            statusItem.setState(.error)
            indicator.hide()
            playSound("Basso")
        }
    }

    /// Live preview: only the current utterance may paint the indicator, and only
    /// while it's actually on screen (recording/finalizing).
    private func handlePartial(_ text: String, generation: Int) {
        guard generation == uiOwner, state == .recording || state == .finalizing else { return }
        indicator.showPartial(text)
    }

    func endUtterance() {
        guard state == .recording, let (task, localeIdentifier) = utterance else { return }
        utterance = nil
        recorder.stop() // finishes the stream → analyzer sees end of input
        Log.info("recording stopped, finalizing")
        state = .finalizing
        statusItem.setState(.transcribing)
        indicator.show(.transcribing)

        let gen = utteranceGeneration
        let epoch = pauseEpoch
        // The app under the cursor right now is the authoritative paste target (IR-003).
        let target = frontmostPID()
        // Snapshot processing configuration now so a settings edit can't change
        // this transcript halfway through the pipeline. The language is the one
        // this utterance was recorded in, not whatever Settings says by now.
        // Model cleanup is English-only (under English instructions the model
        // translates), so other languages take the deterministic path.
        var settings = processingSettings()
        settings.cleanupMode = settings.cleanupMode.effective(forLocaleIdentifier: localeIdentifier)
        settings.spelling = settings.spelling.effective(forLocaleIdentifier: localeIdentifier)
        chainInsertion(after: { [pipeline] () -> Result<TranscriptResult, Error> in
            do {
                let raw = try await task.value
                return .success(await pipeline.process(raw, settings: settings))
            } catch {
                return .failure(error)
            }
        }) { controller, result in
            controller.completeUtterance(
                gen: gen, epoch: epoch, target: target, localeIdentifier: localeIdentifier, result: result)
        }
    }

    /// The dictation a command recording cut in on has finished: there is no
    /// longer a UI to hand back to it if that command is canceled.
    private func markCompleted(_ gen: Int) {
        if finalizingBeforeCommand == gen { finalizingBeforeCommand = nil }
    }

    /// How a completion reports its outcome. A newer recording owns the icon,
    /// indicator, and sounds; a superseded completion still inserts (in order)
    /// but stays silent and invisible (IR-001). Ownership is decided here, when
    /// the completion starts, not when it gets round to reporting.
    private func uiUpdater(for gen: Int) -> (AppState, String?) -> Void {
        let isCurrent = gen == uiOwner
        return { [self] uiState, sound in
            guard isCurrent else { return }
            indicator.hide()
            if let sound { playSound(sound) }
            rest(in: .idle, icon: uiState)
        }
    }

    private func completeUtterance(
        gen: Int, epoch: Int, target: pid_t?, localeIdentifier: String, result: Result<TranscriptResult, Error>
    ) {
        guard epoch == pauseEpoch else {
            // Paused (or paused-and-resumed) after this utterance was captured: never
            // insert (IR-004). A transcript that completed anyway is preserved on the
            // clipboard — without injection and without touching the paused UI.
            if case .success(let transcript) = result, !transcript.final.isEmpty {
                volatileStore.record(raw: transcript.raw, final: transcript.final, cleanupApplied: transcript.cleanupApplied)
                inserter.preserveOnClipboard(transcript.final)
                // The user may paste it by hand, after which the cursor no longer
                // sits behind the older insertion a "scratch that" would delete.
                lastInsertion = nil
                Log.info("canceled by pause — transcript preserved on clipboard, not inserted")
            }
            return
        }
        markCompleted(gen)
        let updateUI = uiUpdater(for: gen)

        switch result {
        case .success(let transcript) where transcript.final.isEmpty:
            Log.info("empty transcript")
            updateUI(.error, "Basso")
        case .success(let transcript)
            where Self.isScratchCommand(transcript.raw, localeIdentifier: localeIdentifier):
            // "scratch that" (v2): delete the previous insertion instead of inserting.
            performScratch(updateUI: updateUI)
        case .success(let transcript):
            // Log length only — never the content. Writing transcripts to the unified
            // log (persistent, readable) would contradict the app's whole premise.
            Log.info("transcript finalized (\(transcript.final.count) chars, cleanup: \(transcript.cleanupApplied))")
            // Recorded before the first insertion attempt (feature 2): every failure
            // path below still leaves the transcript recoverable from the menu.
            volatileStore.record(raw: transcript.raw, final: transcript.final, cleanupApplied: transcript.cleanupApplied)
            do {
                let method = try inserter.insert(transcript.final, target: target)
                Log.info("inserted (\(method == .accessibility ? "accessibility" : "clipboard"))")
                lastInsertion = (transcript.final.count, target)
                updateUI(.idle, "Purr")
            } catch {
                handleInsertionFailure(error, transcript: transcript.final)
                updateUI(.error, "Basso")
            }
        case .failure(let error):
            Log.error("utterance failed: \(error)")
            updateUI(.error, "Basso")
        }
    }

    // MARK: - command mode (v2)

    /// Command key pressed: capture the current selection (explicit invocation only),
    /// then record the spoken instruction while the key is held.
    ///
    /// When command mode can't start, the reason is held until the key comes back
    /// up: the hold may still turn into an ordinary shortcut (⌘-click after a
    /// pause), and that must stay silent. A clean release fails loud.
    func commandKeyDown() {
        pendingCommandFailure = nil
        guard state == .idle || state == .finalizing, let (format, locale) = analyzer else { return }
        guard commandModeAvailable() else {
            Log.info("command mode unavailable (Apple Intelligence)")
            pendingCommandFailure = "Command mode needs Apple Intelligence,\nwhich isn't available on this Mac."
            return
        }
        guard let selection = selectionProvider() else {
            Log.info("command mode — no selected text in the focused element")
            pendingCommandFailure = "Select some text first, then hold the\ncommand key and speak an instruction."
            return
        }
        do {
            let stream = try recorder.start(analyzerFormat: format, deviceUID: AppSettings.shared.inputDeviceUID)
            finalizingBeforeCommand = state == .finalizing ? uiOwner : nil
            utteranceGeneration += 1
            uiOwner = utteranceGeneration
            commandContext = (selection.text, selection.pid)
            commandRecordingStarted = .now
            utterance = (Task { [engine] in
                try await engine.transcribe(input: stream, format: format, locale: locale, onPartial: nil)
            }, locale.identifier)
            state = .commandRecording
            statusItem.setState(.recording)
            indicator.show(.recording)
            playSound("Pop")
            Log.info("command mode recording (selection \(selection.text.count) chars)")
        } catch {
            Log.error("command mode audio start failed: \(error)")
            commandContext = nil
            statusItem.setState(.error)
            indicator.hide()
            playSound("Basso")
        }
    }

    /// A key or click arrived during the command-key hold: drop the recording
    /// without transforming anything. Right after the start that is an ordinary
    /// shortcut and gets no error feedback; later it interrupted an instruction,
    /// and the user is told why nothing happened.
    func commandKeyCancel() {
        pendingCommandFailure = nil
        guard state == .commandRecording, utterance != nil else { return }
        abandonRecording()
        Log.info("command mode canceled (shortcut)")
        let interruptedInstruction = commandRecordingStarted.map { .now - $0 >= quietCancelWindow } ?? false
        if interruptedInstruction { playSound("Basso") }
        if let interrupted = finalizingBeforeCommand {
            // The dictation this hold cut in on is still in the chain: hand the
            // indicator and the icon back, so its outcome is seen and heard. A
            // notice here would be wiped by its next partial; the sound stands in.
            uiOwner = interrupted
            state = .finalizing
            statusItem.setState(.transcribing)
            indicator.show(.transcribing)
            return
        }
        if interruptedInstruction {
            indicator.showMessage("Command canceled by a key press or click.\nHold the command key alone while speaking.")
        } else {
            indicator.hide()
        }
        rest(in: .idle, icon: interruptedInstruction ? .error : .idle)
    }

    func commandKeyUp() {
        if let message = pendingCommandFailure {
            pendingCommandFailure = nil
            switch state {
            case .idle:
                indicator.showMessage(message)
                statusItem.setState(.error)
                playSound("Basso")
            case .finalizing:
                // The icon and indicator belong to the dictation still finalizing,
                // and its completion would wipe a notice at once: the sound alone.
                playSound("Basso")
            default:
                break
            }
            return
        }
        guard state == .commandRecording, let task = utterance?.task, let context = commandContext else { return }
        utterance = nil
        commandContext = nil
        recorder.stop()
        state = .finalizing
        statusItem.setState(.transcribing)
        indicator.show(.transcribing)

        let gen = utteranceGeneration
        let epoch = pauseEpoch
        chainInsertion(after: { [transformer] () -> (transformed: String?, instructionHeard: Bool) in
            guard let instruction = try? await task.value,
                  !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return (nil, false)
            }
            return (await transformer.transform(context.selection, instruction: instruction), true)
        }) { controller, outcome in
            controller.completeCommand(
                gen: gen, epoch: epoch, context: context,
                transformed: outcome.transformed, instructionHeard: outcome.instructionHeard)
        }
    }

    private func completeCommand(
        gen: Int, epoch: Int, context: (selection: String, target: pid_t),
        transformed: String?, instructionHeard: Bool
    ) {
        guard epoch == pauseEpoch else { return } // paused: change nothing (IR-004 semantics)
        markCompleted(gen)
        let updateUI = uiUpdater(for: gen)

        guard instructionHeard, let transformed else {
            // Unavailable model, timeout, refusal, empty instruction: the selection is
            // untouched — fail loud, change nothing.
            Log.info("command mode produced no transformation")
            updateUI(.error, "Basso")
            return
        }
        // Raw = the original selection, so Copy Last Raw Dictation can recover it.
        volatileStore.record(raw: context.selection, final: transformed, cleanupApplied: true)
        do {
            // Replacing the selection is the same primitive as insertion: the AX path
            // sets selected text; the paste fallback replaces the selection natively.
            let method = try inserter.insert(transformed, target: context.target)
            Log.info("command replacement inserted (\(method == .accessibility ? "accessibility" : "clipboard"))")
            lastInsertion = (transformed.count, context.target)
            updateUI(.idle, "Purr")
        } catch {
            handleInsertionFailure(error, transcript: transformed)
            updateUI(.error, "Basso")
        }
    }

    /// Localized two-word undo phrases by language code. English is always accepted
    /// as a fallback for bilingual users. Provisional translations — field feedback
    /// welcome; extend the table rather than inventing new matching rules.
    private static let scratchPhrases: [String: [(String, String)]] = [
        "en": [("scratch", "that")],
        "es": [("borra", "eso"), ("tacha", "eso")],
        "fr": [("efface", "ca")],
        "de": [("streich", "das"), ("losch", "das")],
        "pt": [("apaga", "isso")],
        "it": [("cancella", "quello")],
    ]

    /// An utterance ENDING in the undo phrase, with at most two lead-in words,
    /// triggers the voice undo — people say "Actually, scratch that." not the bare
    /// command (beta-4 field report). Longer sentences containing the phrase stay
    /// literal text. Checked against the RAW transcript so replacements can't hijack
    /// it; diacritic-insensitive so recognizer accent variants ("efface ça") match.
    static func isScratchCommand(_ raw: String, localeIdentifier: String = "en") -> Bool {
        let tokens = TranscriptTokenizer.tokenize(raw)
        guard tokens.count >= 2, tokens.count <= 4 else { return false }
        func folded(_ token: TranscriptToken) -> String {
            token.core.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        }
        let last = folded(tokens[tokens.count - 1])
        let previous = tokens[tokens.count - 2]
        guard previous.trailing.isEmpty else { return false }
        let previousWord = folded(previous)

        let language = String(localeIdentifier.lowercased().prefix(2))
        var phrases = scratchPhrases["en"] ?? []
        if language != "en", let localized = scratchPhrases[language] {
            phrases += localized
        }
        return phrases.contains { $0.0 == previousWord && $0.1 == last }
    }

    private func performScratch(updateUI: (AppState, String?) -> Void) {
        guard let last = lastInsertion, last.characterCount <= Self.maxScratchCharacters else {
            Log.info("scratch that ignored (nothing to scratch or too long)")
            updateUI(.error, "Basso")
            return
        }
        do {
            try inserter.deleteBackward(last.characterCount, target: last.target)
            Log.info("scratched last insertion (\(last.characterCount) chars)")
            lastInsertion = nil // one-shot: a second scratch must not eat older text
            updateUI(.idle, "Purr")
        } catch {
            // Wrong app frontmost, Secure Input, etc. — delete nothing, fail loud.
            Log.error("scratch failed: \(error)")
            updateUI(.error, "Basso")
        }
    }

    /// Insertion failures preserve the transcript rather than lose it: it stays on the
    /// clipboard for the user to paste manually. Logs name the cause, never the content.
    private func handleInsertionFailure(_ error: Error, transcript: String) {
        // The user may paste the preserved transcript by hand, after which the
        // cursor no longer sits behind the older insertion "scratch that" would delete.
        lastInsertion = nil
        switch error {
        case InternosError.secureInputActive:
            inserter.preserveOnClipboard(transcript)
            Log.error("Secure Input active — transcript left on clipboard, not inserted")
        case InternosError.insertionTargetChanged:
            inserter.preserveOnClipboard(transcript)
            Log.error("frontmost app changed during finalization — transcript left on clipboard, not inserted")
        case InternosError.accessibilityNotGranted:
            inserter.preserveOnClipboard(transcript)
            Log.error("Accessibility not granted — transcript left on clipboard, not inserted")
        case InternosError.pasteEventFailed:
            // The inserter already left the transcript on the pasteboard with no restore scheduled.
            Log.error("paste event creation failed — transcript left on clipboard")
        default:
            Log.error("insertion failed: \(error)")
        }
    }
}
