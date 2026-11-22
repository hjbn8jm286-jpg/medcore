import AppKit
import SwiftUI
import AVFoundation
import Speech

struct SystemPermissions: View {
    @State private var requesting = false
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @State private var results: [(String, Bool)] = []
    var body: some View {
        Section(t("系统权限")) {
            Button(t("申请相机、麦克风与语音识别权限")) {
                requesting = true
                Task {
                    let camera = await AVCaptureDevice.requestAccess(for: .video)
                    let microphone = await AVCaptureDevice.requestAccess(for: .audio)
                    let speech = await withCheckedContinuation { continuation in
                        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
                    }
                    results = [("相机", camera), ("麦克风", microphone), ("语音识别", speech)]
                    requesting = false
                }
            }.disabled(requesting)
            if !results.isEmpty { Text(results.map { t($0.0) + ($0.1 ? " ✓" : " ×") }.joined(separator: "    ")) }
            Button(t("打开系统隐私与安全性设置")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") { NSWorkspace.shared.open(url) }
            }
        }
    }
}
