import SwiftUI
@preconcurrency import AVFoundation
import CoreImage
import UniformTypeIdentifiers
import Vision
import ImageIO
import MedCoreCore

enum QuestionOCR {
    static func recognize(_ data: Data) throws -> String {
        guard let image = CGImageSourceCreateWithData(data as CFData,nil) else { throw ExchangeError.invalid("无法解码图片。") }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:5000]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(image,0,options as CFDictionary) else { throw ExchangeError.invalid("图片损坏。") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans","zh-Hant","en-US"]
        request.usesLanguageCorrection = true
        request.customWords = ["喙肩韧带","喙肱韧带","寰椎","枢椎","辨证论治","腔静脉孔"]
        try VNImageRequestHandler(cgImage:upright).perform([request])
        let lines = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        guard !lines.isEmpty else { throw ExchangeError.invalid("未识别到文字。请让页面平整、光线均匀后重拍。") }
        return lines.joined(separator:"\n")
    }
}

enum ScanOrientation {
    static func image(_ data: Data, turns: Int, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSize
              ] as CFDictionary) else { return nil }
        let orientation: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let frame = CIImage(cgImage: upright).oriented(orientation[turns % 4])
        return CIContext().createCGImage(frame, from: frame.extent)
    }

    static func corrected(_ data: Data, turns: Int) throws -> Data {
        if turns == 0 { return data }
        let result = NSMutableData()
        guard let frame = image(data, turns: turns, maxSize: 5000),
              let encoder = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil)
        else { throw ExchangeError.invalid("无法校准照片方向。") }
        CGImageDestinationAddImage(encoder, frame, nil)
        guard CGImageDestinationFinalize(encoder) else { throw ExchangeError.invalid("无法校准照片方向。") }
        return result as Data
    }
}

private final class CameraSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label:"app.medcore.camera")
    private let output = AVCapturePhotoOutput()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var receive: (@MainActor @Sendable (Result<Data,Error>) -> Void)?
    func start(_ id: String, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async {
            do {
                guard let device = AVCaptureDevice(uniqueID:id) else { throw ExchangeError.invalid("相机已断开。") }
                let input = try AVCaptureDeviceInput(device:device)
                self.session.beginConfiguration()
                self.session.inputs.forEach(self.session.removeInput)
                if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }
                guard self.session.canAddInput(input) else { self.session.commitConfiguration(); throw ExchangeError.invalid("无法连接相机。") }
                self.session.addInput(input)
                if self.session.outputs.isEmpty {
                    guard self.session.canAddOutput(self.output) else { self.session.commitConfiguration(); throw ExchangeError.invalid("相机不支持拍照。") }
                    self.session.addOutput(self.output)
                }
                self.session.commitConfiguration()
                self.rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                self.session.startRunning()
                let running = self.session.isRunning
                Task { @MainActor in completion(running ? nil : "相机未就绪。") }
            } catch { Task { @MainActor in completion(error.localizedDescription) } }
        }
    }
    func stop() { queue.async { self.session.stopRunning() } }
    func capture(_ receive: @escaping @MainActor @Sendable (Result<Data,Error>) -> Void) {
        queue.async {
            guard self.session.isRunning, self.output.connection(with:.video)?.isActive == true else {
                Task { @MainActor in receive(.failure(ExchangeError.invalid("相机连接已中断。"))) }; return
            }
            if let rotation = self.rotation,
               let connection = self.output.connection(with: .video) {
                let angle = rotation.videoRotationAngleForHorizonLevelCapture
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            }
            self.receive = receive
            self.output.capturePhoto(with:AVCapturePhotoSettings(),delegate:self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        queue.async {
            let callback = self.receive; self.receive = nil
            let result: Result<Data,Error> = data.map(Result.success) ?? .failure(error ?? ExchangeError.invalid("未收到照片。"))
            Task { @MainActor in callback?(result) }
        }
    }
}
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let deviceID: String
    @MainActor final class Coordinator {
        weak var layer: AVCaptureVideoPreviewLayer?
        var rotation: AVCaptureDevice.RotationCoordinator?
        var observation: NSKeyValueObservation?
        var id: String?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session:session); layer.videoGravity = .resizeAspect
        v.layer = layer
        return v
    }
    func updateNSView(_ view:NSView, context:Context) {
        guard let layer = view.layer as? AVCaptureVideoPreviewLayer,
              let device = AVCaptureDevice(uniqueID: deviceID) else { return }
        let state = context.coordinator
        if state.id != deviceID {
            state.id = deviceID
            let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
            state.rotation = rotation
            state.layer = layer
            state.observation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak state] _, change in
                guard let angle = change.newValue else { return }
                DispatchQueue.main.async {
                    if let c = state?.layer?.connection, c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
                }
            }
        }
        if let angle = state.rotation?.videoRotationAngleForHorizonLevelPreview,
           let c = layer.connection, c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
    }
}

struct QuestionCamera: View {
    var captured: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = CameraSession()
    @State private var devices: [AVCaptureDevice] = []
    @State private var selected = ""
    @State private var status = ""
    @State private var ready = false
    @State private var nearby = false
    @State private var receiver: NearbyPhotoReceiver?
    @State private var address: URL?
    @State private var receiverID = UUID()
    @State private var photo: Data?
    @State private var turns = 0
    @State private var preview: CGImage?
    @State private var finishing = false
    private func listen() {
        receiver?.stop()
        address = nil
        status = ""
        let id = UUID()
        receiverID = id
        let service = NearbyPhotoReceiver(event: { result in
            guard receiverID == id else { return }
            switch result {
            case .success(let url): address = url
            case .failure(let error): status = error.localizedDescription
            }
        }, photo: { data in
            guard receiverID == id else { return }
            accept(data)
        })
        receiver = service
        service.start()
    }
    private func accept(_ data: Data) {
        guard let image = ScanOrientation.image(data, turns: 0, maxSize: 900) else {
            status = "无法解码图片。"
            if nearby { listen() } else { ready = true }
            return
        }
        turns = 0
        preview = image
        photo = data
    }
    private func discover() {
        devices = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.external,.continuityCamera],mediaType:.video,position:.unspecified).devices
        if !devices.contains(where:{$0.uniqueID == selected}) { selected = (devices.first { $0.deviceType == .continuityCamera } ?? devices.first)?.uniqueID ?? "" }
        if devices.isEmpty { ready = false; status = "未发现相机。可连接外置相机，或从手机导入照片。" }
    }
    var body: some View {
        VStack {
            if let preview, let photo {
                Image(decorative: preview, scale: 1)
                    .resizable().scaledToFit().rotationEffect(.degrees(Double(turns * 90)))
                    .frame(width: 340, height: 340)
                HStack {
                    Button { turns = (turns + 3) % 4 } label: { Image(systemName: "rotate.left") }.help("向左旋转").accessibilityLabel("向左旋转")
                    Button { turns = (turns + 1) % 4 } label: { Image(systemName: "rotate.right") }.help("向右旋转").accessibilityLabel("向右旋转")
                    Button("重拍") {
                        self.photo = nil; self.preview = nil
                        if nearby { listen() } else { ready = !selected.isEmpty }
                    }
                    Button("识别文字") {
                        finishing = true
                        let rotation = turns
                        Task {
                            defer { finishing = false }
                            do {
                                let data = try await Task.detached { try ScanOrientation.corrected(photo, turns: rotation) }.value
                                captured(data); dismiss()
                            } catch { status = error.localizedDescription }
                        }
                    }.keyboardShortcut(.defaultAction)
                }.disabled(finishing)
            } else {
            Picker("拍摄方式", selection: $nearby) {
                Text("相机取景").tag(false)
                Text("手机或平板扫码").tag(true)
            }.pickerStyle(.segmented)
            if nearby {
                if let address {
                    let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(address.absoluteString.utf8)])
                    if let output = filter?.outputImage, let code = CIContext().createCGImage(output, from: output.extent) {
                        Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: 180, height: 180).padding(16).background(.white)
                    }
                    Text(verbatim: address.absoluteString).textSelection(.enabled)
                    Text("请用同一 Wi-Fi 或热点下的手机、平板扫码拍照。").font(.caption)
                } else if status.isEmpty { ProgressView() }
                else { Button("重试") { listen() } }
            } else {
            Picker("相机",selection:$selected) { ForEach(devices,id:\.uniqueID) { device in Text(verbatim: device.deviceType == .continuityCamera ? "iPhone · " + device.localizedName : device.localizedName).tag(device.uniqueID) } }
            if !devices.contains(where: { $0.deviceType == .continuityCamera }) {
                Text("使用 iPhone 后置摄像头：两台设备登录同一 Apple 账户，开启 Wi-Fi、蓝牙及连续互通相机，将 iPhone 靠近 Mac 并锁屏。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            CameraPreview(session:camera.session, deviceID:selected).frame(width:520,height:350)
            Text(verbatim: CatalogLanguage.current(status)).font(.caption)
            HStack { Button("关闭") { dismiss() }; Spacer(); Button("拍照识别") {
                ready = false
                camera.capture { result in
                    switch result { case .success(let data): accept(data)
                    case .failure(let error): status = error.localizedDescription; ready = true }
                }
            }.disabled(!ready) }
            }
            }
            if nearby || photo != nil { Text(verbatim: status).font(.caption); Button("关闭") { dismiss() }.disabled(finishing) }
        }.padding().task {
            guard await AVCaptureDevice.requestAccess(for:.video), !Task.isCancelled else { status = "请在系统设置的「隐私与安全性 → 相机」中允许 MedCore 使用相机。"; return }
            discover()
        }.onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasConnectedNotification)) { _ in discover() }
        .onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasDisconnectedNotification)) { _ in discover() }
        .onChange(of:selected) { _, id in
            ready = false
            if !nearby && !id.isEmpty { camera.start(id) { message in if selected == id { ready = message == nil; status = message ?? "" } } }
        }.onChange(of: nearby) { _, enabled in
            if enabled { camera.stop(); ready = false; listen() }
            else {
                receiverID = UUID(); receiver?.stop(); receiver = nil; status = ""
                if !selected.isEmpty { camera.start(selected) { ready = $0 == nil; status = $0 ?? "" } }
            }
        }.onDisappear { receiverID = UUID(); receiver?.stop(); camera.stop() }
    }
}
