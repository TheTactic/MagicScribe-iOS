import AVFoundation

enum AudioRecorderError: Error {
    case permissionDenied
    case recordingFailed
}

/// Thin AVAudioRecorder wrapper — standalone and reusable (not onboarding-
/// specific), so the real post-paywall Filler feature can reuse it directly
/// later. Records to a temp .m4a (AAC) file, since iOS can't natively produce
/// the webm/opus the web app's MediaRecorder does — speech.php just forwards
/// whatever file/mime it receives to Whisper, which accepts .m4a directly.
@MainActor
final class AudioRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var isRecording = false
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var autoStopTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?

    /// Peak level (dBFS) at or below which the mic is treated as delivering
    /// effectively nothing — a dead/blocked input, or another app (a call
    /// or meeting app) holding the mic, which hands us digital silence.
    /// Normal room tone sits above this, so a quiet-but-working mic in a
    /// pause doesn't trip it.
    static let silenceThreshold: Float = -50

    /// Loudest peak (dBFS) seen so far in this recording. -160 = nothing.
    private(set) var loudestPeak: Float = -160
    /// Seconds since the input last rose above `silenceThreshold` (or since
    /// recording started, if it never has).
    private(set) var secondsSinceSound: TimeInterval = 0

    /// True when nothing in this whole recording was loud enough to be
    /// speech — uploading it would only get a Whisper hallucination back
    /// ("Thank you.", "Bye.", etc.).
    var heardNothing: Bool { loudestPeak <= Self.silenceThreshold }

    /// Shared nudge copy for when the mic isn't delivering audio.
    static let noAudioMessage = "MagicScribe isn't hearing any audio. Check that your mic isn't covered and that another app (like a call or meeting app) isn't using it."

    /// Safety cap. Defaults to 15s (the one-utterance demo/form-field case);
    /// real continuous dictation (ContinuousDictationController) passes a
    /// longer chunk duration matching web's ~45-60s chunking cadence.
    private let maxDuration: TimeInterval

    init(maxDuration: TimeInterval = 15) {
        self.maxDuration = maxDuration
        super.init()
    }

    func requestPermission() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        true
        #endif
    }

    func start() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        #endif

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            // .medium's lossier compression was the one confirmed asymmetry
            // vs. web's Opus/WebM path (which has no equivalent downgrade) —
            // short, quiet command phrases ("magic bold on") are exactly
            // what lossy artifacts hit hardest, more than long flowing
            // sentences. .max costs negligible extra bytes for a short
            // dictation chunk over a modern network.
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ]

        let newRecorder = try AVAudioRecorder(url: url, settings: settings)
        newRecorder.delegate = self
        newRecorder.isMeteringEnabled = true
        guard newRecorder.record() else {
            throw AudioRecorderError.recordingFailed
        }

        recorder = newRecorder
        recordingURL = url
        isRecording = true
        loudestPeak = -160
        secondsSinceSound = 0

        autoStopTask = Task { @MainActor [weak self, maxDuration] in
            try? await Task.sleep(for: .seconds(maxDuration))
            self?.stop()
        }
        meterTask = Task { @MainActor [weak self] in
            let interval: TimeInterval = 0.1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                self?.sampleMeter(interval: interval)
            }
        }
    }

    private func sampleMeter(interval: TimeInterval) {
        guard isRecording, let recorder else { return }
        recorder.updateMeters()
        let peak = recorder.peakPower(forChannel: 0)
        loudestPeak = max(loudestPeak, peak)
        secondsSinceSound = peak > Self.silenceThreshold ? 0 : secondsSinceSound + interval
    }

    @discardableResult
    func stop() -> URL? {
        guard isRecording else { return recordingURL }
        autoStopTask?.cancel()
        meterTask?.cancel()
        // One last sample so a very short recording still has a reading.
        sampleMeter(interval: 0)
        recorder?.stop()
        isRecording = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false)
        #endif
        return recordingURL
    }

    /// Call once the recording has been uploaded (or abandoned) to clean up
    /// the temp file.
    func discardRecording() {
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
    }
}
