import SwiftUI
import WebKit
import ObjectiveC

struct ContentView: View {
    @State private var gatewayURL: String = ContentView.defaultGatewayURL()
    @State private var showSettings = false

    private static func defaultGatewayURL() -> String {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let plat = isPad ? "ipad" : "iphone"
        let name = isPad ? "iPad-Air-M4" : "iPhone-17-Pro"
        return "https://192.168.31.71:8443/?auto=\(plat)&name=\(name)&autoenroll=1&_=\(Int(Date().timeIntervalSince1970))"
    }

    var body: some View {
        NavigationStack {
            GatewayWebView(urlString: gatewayURL)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("VELTRIX")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("网关") { showSettings = true }
                    }
                }
                .sheet(isPresented: $showSettings) {
                    Form {
                        TextField("网关 URL", text: $gatewayURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("保存并重载") {
                            UserDefaults.standard.set(gatewayURL, forKey: "vx_gateway")
                            showSettings = false
                        }
                        Button("恢复默认 HTTPS") {
                            UserDefaults.standard.removeObject(forKey: "vx_gateway")
                            gatewayURL = ContentView.defaultGatewayURL()
                            showSettings = false
                        }
                    }
                    .presentationDetents([.medium])
                }
                .onAppear {
                    if let saved = UserDefaults.standard.string(forKey: "vx_gateway"),
                       saved.hasPrefix("http://") {
                        UserDefaults.standard.removeObject(forKey: "vx_gateway")
                        gatewayURL = ContentView.defaultGatewayURL()
                    }
                }
        }
    }
}

final class GatewayNav: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let msg = "<html><body style='font: -apple-system-body;padding:24px'><h3>加载失败</h3><p>\(error.localizedDescription)</p></body></html>"
        webView.loadHTMLString(msg, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

struct GatewayWebView: UIViewRepresentable {
    let urlString: String

    func makeCoordinator() -> GatewayNav { GatewayNav() }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        if let url = URL(string: urlString) {
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if let url = URL(string: urlString), uiView.url?.absoluteString != urlString {
            uiView.navigationDelegate = context.coordinator
            uiView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        }
    }
}
