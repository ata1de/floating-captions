import SwiftUI
import ScreenCaptureKit
import Speech
import AVFoundation
import Translation

let english = Locale.Language(identifier: "en-US")
let portuguese = Locale.Language(identifier: "pt-BR")

@MainActor
final class Captions: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published var source = ""
    @Published var target = ""
    @Published var status = "Áudio do Mac · EN → PT-BR"
    @Published var config: TranslationSession.Configuration?
    @Published private(set) var running = false
    @Published var translateLive = UserDefaults.standard.object(forKey:"translateLive") as? Bool ?? true {
        didSet {
            guard oldValue != translateLive else { return }
            if !testing { UserDefaults.standard.set(translateLive,forKey:"translateLive") }
            guard running, capturing else { return }
            // Freeze each cumulative hypothesis at the language boundary.
            for mine in [false,true] where !mine || includeMic {
                let lane = mine ? mic : mac
                lane.segment += 1
                lane.request?.endAudio()
                lane.speech?.cancel()
                log.finish(mine)
                if !testing { listen(mine) }
            }
            source = ""; target = ""; current = nil
            configureTranslation()
        }
    }
    private let testing = CommandLine.arguments.contains("--smoke-test")
    private var capturing = false
    private(set) var translationEpoch = 0
    private var work: AsyncStream<Void>?
    @Published private(set) var translating = Set<Int>()
    private let placeholder = Conversation()
    var latest: Conversation { sessions.first ?? placeholder }
    private var stream: SCStream?
    private var selection: CheckedContinuation<SCContentFilter,Error>?
    private var observingPicker = false
    @Published var includeMic = false
    private(set) var log = Transcript()
    @Published var sessions = [Conversation]()
    @Published var storageError = ""
    private(set) var archive: Archive?
    override init() {
        super.init()
        do {
            let store = try Archive(path:CommandLine.arguments.contains("--smoke-test") ? ":memory:" : nil)
            let saved = try store.sessions()
            if let last = saved.first {
                log = Transcript(try store.load(last))
                sessions = saved
            }
            archive = store
        } catch { storageError = error.localizedDescription }
    }

    func persist(_ indices: [Int]) {
        archive?.save(sessions[0],changes:indices.map { ($0,log.messages[$0]) }) { [weak self] reason in
            DispatchQueue.main.async { self?.storageError = reason }
        }
    }

    private func newSession() {
        sessions.insert(Conversation(),at:0)
        persist([])
        log = Transcript()
        source = ""; target = ""
        revision += 1
    }

    func delete(_ session: Conversation) {
        guard let archive, session != sessions.first || !running else { return }
        do {
            let newest = session == sessions.first
            let previous = newest ? sessions.dropFirst().first : nil
            let restored = try previous.map { try archive.load($0) } ?? []
            try archive.delete(session)
            sessions.removeAll { $0 == session }
            if newest {
                log = Transcript(restored)
                source = ""; target = ""
                revision += 1
            }
        } catch { storageError = error.localizedDescription }
    }
    @Published var revision = 0
    private final class Lane {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier:"en-US"))
        var request: SFSpeechAudioBufferRecognitionRequest?
        var speech: SFSpeechRecognitionTask?
        var segment = 0
        var failures = 0
    }
    private let mac = Lane(), mic = Lane()
    private var pending: AsyncStream<Void>.Continuation?
    private var backlog = [Int]()
    private var queued = Set<Int>()
    private var current: Int?
    private var generation = 0
    private var clear: Task<Void,Never>?

    func toggle() {
        if running { stop("Sessão encerrada"); return }
        newSession()
        running = true
        generation += 1
        mac.failures = 0; mic.failures = 0
        current = nil
        source = ""; target = ""
        status = "Preparando captura…"
        let id = generation
        if testing { capturing = true; configureTranslation() }
        else { Task { await captureAudio(id) } }
    }

    func stop(_ message: String) {
        generation += 1
        status = message
        if running {
            sessions[0].ended = Date()
            persist([])
        }
        running = false
        capturing = false
        source = ""; target = ""
        resetTranslation()
        selection?.resume(throwing: CancellationError())
        selection = nil
        if observingPicker {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
            observingPicker = false
        }
        clear?.cancel()
        for lane in [mac,mic] {
            lane.segment += 1
            lane.request?.endAudio()
            lane.speech?.cancel()
            lane.request = nil
            lane.speech = nil
        }
        log.finish(true); log.finish(false)
        if let old = stream {
            stream = nil
            Task { try? await old.stopCapture() }
        }
    }

    private func captureAudio(_ id: Int) async {
        guard running, id == generation else { return }
        do {
            status = "Autorizando reconhecimento…"
            let permission = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard id == generation else { return }
            guard permission == .authorized else {
                stop("Permita Reconhecimento de Fala em Privacidade e Segurança"); return
            }
            guard mac.recognizer?.supportsOnDeviceRecognition == true else {
                stop("Ative o Ditado em inglês (EUA) nos ajustes de Teclado"); return
            }
            if includeMic {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                guard id == generation else { return }
                guard granted else {
                    stop("Autorize o microfone ou desative Incluir minha voz"); return
                }
            }
            status = "Autorizando áudio do Mac…"
            let filter = try await audioFilter(id)
            guard id == generation else { return }
            let settings = SCStreamConfiguration()
            settings.capturesAudio = true
            settings.captureMicrophone = includeMic
            settings.excludesCurrentProcessAudio = true
            settings.channelCount = 1
            settings.sampleRate = 48000
            settings.width = 4
            settings.height = 4
            settings.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let capture = SCStream(filter: filter, configuration: settings, delegate: self)
            try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: .main)
            if includeMic { try capture.addStreamOutput(self, type:.microphone, sampleHandlerQueue:.main) }
            stream = capture
            try await capture.startCapture()
            guard id == generation else { try? await capture.stopCapture(); return }
            capturing = true
            configureTranslation()
            listen(false)
            if includeMic { listen(true) }
        } catch {
            if id == generation { stop(error.localizedDescription) }
        }
    }

    private func resetTranslation() {
        translationEpoch += 1
        config = nil
        work = nil
        translating.removeAll()
        pending?.finish()
        pending = nil
        queued.removeAll()
        backlog.removeAll()
    }

    private func configureTranslation() {
        resetTranslation()
        status = (includeMic ? "Mac + microfone" : "Áudio do Mac") + (translateLive ? " · EN → PT-BR" : " · EN")
        guard translateLive else { return }
        let (texts, writer) = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        pending = writer
        work = texts
        if !testing { config = .init(source:english,target:portuguese) }
    }

    func run(_ translator: TranslationSession) async {
        let epoch = translationEpoch
        guard let texts = work, let writer = pending, translateLive, !Task.isCancelled else { return }
        do {
            try await translator.prepareTranslation()
            var preferLive = true
            for await _ in texts {
                guard epoch == translationEpoch else { return }
                guard !backlog.isEmpty else { continue }
                // Alternate live captions and older missing translations.
                let slot = preferLive ? current.flatMap { backlog.lastIndex(of:$0) } : nil
                let index = backlog.remove(at:slot ?? 0)
                preferLive.toggle()
                if !backlog.isEmpty { writer.yield(()) }
                queued.remove(index)
                let text = log.messages[index].original
                guard !text.isEmpty else { translating.remove(index); continue }
                let result: TranslationSession.Response
                do { result = try await translator.translate(text) }
                catch {
                    if epoch == translationEpoch {
                        if !queued.contains(index) { translating.remove(index) }
                        status = "Tradução indisponível · transcrevendo"
                    }
                    continue
                }
                guard epoch == translationEpoch else { return }
                applyTranslation(result.targetText, original:text, index:index, epoch:epoch)
                try await Task.sleep(for: .milliseconds(130))
            }
        } catch {
            if epoch == translationEpoch && !Task.isCancelled {
                resetTranslation()
                status = "Tradução indisponível · transcrevendo em inglês"
            }
        }
    }

    func applyTranslation(_ result: String, original: String, index: Int, epoch: Int) {
        guard epoch == translationEpoch, showsTranslation, translating.contains(index),
              log.messages.indices.contains(index) else { return }
        if !queued.contains(index) { translating.remove(index) }
        if log.messages[index].original == original {
            log.messages[index].translation = result
            persist([index])
            revision += 1
        }
        if current == index && (source == original || source.hasPrefix(original + " ")) {
            target = result
        }
    }

    private func listen(_ mine: Bool) {
        let lane = mine ? mic : mac
        lane.segment += 1
        let token = lane.segment
        let input = SFSpeechAudioBufferRecognitionRequest()
        input.requiresOnDeviceRecognition = true
        input.shouldReportPartialResults = true
        input.addsPunctuation = true
        lane.request = input
        let began = Date()
        lane.speech = lane.recognizer?.recognitionTask(with: input) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            var starts = [Int:Date]()
            var pauses = Set<Int>()
            var lastEnd: Double?
            for word in result?.bestTranscription.segments ?? [] {
                let offset = word.substringRange.location
                if word.duration > 0 || word.timestamp > 0 {
                    starts[offset] = began.addingTimeInterval(word.timestamp)
                    if let lastEnd, word.timestamp - lastEnd > 0.85 { pauses.insert(offset) }
                    lastEnd = word.timestamp + word.duration
                }
            }
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, token == lane.segment else { return }
                if let words, !words.isEmpty {
                    lane.failures = 0
                    self.update(words, mine:mine, starts:starts, pauses:pauses)
                }
                if finished {
                    self.log.finish(mine)
                    lane.segment += 1
                    let next = lane.segment
                    lane.request = nil
                    if let error, (error as NSError).code != 1110 {
                        lane.failures += 1
                        if lane.failures >= 3 { self.stop(error.localizedDescription); return }
                        try? await Task.sleep(for: .seconds(1))
                    }
                    if lane.segment == next { self.listen(mine) }
                }
            }
        }
    }

    var showsTranslation: Bool { translateLive && pending != nil }

    private func enqueue(_ index: Int) {
        if pending != nil && !log.messages[index].original.isEmpty && queued.insert(index).inserted {
            translating.insert(index)
            backlog.append(index)
            pending?.yield(())
        }
    }

    func update(_ text: String, mine: Bool, starts: [Int:Date] = [:], pauses: Set<Int> = []) {
        guard running else { return }
        let changed = log.revise(text,mine:mine,starts:starts,pauses:pauses)
        guard !changed.isEmpty else { return }
        persist(changed)
        revision += 1
        for i in changed where log.messages[i].translation.isEmpty { enqueue(i) }
        guard !mine, let index = log.order.last(where: { !log.messages[$0].mine }) else { return }
        let line = log.messages[index].original
        if current != index || !line.hasPrefix(source + " ") { target = log.messages[index].translation }
        current = index
        source = line
        clear?.cancel()
        clear = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            source = ""; target = ""
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            if stream === self.stream, buffer.isValid, buffer.dataReadiness == .ready {
                if type == .audio { mac.request?.appendAudioSampleBuffer(buffer) }
                if type == .microphone { mic.request?.appendAudioSampleBuffer(buffer) }
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if stream === self.stream { stop(error.localizedDescription) }
        }
    }
}

extension Captions: SCContentSharingPickerObserver {
    // Only enumerate displays when this exact build already has access.
    private func audioFilter(_ id: Int) async throws -> SCContentFilter {
        if CGPreflightScreenCaptureAccess(),
           let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly:true),
           let display = content.displays.first {
            return SCContentFilter(display:display, excludingWindows:[])
        }
        guard id == generation else { throw CancellationError() }
        status = "Escolha a tela ou o aplicativo no seletor do Mac"
        let picker = SCContentSharingPicker.shared
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = [.singleDisplay, .singleApplication]
        options.allowsChangingSelectedContent = false
        picker.defaultConfiguration = options
        picker.add(self)
        observingPicker = true
        picker.isActive = true
        return try await withCheckedThrowingContinuation { continuation in
            selection = continuation
            NSApp.activate(ignoringOtherApps:true)
            picker.present()
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard stream == nil, let pending = self.selection else { return }
            self.selection = nil
            pending.resume(returning:filter)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            if stream == nil && self.selection != nil {
                self.stop("Seleção cancelada. Clique em Iniciar para tentar de novo.")
            }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            if self.selection != nil { self.stop("Seletor do Mac: " + error.localizedDescription) }
        }
    }
}
