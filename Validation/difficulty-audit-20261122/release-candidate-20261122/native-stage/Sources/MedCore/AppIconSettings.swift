import SwiftUI
import AppKit
import Darwin

@MainActor
enum MedCoreIcon {
    static let key = "appearance.icon"
    static let accessKey = "appearance.desktopBookmark"
    static let themes = ["Jade", "Ink", "Seal", "Indigo", "Ivory", "Silver", "Silk", "Frost", "Folio", "Meridian", "Academy", "Shanhai"]

    static func image(_ theme: String) -> NSImage? {
        guard themes.contains(theme),
              let url = Bundle.main.url(forResource: theme, withExtension: "png", subdirectory: "IconThemes") else { return nil }
        return NSImage(contentsOf: url)
    }

    static func selectedTheme(defaults: UserDefaults = .standard) -> String {
        let saved = defaults.string(forKey:key) ?? "Jade"
        return themes.contains(saved) ? saved : "Jade"
    }

    static func restore() {
        let defaults = UserDefaults.standard
        guard let icon = image(selectedTheme(defaults:defaults)) else { return }
        NSApp.applicationIconImage = icon
        // Installer replacement can recreate the alias while preferences survive.
        // Reapply the chosen artwork on every launch, not a one-time revision gate.
        _ = updateSavedAlias(icon)
    }

    // Customize a Finder alias. Applying Finder metadata to the signed app itself breaks strict signature validation.
    static func updateAlias(in directory: URL, image: NSImage, target: URL = Bundle.main.bundleURL) -> Bool {
        let alias = directory.appendingPathComponent("MedCore.app")
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: alias.path) {
                try URL.writeBookmarkData(target.bookmarkData(options: .suitableForBookmarkFile,
                    includingResourceValuesForKeys: nil, relativeTo: nil), to: alias)
            }
            guard try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true,
                  try URL(resolvingAliasFileAt: alias).standardizedFileURL == target.standardizedFileURL
            else { return false }
            guard NSWorkspace.shared.setIcon(image, forFile: alias.path, options: []) else { return false }
            // Check persisted Finder custom-icon metadata, not the running Dock tile.
            var finderInfo = [UInt8](repeating:0,count:32)
            let count = finderInfo.withUnsafeMutableBytes { bytes in
                getxattr(alias.path,"com.apple.FinderInfo",bytes.baseAddress,32,0,0)
            }
            guard count == 32 else { return false }
            let flags = UInt16(finderInfo[8]) << 8 | UInt16(finderInfo[9])
            return flags & 0x0400 != 0 && NSWorkspace.shared.icon(forFile:alias.path).isValid
        } catch { return false }
    }

    static func updateSavedAlias(_ image: NSImage) -> Bool {
        guard let data = UserDefaults.standard.data(forKey: accessKey) else { return false }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return false }
        defer { url.stopAccessingSecurityScopedResource() }
        if stale { saveAccess(url) }
        return updateAlias(in: url, image: image)
    }

    static func saveAccess(_ url: URL) {
        if let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: accessKey)
        }
    }
}

struct AppIconSettings: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    private func title(_ theme: String) -> String { titles[theme].map(t) ?? theme }
    private func themeLabel(_ theme: String) -> String {
        let name = title(theme)
        return name == theme ? name : name + " · " + theme
    }
    @AppStorage(MedCoreIcon.key) private var selection = "Jade"
    @State private var desktopStatus = "桌面：本次尚未检查。可点下方按钮应用并验证。"
    @State private var needsDirectory = false
    private let titles = ["Jade":"青玉", "Ink":"墨色", "Seal":"朱印", "Indigo":"靛蓝", "Ivory":"象牙", "Silver":"银辉", "Silk":"绢粉", "Frost":"霜白", "Folio":"书金", "Meridian":"经络", "Academy":"学府", "Shanhai":"山海"]
    @ViewBuilder private var currentIconPreview:some View {

                if let image = MedCoreIcon.image(selection) { Image(nsImage:image).resizable().frame(width:88,height:88).accessibilityHidden(true) }
                VStack(alignment:.leading,spacing:6) {
                    Text(InterfaceLanguage.format("当前选择：%@ · %@", language, title(selection), selection)).font(.headline).fixedSize(horizontal:false,vertical:true)
                    Text(t("大 T 标记 · 小 CM 角标")).font(.caption).foregroundStyle(.secondary)
                    Text(t("选择已保存在本机；下次启动恢复此主题。")).font(.caption)
                }
    }
    var body: some View {
        Section(t("应用图标 · 12 款")) {
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.center,spacing:16) { currentIconPreview }
                VStack(alignment:.leading,spacing:12) { currentIconPreview }
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:108,maximum:136))],alignment:.leading,spacing:12) {
                ForEach(MedCoreIcon.themes,id:\.self) { theme in
                    if let image=MedCoreIcon.image(theme) {
                        Button { apply(theme) } label: {
                            VStack(spacing:5) {
                                Image(nsImage:image).resizable().frame(width:82,height:82)
                                Text(title(theme)).font(.callout)
                                if title(theme) != theme { Text(theme).font(.caption2).foregroundStyle(.secondary) }
                                Label(t(selection == theme ? "已选择" : "选择"),systemImage:selection == theme ? "checkmark.circle.fill" : "circle").font(.caption)
                            }.frame(maxWidth:.infinity).padding(8)
                                .background(selection == theme ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.04),in:RoundedRectangle(cornerRadius:12))
                                .overlay(RoundedRectangle(cornerRadius:12).stroke(selection == theme ? Color.accentColor : Color.clear,lineWidth:2))
                        }.buttonStyle(HoverButtonStyle()).accessibilityLabel(themeLabel(theme)).accessibilityValue(t(selection == theme ? "已选择" : "未选择"))
                    }
                }
            }
            VStack(alignment:.leading,spacing:6) {
                Text(t(desktopStatus)).font(.caption)
                Text(t("Dock：运行时显示所选主题；退出后原应用仍显示安装包图标。此处不会修改签名包或安装扩展。")).font(.caption).foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:6) {
                    Button(t("更新并检查快捷方式数据")) {
                        guard let image=MedCoreIcon.image(selection) else { return }
                        applyDesktop(image)
                    }
                    if needsDirectory { Button(t("选择桌面文件夹…")) { if let image=MedCoreIcon.image(selection) { chooseDirectory(image) } } }
                }
            }
        }
    }
    private func apply(_ theme:String) {
        guard let image=MedCoreIcon.image(theme) else { return }
        selection=theme; NSApp.applicationIconImage=image; applyDesktop(image)
    }
    private func applyDesktop(_ image:NSImage) {
        let updated=MedCoreIcon.updateSavedAlias(image)
        needsDirectory = !updated
        desktopStatus = updated ? "桌面：图标数据已写入，自定义标记已检查。Finder 画面可能有缓存，尚未确认显示已更新。" : "桌面：未能完成更新或验证。可能未授权、位置失效或同名文件不是本应用快捷方式。没有覆盖其他文件。"
    }
    private func chooseDirectory(_ image:NSImage) {
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.allowsMultipleSelection=false
        panel.directoryURL=FileManager.default.urls(for:.desktopDirectory,in:.userDomainMask).first
        panel.message=t("选择桌面文件夹，只更新指向本应用的 MedCore 快捷方式。")
        guard panel.runModal() == .OK, let directory=panel.url else { desktopStatus="桌面：已取消授权，未更新；主题选择仍已保存。"; return }
        let scoped=directory.startAccessingSecurityScopedResource();defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        let updated=MedCoreIcon.updateAlias(in:directory,image:image)
        needsDirectory = !updated
        if updated { MedCoreIcon.saveAccess(directory) }
        desktopStatus=updated ? "桌面：图标数据写入成功，标记已检查；Finder 画面尚未确认。" : "桌面：更新或验证失败，未覆盖其他文件。请确认选的是桌面且同名项是本应用快捷方式。"
    }
}

@MainActor func checkIconProfiles() throws {
    guard MedCoreIcon.themes.count == 12, Set(MedCoreIcon.themes).count == 12,
          MedCoreIcon.themes.allSatisfy({ MedCoreIcon.image($0) != nil }) else {
        throw NSError(domain:"MedCoreIconChecks",code:1)
    }
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreIconAliasFixture-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:root) }
    let target=Bundle.main.bundleURL
    let originalIcon=try Data(contentsOf:target.appendingPathComponent("Contents/Resources/MedCore.icns"))
    guard MedCoreIcon.updateAlias(in:root,image:MedCoreIcon.image("Jade")!,target:target) else { throw NSError(domain:"MedCoreIconChecks",code:3) }
    guard try Data(contentsOf:target.appendingPathComponent("Contents/Resources/MedCore.icns")) == originalIcon else { throw NSError(domain:"MedCoreIconChecks",code:4) }
    try FileManager.default.removeItem(at:root.appendingPathComponent("MedCore.app"))
    try Data("do not overwrite".utf8).write(to:root.appendingPathComponent("MedCore.app"))
    guard !MedCoreIcon.updateAlias(in:root,image:MedCoreIcon.image("Frost")!,target:target), try String(contentsOf:root.appendingPathComponent("MedCore.app"),encoding:.utf8)=="do not overwrite" else { throw NSError(domain:"MedCoreIconChecks",code:5) }
    print("Isolated Jade alias custom-metadata check passed (not visual verification); target untouched; conflicting file preserved")
    let suite="MedCoreSyntheticIconProfileChecks"
    let defaults=UserDefaults(suiteName:suite)!
    if CommandLine.arguments.contains("--icon-check-save") {
        defaults.set("Frost",forKey:MedCoreIcon.key); defaults.synchronize()
        print("Icon fixture saved: Frost; twelve assets loaded")
    } else {
        guard MedCoreIcon.selectedTheme(defaults:defaults)=="Frost" else { throw NSError(domain:"MedCoreIconChecks",code:2) }
        defaults.removePersistentDomain(forName:suite); defaults.synchronize()
        print("Icon fixture restored across processes: Frost; twelve assets loaded; fixture removed")
    }
}
