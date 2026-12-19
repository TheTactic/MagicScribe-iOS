import AVFoundation
import OSLog
import Speech

/// On-device, best-effort live preview of what's being said *right now* —
/// feeds the dream bubble in DocsEditorView while a dictation chunk is
/// still recording. Display-only: the server (Whisper + refine) stays the
/// single source of truth for what actually lands in the document, so if
/// this can't run (unsupported device/language, model still downloading,
/// Simulator) the bubble just shows "Listening…" and dictation is unaffected.
///
/// Runs per chunk, not per session: AudioRecorder deactivates the shared
/// audio session at every chunk boundary, which would kill a long-lived
/// AVAudioEngine anyway — and per-chunk means the bubble shows exactly the
/// words that chunk will upload. `.processLifetime` model retention keeps
/// the restart between chunks cheap.
@MainActor
@Observable
final class LivePreviewTranscriber {
    /// Finalized words so far this chunk plus the current tentative tail.
    /// Left in place by `stop()` so the bubble can keep showing it while
    /// the server deciphers the chunk.
    private(set) var text = ""

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var resultsTask: Task<Void, Never>?
    /// Bumped by every start/stop so a slow start() that loses the race
    /// with stop() never wires up an engine nobody will tear down.
    @ObservationIgnored private var generation = 0

    /// Call right after the chunk's AudioRecorder has started (it owns
    /// the audio session category/activation).
    func start(language: String) async {
        stop()
        let myGeneration = generation
        text = ""

        guard let transcriber = await Self.makeTranscriber(language: language) else { return }
        do {
            // Normally already done by prepareModel() when the editor
            // opened; if not (first use of this language), wait for the
            // download and start this same chunk's preview once it lands —
            // returning early here meant a short first dictation never
            // showed any words at all. Dictation itself isn't held up:
            // this runs in its own task alongside the recorder.
            try await Self.installModelIfNeeded(for: transcriber)
            guard generation == myGeneration else { return }
            // bestAvailableAudioFormat can come back nil even with the
            // locale installed (seen in the Simulator) — fall back rather
            // than give up before the analyzer has had a chance to run.
            var format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            if format == nil {
                format = await transcriber.availableCompatibleAudioFormats.first ?? Self.fallbackFormat
            }
            guard let format, generation == myGeneration else { return }

            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let newAnalyzer = SpeechAnalyzer(
                modules: [transcriber],
                options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
            )
            let newEngine = AVAudioEngine()
            try Self.installTap(on: newEngine, analyzerFormat: format, continuation: continuation)

            // Assigned before the remaining awaits so a stop() landing
            // mid-startup still finds (and tears down) everything.
            engine = newEngine
            inputContinuation = continuation
            analyzer = newAnalyzer

            newEngine.prepare()
            try newEngine.start()
            try await newAnalyzer.start(inputSequence: stream)
            guard generation == myGeneration else { return }

            resultsTask = Task { [weak self] in
                var finalized = ""
                do {
                    for try await result in transcriber.results {
                        guard let self, self.generation == myGeneration else { return }
                        let piece = String(result.text.characters)
                        if result.isFinal {
                            finalized += piece
                            self.text = finalized
                        } else {
                            self.text = finalized + piece
                        }
                    }
                } catch {
                    // Preview only — a failed result stream just freezes
                    // the bubble at whatever it last showed.
                    Self.logger.error("Live preview results failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        } catch {
            Self.logger.error("Live preview couldn't start: \(error.localizedDescription, privacy: .public)")
            stop()
        }
    }

    /// Call *before* the chunk's AudioRecorder stops — that deactivates
    /// the shared audio session, which mustn't happen under a running engine.
    func stop() {
        generation += 1
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        inputContinuation?.finish()
        inputContinuation = nil
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }

    func clear() {
        text = ""
    }

    /// Fetches the on-device speech model for `language` ahead of time
    /// (call when the editor opens), so the very first dictation already
    /// shows live words. Best-effort and silent; the system manages the
    /// download and storage.
    static func prepareModel(language: String) async {
        guard let transcriber = await makeTranscriber(language: language) else { return }
        do {
            try await installModelIfNeeded(for: transcriber)
        } catch {
            logger.error("Live preview model unavailable for \(language, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func makeTranscriber(language: String) async -> DictationTranscriber? {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            logger.error("No on-device dictation locale for \(language, privacy: .public)")
            return nil
        }
        return DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
    }

    /// No-op when already installed. Also reserves the locale for the app.
    private static func installModelIfNeeded(for transcriber: DictationTranscriber) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MagicScribe", category: "LivePreview")

    /// 16 kHz mono 16-bit — the standard speech-model input, used when the
    /// analyzer won't name a format of its own.
    private static let fallbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false
    )

    /// Nonisolated on purpose: the tap block runs on a real-time audio
    /// thread, and a closure formed inside this MainActor class would
    /// inherit MainActor isolation and trap when called from there.
    private nonisolated static func installTap(
        on engine: AVAudioEngine,
        analyzerFormat: AVAudioFormat,
        continuation: AsyncStream<AnalyzerInput>.Continuation
    ) throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioRecorderError.recordingFailed
        }
        let converter = AnalyzerInputConverter(analyzerFormat: analyzerFormat)
        // The classic tap, not iOS 27's Sendable installAudioTap — that one
        // delivers AVReadOnlyAudioPCMBuffer, which Speech's
        // AnalyzerInputConverter doesn't accept yet.
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { buffer, _ in
            guard let inputs = try? converter.convert(buffer, at: nil) else { return }
            for item in inputs {
                continuation.yield(item)
            }
        }
    }
}
