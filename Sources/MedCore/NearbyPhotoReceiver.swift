import Foundation
import Network
import Darwin
import ImageIO

/// A single-use upload address, bound to a local Ethernet/Wi-Fi interface.
final class NearbyPhotoReceiver: @unchecked Sendable {
    // Each request buffer is accessed only on the listener queue.
    private final class RequestBuffer: @unchecked Sendable { var bytes = Data() }
    private let queue = DispatchQueue(label: "app.medcore.nearby-photo")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var received = false
    private let path = "/" + UUID().uuidString
    private let limit = 25 * 1024 * 1024
    private let event: @MainActor @Sendable (Result<URL, Error>) -> Void
    private let photo: @MainActor @Sendable (Data) -> Void

    init(event: @escaping @MainActor @Sendable (Result<URL, Error>) -> Void,
         photo: @escaping @MainActor @Sendable (Data) -> Void) {
        self.event = event
        self.photo = photo
    }

    private static func host() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var ptr = first
        var addresses: [(String, String)] = []
        while let entry = ptr?.pointee {
            ptr = entry.ifa_next
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge"),
                  let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                addresses.append((name, String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)))
            }
        }
        return addresses.sorted { $0.0 < $1.0 }.first?.1
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                guard let host = Self.host() else { throw NSError(domain: "NearbyPhoto", code: 1, userInfo: [NSLocalizedDescriptionKey:"请先连接 Wi-Fi 或热点。"]) }
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = .hostPort(host: .init(host), port: .any)
                let listener = try NWListener(using: params)
                self.listener = listener
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard let self else { return }
                    if case .ready = state, let port = listener?.port,
                       let url = URL(string: "http://" + host + ":" + String(port.rawValue) + self.path) {
                        Task { @MainActor in self.event(.success(url)) }
                    } else if case .failed(let error) = state {
                        Task { @MainActor in self.event(.failure(error)) }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    guard let self, self.connections.count < 4 else { connection.cancel(); return }
                    let key = ObjectIdentifier(connection)
                    self.connections[key] = connection
                    connection.stateUpdateHandler = { [weak self] state in
                        if case .cancelled = state { self?.connections.removeValue(forKey: key) }
                        if case .failed = state { self?.connections.removeValue(forKey: key) }
                    }
                    connection.start(queue: self.queue)
                    self.queue.asyncAfter(deadline: .now() + 90) { [weak connection] in connection?.cancel() }
                    self.read(connection, buffer: RequestBuffer(), headerEnd: nil, length: 0)
                }
                listener.start(queue: self.queue)
            } catch { Task { @MainActor in self.event(.failure(error)) } }
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.connections.values.forEach { $0.cancel() }
        }
    }

    private func reply(_ connection: NWConnection, _ status: String, _ body: String, html: Bool = false) {
        let type = html ? "text/html" : "text/plain"
        let headers = "HTTP/1.1 " + status + "\r\nContent-Type: " + type + "; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: " + String(body.utf8.count) + "\r\n\r\n"
        connection.send(content: Data((headers + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func read(_ connection: NWConnection, buffer: RequestBuffer, headerEnd: Int?, length: Int) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            guard error == nil, let data, !data.isEmpty else { connection.cancel(); return }
            buffer.bytes.append(data)
            var start = headerEnd
            var size = length
            if start == nil {
                let bytes = buffer.bytes
                guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                    if bytes.count > 8192 || done { connection.cancel() } else { self.read(connection, buffer: buffer, headerEnd: nil, length: 0) }
                    return
                }
                guard end.lowerBound <= 8192, let headers = String(data: bytes[..<end.lowerBound], encoding: .utf8) else { connection.cancel(); return }
                let lines = headers.components(separatedBy: "\r\n")
                let request = lines[0].split(separator: " ")
                guard request.count == 3, String(request[1]) == self.path else { self.reply(connection,"404 Not Found",""); return }
                if request[0] == "GET" { self.reply(connection,"200 OK",Self.page,html:true); return }
                let lengths = lines.dropFirst().filter { $0.lowercased().hasPrefix("content-length:") }
                guard request[0] == "POST", lengths.count == 1, let count = Int(lengths[0].dropFirst(15).trimmingCharacters(in:.whitespaces)), (1...self.limit).contains(count) else { self.reply(connection,"400 Bad Request","请选择 25 MB 以内的照片"); return }
                start = end.upperBound
                size = count
            }
            guard let start else { return }
            if buffer.bytes.count == start + size {
                let image = buffer.bytes.subdata(in: start..<(start + size))
                guard !self.received, let source = CGImageSourceCreateWithData(image as CFData,nil), CGImageSourceGetCount(source) > 0 else { self.reply(connection,"400 Bad Request","请重新选择照片"); return }
                self.received = true
                self.listener?.cancel()
                self.reply(connection,"200 OK","照片已传给 Mac，可以在 Mac 上校正方向。")
                Task { @MainActor in self.photo(image) }
            } else if done || buffer.bytes.count > start + size { connection.cancel() }
            else { self.read(connection, buffer: buffer, headerEnd: start, length: size) }
        }
    }

    private static let page = """
    <!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>MedCore · 拍照导入</title><style>body{font:18px system-ui;margin:8vh auto;padding:20px;max-width:32em}button,input{font:inherit;margin:1em 0}</style>
    <h1>MedCore</h1><label>拍照或选择照片（最大 25 MB）<br><input id="file" type="file" accept="image/*" capture="environment"></label>
    <button id="send" disabled>传给 Mac</button><p id="status" role="status"></p>
    <script>const f=document.querySelector('#file'),b=document.querySelector('#send'),s=document.querySelector('#status');
    f.onchange=()=>{b.disabled=!f.files.length||f.files[0].size>26214400;s.textContent=b.disabled?'请选择 25 MB 以内的照片':''};
    b.onclick=async()=>{b.disabled=true;s.textContent='正在传送…';try{const r=await fetch(location.pathname,{method:'POST',body:f.files[0]});s.textContent=await r.text();if(!r.ok)b.disabled=false}catch{b.disabled=false;s.textContent='连接中断，请检查 Wi-Fi 后重试'}};</script></html>
    """
}
