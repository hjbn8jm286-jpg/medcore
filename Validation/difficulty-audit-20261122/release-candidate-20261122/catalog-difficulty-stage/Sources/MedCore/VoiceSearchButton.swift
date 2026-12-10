import SwiftUI
@preconcurrency import Speech
@preconcurrency import AVFoundation

private enum LocalSpeech {
    static func permission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }
    static func tap(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }
    static func recognize(_ recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest,
                          deliver: @escaping @Sendable (String?,Bool,String?) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            deliver(result?.bestTranscription.formattedString,result?.isFinal == true,error?.localizedDescription)
        }
    }
}

@MainActor private final class VoiceSession: ObservableObject {
    @Published var listening = false
    @Published var message: String?
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var token = UUID()
    func stop() {
        token = UUID()
        if let engine { engine.stop(); engine.inputNode.removeTap(onBus:0) }
        engine=nil; task?.cancel(); task=nil; listening=false
    }
    func start(update: @escaping @MainActor @Sendable (String) -> Void) async {
        guard !listening else { return }
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:"zh-CN")), recognizer.supportsOnDeviceRecognition else {
            message="此 Mac 当前没有可用的本地中文语音识别。"; return
        }
        let current = token
        listening=true
        let allowed = await LocalSpeech.permission()
        guard current == token else { return }
        guard allowed else { stop(); message="请在系统设置的隐私与安全性中允许 MedCore 使用语音识别。";return }
        let mic = await AVCaptureDevice.requestAccess(for:.audio)
        guard current == token else { return }
        guard mic else { stop(); message="请在系统设置的隐私与安全性中允许 MedCore 使用麦克风。";return }
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus:0)
        guard format.channelCount > 0, format.sampleRate > 0 else { stop(); message="没有可用的麦克风。"; return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition=true
        request.shouldReportPartialResults=true
        request.taskHint = .search
        engine.inputNode.installTap(onBus:0,bufferSize:1024,format:format,block:LocalSpeech.tap(request))
        self.engine=engine
        do { try engine.start() } catch { stop();message=error.localizedDescription;return }
        task=LocalSpeech.recognize(recognizer,request:request) { [weak self] text, final, error in
            Task { @MainActor in
                guard let self, self.token == current else { return }
                if let text, !text.isEmpty { update(text) }
                if final || error != nil { self.stop(); self.message=error }
            }
        }
    }
}

struct VoiceSearchButton: View {
    @Binding var query: String
    let active: Bool
    @StateObject private var session = VoiceSession()
    var body: some View {
        Button {
            if session.listening { session.stop() }
            else { Task { await session.start { query=$0 } } }
        } label: {
            Image(systemName:session.listening ? "stop.circle.fill" : "mic")
                .foregroundStyle(session.listening ? Color.red : .secondary)
        }.buttonStyle(PointerButtonStyle(.borderless))
        .help(session.listening ? "停止识别" : "本地中文语音搜索")
        .accessibilityLabel(session.listening ? "停止识别" : "中文语音搜索")
        .onChange(of:active){ if !active { session.stop() } }
        .onDisappear { session.stop() }
        .alert("语音搜索",isPresented:Binding(get:{session.message != nil},set:{if !$0 {session.message=nil}})) {
            Button("好"){session.message=nil}
        } message:{Text(session.message ?? "")}
    }
}
