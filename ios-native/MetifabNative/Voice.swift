import Foundation
import Speech
import AVFoundation

/// Saisie vocale d'un code (reconnaissance en français), comme le micro de la web app.
@MainActor
final class VoiceInput: ObservableObject {
    @Published var listening = false
    @Published var transcript = ""
    @Published var error: String?
    var onFinal: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() { listening ? stop() : start() }

    func start() {
        error = nil
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.error = "Reconnaissance vocale non autorisée (Réglages iOS)."; return }
                AVAudioApplication.requestRecordPermission { ok in
                    Task { @MainActor in
                        if ok { self.begin() } else { self.error = "Micro non autorisé (Réglages iOS)." }
                    }
                }
            }
        }
    }

    private func begin() {
        guard let recognizer = recognizer, recognizer.isAvailable else { error = "Reconnaissance vocale indisponible."; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
            engine.prepare()
            try engine.start()
            transcript = ""
            listening = true
            task = recognizer.recognitionTask(with: req) { [weak self] result, err in
                Task { @MainActor in
                    guard let self = self else { return }
                    if let r = result {
                        self.transcript = r.bestTranscription.formattedString
                        if r.isFinal { self.finish() }
                    }
                    if err != nil { self.finish() }
                }
            }
        } catch {
            self.error = "Micro indisponible : \(error.localizedDescription)"
            cleanup()
        }
    }

    func stop() {
        guard listening else { return }
        request?.endAudio()
        // Le résultat final arrive juste après ; on force la fin si rien ne vient.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.finish() }
    }

    private func finish() {
        guard listening else { return }
        let text = transcript.filter { $0.isLetter || $0.isNumber }.uppercased()
        cleanup()
        if !text.isEmpty { onFinal?(text) }
    }

    private func cleanup() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
