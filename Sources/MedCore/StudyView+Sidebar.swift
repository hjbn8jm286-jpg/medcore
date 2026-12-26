import SwiftUI
import AppKit
import MedCoreCore

extension StudyView {
    var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarHeading("学习")
                    ForEach(StudyScope.allCases, id: \.self) { value in
                        sidebarRow(navText(value.rawValue), icon: value.icon, selected: workspace == .study && scope == value) {
                            openHome(.study, studyScope: value)
                        }
                    }
                    sidebarRow(navText("组卷模考"), icon: "doc.badge.clock", selected: inlinePaperOpen) { openPaperInline() }
                    sidebarRow(navText("知识点"), icon: "text.book.closed", selected: workspace == .knowledge) {
                        openHome(.knowledge)
                    }
                    sidebarHeading("教材与题库")
                    VStack(alignment: .leading, spacing: 2) {
                        sidebarRow(InterfaceLanguage.format("全部教材（%lld）", locale.identifier, Int64(SubjectResourcePlan.builtIn.count)), icon: "books.vertical", selected: workspace == .resources && libraryBook == nil) { openHome(.resources) }
                        SidebarRowLabel(title: navText("切换已安装教材"), icon: "books.vertical", accessory: "chevron.up.chevron.down")
                            .accessibilityHidden(true)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
                            .overlay {
                                SidebarControl(title: navText("切换已安装教材")) { choosingInstalledBank.toggle() }
                            }
                            .popover(isPresented: $choosingInstalledBank) { installedBankPicker }
                        if let section = sidebarSubject {
                            DisclosureGroup {
                                sidebarContents(section)
                            } label: { SidebarRowLabel(title: CatalogLanguage.title(section.id, locale.identifier), icon: section.id.hasPrefix("私人 · ") ? "lock.doc" : "book.closed") }
                        }
                    }.disclosureGroupStyle(SidebarDisclosureStyle())
                    sidebarHeading("工作空间")
                    sidebarRow(navText("教材资源库"), icon: "books.vertical", selected: workspace == .resources) { openHome(.resources) }
                    sidebarRow(navText("个人管理"), icon: "person.crop.circle", selected: workspace == .personal) { openHome(.personal) }
                    sidebarRow(navText("导入与导出"), icon: "square.and.arrow.up", selected: workspace == .exchange) { openHome(.exchange) }
                }.padding(.horizontal, 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                sidebarRow(navText("设置"), icon: "gearshape", selected: false) {
                    openSettings(); NotificationCenter.default.post(name: MedCoreSettings.showHome, object: nil)
                }
                HStack(spacing: 8) {
                    Circle().fill(.green).frame(width: 5, height: 5).frame(width: 18)
                    Text(navText("本机保存")); Spacer(); Image(systemName: "internaldrive")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).frame(minHeight: 24)
            }.padding(.horizontal, 8).padding(.bottom, 6)
        }
    }

    var sidebarSubject: TextbookSection? {
        let installed = TextbookSection.build(books, resources: installedBooks)
        if catalogActive, let subject = practiceCatalogSubject {
            return installed.first { $0.id == subject } ?? TextbookSection(id: subject, chapters: [])
        }
        return installed.first { section in section.chapters.contains { $0.id == book } }
    }

    func selectTextbook(_ subject: String) {
        choosingInstalledBank = false
        inlinePaperOpen = false
        originalTextOpen = false
        openHome(.study)
        openSubject(subject)
    }

    var installedBankPicker: some View {
        let installed = TextbookSection.build(books, resources: installedBooks)
        let installedNames = Set(installed.map(\.id))
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !installed.isEmpty {
                    sidebarHeading("已安装")
                    ForEach(installed) { section in
                        if SubjectResourcePlan.builtIn.contains(where: { $0.title == section.id }) {
                            textbookSwitchRow(section.id)
                        } else {
                            DisclosureGroup {
                                bankControls(section.chapters, menu: false)
                            } label: { CatalogLabel(section.id) }
                        }
                    }
                }
                ForEach(SubjectResourcePlan.categories) { category in
                    let remaining = category.courses.filter { !installedNames.contains($0.title) }
                    if !remaining.isEmpty {
                        DisclosureGroup {
                            ForEach(remaining) { course in
                                textbookSwitchRow(course.title, label: course.displayTitle)
                            }
                        } label: { CatalogLabel(category.title).font(.headline) }
                    }
                }
            }.padding(12)
        }.frame(width: 320, height: 430).disclosureGroupStyle(SidebarDisclosureStyle())
    }

    func textbookSwitchRow(_ subject: String, label: String? = nil) -> some View {
        Button { selectTextbook(subject) } label: {
            SidebarRowLabel(title: CatalogLanguage.title(label ?? subject, locale.identifier), icon: "book.closed",
                            accessory: catalogActive && practiceCatalogSubject == subject ? "checkmark" : "chevron.forward")
        }.buttonStyle(HoverButtonStyle())
    }

    func navText(_ key: String) -> String { InterfaceLanguage.text(key, locale.identifier) }

    func sidebarHeading(_ title: String) -> some View {
        Text(navText(title)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 9)
    }

    func sidebarRow(_ title: String, icon: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        SidebarRowLabel(title: CatalogLanguage.title(title, locale.identifier), icon: icon, selected: selected)
            .foregroundStyle(selected ? Color.accentColor : .primary)
            .accessibilityHidden(true)
            .background(selected ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay { SidebarControl(title: title, icon: icon, selected: selected, action: action) }
    }

    @ViewBuilder func sidebarContents(_ section: TextbookSection, menu: Bool = false) -> some View {
        if let versions = ApprovedTextbook.books[section.id],
           let edition = (catalogActive && practiceCatalogSubject == section.id ? currentEdition : nil)
                ?? versions.first(where: { $0.editionID == StudyEditionPreference.saved(section.id) })
                ?? versions.first(where: { version in installedBooks.contains { $0.questionCount > 0 && editionMatches($0, version) } })
                ?? versions.first {
            ForEach(edition.chapters, id: \.title) { entry in
                chapterControl(entry.title, menu: menu, selected: workspace == .study && catalogActive && practiceCatalogSubject == section.id && catalogChapter == entry.title) {
                    openHome(.study); openSubject(section.id)
                    directoryEdition = edition.editionID; catalogChapter = entry.title
                    catalogSection = entry.sections.isEmpty ? "" : nil
                }
            }
            if edition.chapters.isEmpty { CatalogLabel("章节目录待接入").foregroundStyle(.secondary) }
            let other = section.chapters.filter { item in
                guard let pack = installedBooks.first(where: { $0.displayTitle == item.id }), editionMatches(pack, edition) else { return false }
                return !edition.chapters.contains { $0.title == item.sidebarTitle || item.title.hasPrefix($0.title + " · ") }
            }
            if !other.isEmpty {
                if menu {
                    Menu("复习与其他题库") { bankControls(other, menu: true) }
                } else {
                    DisclosureGroup("复习与其他题库") { bankControls(other, menu: false) }
                }
            }
        } else if section.chapters.isEmpty { CatalogLabel("章节目录待接入")
        } else {
            bankControls(section.chapters, menu: menu)
        }
    }

    @ViewBuilder func chapterControl(_ title: String, menu: Bool, selected: Bool, action: @escaping () -> Void) -> some View {
        if menu { Button(action: action) { CatalogLabel(title) } }
        else { sidebarRow(title, selected: selected, action: action) }
    }

    func bankControls(_ items: [TextbookSection.Chapter], menu: Bool) -> some View {
        ForEach(items) { item in
            chapterControl(item.sidebarTitle, menu: menu, selected: workspace == .study && book == item.id && chapter.isEmpty) {
                choosingInstalledBank = false
                chooseBook(item.id)
            }
        }
    }

    var mistakeMenu: some View {
        Menu {
            Button("移除所选错题…") { mistakeRemoval = .selection(selectedIDs) }.disabled(selectedIDs.isEmpty)
            Button("清空错题本…", role: .destructive) { mistakeRemoval = .all }
        } label: { Label("管理错题", systemImage: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize()
        .alert("移除错题标记？", isPresented: Binding(get: { mistakeRemoval != nil }, set: { if !$0 { mistakeRemoval = nil } }), presenting: mistakeRemoval) { action in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                Task {
                    do {
                        switch action {
                        case .all: try await store?.clearMistakes()
                        case .selection(let ids): try await store?.removeMistakes(ids)
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { action in
            switch action {
            case .all: Text("将清空所有教材的错题标记，保留题目、答题记录、收藏和笔记。")
            case .selection(let ids): Text("将移除所选的 \(ids.count) 条错题标记。")
            }
        }
    }

    var subjectMenu: some View {
        Menu {
            ForEach(SubjectResourcePlan.categories) { category in
                Menu {
                    ForEach(category.courses) { course in
                        Button {
                            openSubject(course.title)
                        } label: { CatalogLabel(course.displayTitle) }
                    }
                } label: { CatalogLabel(category.title) }
            }
        } label: { CatalogLabel("教材版本") }.controlSize(.small)
    }
}
