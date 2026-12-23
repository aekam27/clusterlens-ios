import AVFoundation
import Combine
import Speech

/// The microphone is owned exclusively by the open Ask sheet. Only a final
/// transcript is delivered. A partial phrase can never start a query.
@MainActor
final class AskVoice: ObservableObject {
    enum State { case idle, requesting, listening, finishing }
    @Published private(set) var state = State.idle
    @Published private(set) var partial = ""
    @Published var message: String?
    @Published var transcript: String?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var engine: AVAudioEngine?
    private var deadline: Task<Void, Never>?
    private var ticket = UUID()
    private var activated = false

    var busy: Bool { state != .idle }

    func start() async {
        guard !busy else { return }
        state = .requesting
        message = nil
        partial = ""
        transcript = nil
        ticket = UUID()
        let id = ticket
        let locales = [Locale.current.identifier, "en_US", "en_IN", "en_GB"].filter { $0.hasPrefix("en") }
        guard let local = locales.lazy.compactMap({ SFSpeechRecognizer(locale: Locale(identifier: $0)) })
            .first(where: { $0.supportsOnDeviceRecognition && $0.isAvailable }) else {
            cancel("On-device English speech isn’t available here. Type your question instead.")
            return
        }

        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard id == ticket else { return }
        guard status == .authorized else {
            cancel("Allow Speech Recognition in Settings, or type your question.")
            return
        }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard id == ticket else { return }
        guard allowed else { cancel("Allow Microphone in Settings, or type your question."); return }
        guard local.supportsOnDeviceRecognition, local.isAvailable else {
            cancel("Local speech is unavailable. Try typing instead.")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            activated = true
            let audio = AVAudioEngine()
            let input = audio.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                cancel("No microphone is available. Try typing instead.")
                return
            }
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.requiresOnDeviceRecognition = true
            buffer.shouldReportPartialResults = true
            buffer.taskHint = .search
            buffer.addsPunctuation = false
            recognizer = local
            request = buffer
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { chunk, _ in buffer.append(chunk) }
            engine = audio
            recognition = local.recognitionTask(with: buffer) { [weak self] result, error in
                let words = result?.bestTranscription.formattedString
                let final = result?.isFinal ?? false
                let failed = error != nil
                Task { @MainActor [weak self] in
                    guard let self, id == self.ticket else { return }
                    if let words { self.partial = words }
                    if final, let words, !words.isEmpty {
                        self.cancel()
                        self.transcript = words
                    } else if failed {
                        self.cancel("I didn’t catch that. Try again or type a question.")
                    }
                }
            }
            audio.prepare()
            try audio.start()
            state = .listening
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(25))
                if !Task.isCancelled && self?.ticket == id { self?.finish() }
            }
        } catch {
            cancel("The microphone couldn’t start. Type your question or try again.")
        }
    }

    func finish() {
        guard state == .listening else { cancel(); return }
        state = .finishing
        stopAudio()
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.cancel("I couldn’t finish that recording. Please try again.") }
        }
    }

    func cancel(_ reason: String? = nil) {
        ticket = UUID()
        deadline?.cancel()
        deadline = nil
        stopAudio()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        state = .idle
        partial = ""
        message = reason
    }

    private func stopAudio() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
        request?.endAudio()
        request = nil
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
    }
}
