import SwiftUI
import AVFoundation
import Vision
import AppKit

@main struct ClassroomLensApp: App {
    var body: some Scene { WindowGroup { ClassroomView() }.defaultSize(width: 1200, height: 800) }
}

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "classroom.capture")
    private let context = CIContext()
    @Published var frame: NSImage?
    @Published var frozen = false
    @Published var message = "正在请求摄像头权限"
    @Published var text = ""
    private var started = false
    func start() {
        guard !started else { return }; started = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else { DispatchQueue.main.async { self.message = "请在系统设置中允许摄像头访问" }; return }
            self.queue.async {
                do {
                    guard let device = AVCaptureDevice.default(for: .video) else { throw CaptureError.noCamera }
                    let input = try AVCaptureDeviceInput(device: device)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .high
                    guard self.session.canAddInput(input) else { self.session.commitConfiguration(); throw CaptureError.noCamera }
                    self.session.addInput(input)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: self.queue)
                    guard self.session.canAddOutput(output) else { self.session.commitConfiguration(); throw CaptureError.noCamera }
                    self.session.addOutput(output)
                    self.session.commitConfiguration()
                    self.session.startRunning()
                    DispatchQueue.main.async { self.message = device.localizedName }
                } catch { DispatchQueue.main.async { self.message = "无法启动摄像头：\(error.localizedDescription)" } }
            }
        }
    }
    enum CaptureError: Error { case noCamera }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer), let image = context.createCGImage(CIImage(cvPixelBuffer: buffer), from: CIImage(cvPixelBuffer: buffer).extent) else { return }
        DispatchQueue.main.async { if !self.frozen { self.frame = NSImage(cgImage: image, size: .zero) } }
    }
    func save() {
        guard let data = frame?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = "课堂画面.png"
        if panel.runModal() == .OK, let url = panel.url { do { try png.write(to: url) } catch { message = error.localizedDescription } }
    }
    func copyImage() { guard let frame else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([frame]) }
    func recognize() {
        guard let data = frame?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let image = bitmap.cgImage else { return }
        message = "正在识别文字…"
        queue.async {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
                let result = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                DispatchQueue.main.async { self.text = result; self.message = result.isEmpty ? "未识别到文字" : "文字识别完成" }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
}

struct ClassroomView: View {
    @StateObject private var camera = Camera()
    @State private var zoom = 1.0
    var body: some View {
        HSplitView {
            VStack(spacing: 16) {
                HStack { Text("课堂扩屏").font(.title2.bold()); Spacer(); Text(camera.frozen ? "已冻结" : "实时画面").foregroundStyle(camera.frozen ? .orange : .green) }
                GeometryReader { proxy in
                    ZStack {
                        Color.black
                        if let image = camera.frame { Image(nsImage: image).resizable().scaledToFit().scaleEffect(zoom).frame(width: proxy.size.width, height: proxy.size.height).clipped() }
                        else { Text(camera.message).foregroundStyle(.white) }
                    }.clipShape(RoundedRectangle(cornerRadius: 12))
                }
                HStack {
                    Button(camera.frozen ? "恢复实时" : "冻结画面") { camera.frozen.toggle() }.keyboardShortcut(.space, modifiers: [])
                    Button("保存图片", action: camera.save).disabled(camera.frame == nil)
                    Button("复制图片", action: camera.copyImage).disabled(camera.frame == nil)
                    Button("提取文字", action: camera.recognize).disabled(camera.frame == nil)
                }
                HStack { Text("放大"); Slider(value: $zoom, in: 1...5); Text(String(format: "%.1f×", zoom)).monospacedDigit(); Button("恢复原始") { zoom = 1 } }
                Text(camera.message).font(.caption).foregroundStyle(.secondary)
            }.padding().frame(minWidth: 640)
            VStack(alignment: .leading, spacing: 12) {
                Text("课堂文字").font(.headline)
                TextEditor(text: $camera.text).font(.body)
                Button("复制文字") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(camera.text, forType: .string) }.disabled(camera.text.isEmpty)
                Text("文字识别在本机完成。放大只改变显示比例，保存和识别使用当前原始画面。").font(.caption).foregroundStyle(.secondary)
            }.padding().frame(minWidth: 260, idealWidth: 300)
        }.task { camera.start() }
    }
}
