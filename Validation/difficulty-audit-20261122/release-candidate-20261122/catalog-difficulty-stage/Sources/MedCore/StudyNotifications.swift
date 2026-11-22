import MedCoreCore
import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class StudyNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = StudyNotifications()
    static let dailyKey = "notifications.review.enabled"
    static let minutesKey = "notifications.review.minutes"
    static let chaptersKey = "notifications.chapters.enabled"
    static let dailyID = "medcore.review.daily"
    static let testID = "medcore.review.test"
    static var bundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func dailyRequest(minutes: Int) -> UNNotificationRequest {
        let clock = min(1439, max(0, minutes))
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: clock / 60, minute: clock % 60), repeats: true)
        return UNNotificationRequest(identifier: dailyID, content: content(body: "到复习时间了，打开错题本继续练习。", route: "mistakes"), trigger: trigger)
    }
    private static func content(body: String, route: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "MedCore"
        let language = UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"
        content.body = InterfaceLanguage.text(body, language)
        content.sound = .default
        content.userInfo = ["destination": route]
        return content
    }
    func register() {
        guard Self.bundled else { return }
        UNUserNotificationCenter.current().delegate = self
    }
    func requestAccess() async throws {
        guard Self.bundled else { throw StudyNotificationError.unbundled }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .authorized || status == .provisional { return }
        guard status == .notDetermined, try await center.requestAuthorization(options:[.alert,.sound]) else {
            throw StudyNotificationError.denied
        }
    }
    func setDaily(_ enabled: Bool, minutes: Int) async throws {
        guard Self.bundled else { throw StudyNotificationError.unbundled }
        let center = UNUserNotificationCenter.current()
        if enabled {
            try await requestAccess()
            try await center.add(Self.dailyRequest(minutes:minutes))
        } else {
            center.removePendingNotificationRequests(withIdentifiers:[Self.dailyID])
            center.removeDeliveredNotifications(withIdentifiers:[Self.dailyID])
        }
    }
    func test() async throws {
        try await requestAccess()
        let content = Self.content(body:"测试通知已送达。",route:"mistakes")
        try await UNUserNotificationCenter.current().add(.init(identifier:Self.testID,content:content,trigger:nil))
    }
    func chapterInstalled(_ title: String, id: UUID) async {
        guard Self.bundled, UserDefaults.standard.bool(forKey: Self.chaptersKey) else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = Self.content(body:"教材章节已安装",route:"resources")
        content.body += " · " + CatalogLanguage.current(title)
        try? await center.add(.init(identifier:"medcore.chapter." + id.uuidString, content:content, trigger:nil))
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = response.notification.request.content.userInfo["destination"] as? String,
              ["mistakes","resources"].contains(route), let url = URL(string:"medcore://study/" + route) else { return }
        await MainActor.run {
            NSWorkspace.shared.open([url], withApplicationAt:Bundle.main.bundleURL, configuration:.init(), completionHandler:nil)
        }
    }
}

private enum StudyNotificationError: LocalizedError {
    case unbundled, denied
    var key: String { self == .denied ? "请在系统设置的通知中允许 MedCore 发送通知。" : "请在 MedCore 应用中设置通知。" }
    var errorDescription: String? {
        let language = UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"
        return InterfaceLanguage.text(key, language)
    }
}

struct StudyNotificationSettings: View {
    @AppStorage(StudyNotifications.dailyKey) private var daily = false
    @AppStorage(StudyNotifications.minutesKey) private var minutes = 20 * 60
    @AppStorage(StudyNotifications.chaptersKey) private var chapters = false
    @Environment(\.scenePhase) private var phase
    @State private var denied = false
    @State private var busy = false
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @State private var message: CloudInterfaceMessage?
    @ObservedObject private var remote = RemoteAnnouncements.shared
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    private let service = StudyNotifications.shared
    var body: some View {
        Section(t("通知")) {
            Toggle(t("每日复习提醒"), isOn: Binding(get:{daily},set:{ value in
                update { try await service.setDaily(value,minutes:minutes); daily=value }
            }))
            if daily {
                DatePicker(t("提醒时间"), selection:Binding(get:{
                    Calendar.current.date(from:DateComponents(hour:minutes/60,minute:minutes%60)) ?? .now
                },set:{ date in
                    let clock = Calendar.current.dateComponents([.hour,.minute],from:date)
                    let value = (clock.hour ?? 20)*60 + (clock.minute ?? 0)
                    update { try await service.setDaily(true,minutes:value); minutes=value }
                }),displayedComponents:.hourAndMinute)
            }
            Toggle(t("教材章节安装提醒"),isOn:Binding(get:{chapters},set:{ value in
                update { if value { try await service.requestAccess() }; chapters=value }
            }))
            Toggle(t("接收新教材等公告"), isOn:Binding(get:{remote.enabled},set:{ value in
                update { if value { try await remote.enable() } else { remote.disable() } }
            }))
            if !remote.status.isEmpty { Text(t(remote.status)).font(.caption) }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button(t("发送测试通知")) { update { try await service.test() } }
                    if busy { ProgressView().controlSize(.small) }
                }
                if denied {
                    Button(t("打开系统通知设置")) {
                        if let url=URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if let message { Text(message.rendered(language)).font(.caption) }
            else if denied { Text(t("请在系统设置的通知中允许 MedCore 发送通知。")).font(.caption) }
        }.disabled(busy)
        .task { await readPermission() }
        .onChange(of:endpoint) { remote.refresh() }
        .onChange(of:phase) { if phase == .active { Task { await readPermission() } } }
    }
    private func update(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy=true; message=nil
        Task {
            defer { busy=false }
            do { try await action() } catch let error as StudyNotificationError { message = .key(error.key) }
            catch let error as AnnouncementConfigurationError { message = .key(error.key) }
            catch { message = .diagnostic(error.localizedDescription) }
            await readPermission()
        }
    }
    private func readPermission() async {
        guard StudyNotifications.bundled else { return }
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
