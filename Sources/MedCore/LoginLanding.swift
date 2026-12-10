import SwiftUI
import AppKit
import MedCoreCore

struct LoginGate<Content: View>: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @AppStorage("account.apple.userID") private var account = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @State private var accepted: [String]?
    @State private var checking = true
    @State private var lookupFailed = false
    @State private var retry = 0
    var showsWelcome = false
    @State private var continued = false
    @ViewBuilder let content: () -> Content

    private var identity: [String] { [account, origin, endpoint] }
    var body: some View {
        Group {
            if !account.isEmpty && accepted == identity {
                if showsWelcome && !continued {
                    LoginLanding(resume: { continued = true })
                } else { content() }
            } else if checking && !account.isEmpty && origin == endpoint {
                ProgressView()
            } else if lookupFailed && !account.isEmpty {
                VStack {
                    Text(InterfaceLanguage.text("登录凭证暂不可用", language))
                    Button(InterfaceLanguage.text("重试", language)) { retry += 1 }
                }
            } else {
                LoginLanding()
            }
        }
        .modifier(AppleAuthorizationMonitor())
        .task(id: accepted) {
            guard let accepted, accepted == identity, let url = URL(string: origin),
                  HTTPSyncTransport.accepts(endpoint: url) else { return }
            let keys = KeychainStore()
            while !Task.isCancelled && identity == accepted {
                do {
                    guard let token = try await keys.read("sync-token:" + accepted[0]) else { return }
                    try await SessionRenewal.renew(userID: accepted[0], endpoint: url, token: token, keys: keys)
                    try await Task.sleep(for: .seconds(86400))
                } catch {
                    // Offline study remains available while the server is unreachable.
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                }
            }
        }
        .onChange(of: account) { previous, next in
            continued = previous.isEmpty && !next.isEmpty
        }
        .task(id: identity + [String(retry)]) {
            accepted = nil
            lookupFailed = false
            guard !account.isEmpty, !origin.isEmpty, origin == endpoint else { checking = false; return }
            let captured = identity
            checking = true
            do {
                let token = try await KeychainStore().read("sync-token:" + account)
                guard !Task.isCancelled, identity == captured else { return }
                if token?.isEmpty == false { accepted = captured }
                else { account = ""; origin = "" }
            } catch {
                guard !Task.isCancelled, identity == captured else { return }
                lookupFailed = true
            }
            checking = false
        }
    }
}

private struct LoginPill: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 42)
            .modifier(ButtonFeedback(pressed: configuration.isPressed, capsule: true))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.3)))
            .contentShape(Capsule()).opacity(enabled ? 1 : 0.55)
    }
}

private struct LoginLanding: View {
    var resume: (() -> Void)? = nil
    private enum Route { case home, email, register }
    @State private var route = Route.home
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private var actions: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let resume {
                Button(InterfaceLanguage.text("继续学习", language), action: resume)
                    .keyboardShortcut(.defaultAction).buttonStyle(LoginPill())
            } else if route == .home {
                VStack(spacing: 10) {
                    GoogleAccountView()
                    AppleAccountView()
                    Button { route = .email } label: { Label(InterfaceLanguage.text("邮箱登录", language), systemImage: "envelope") }
                    Button(InterfaceLanguage.text("邮箱注册", language)) { route = .register }
                }.buttonStyle(LoginPill())
            } else {
                Button { route = .home } label: { Label(InterfaceLanguage.text("返回", language), systemImage: "chevron.backward") }
                    .buttonStyle(HoverButtonStyle()).foregroundStyle(.secondary)
                EmailAccountView(startRegistering: route == .register, landing: true)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)
                    VStack(spacing: 10) {
                        Text(verbatim: "T")
                            .font(.system(size: 112, weight: .bold, design: .serif))
                            .accessibilityHidden(true)
                        Text(verbatim: "MedCore")
                            .font(.system(size: 36, weight: .semibold, design: .serif))
                    }
                    Spacer(minLength: 30)
                    actions.frame(maxWidth: 380)
                }
                .padding(32)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
        }
        .frame(minWidth: 420, minHeight: 450)
        .background(Color(nsColor: .textBackgroundColor))
    }
}
