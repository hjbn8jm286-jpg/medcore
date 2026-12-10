# iOS 本地化评估（2026-11-23）

> 状态：**已完成**。方案 A 已实施——拆分 `CatalogLanguage`/`LocalAssets` 后把 20 个文件加入
> iOS target，共享视图统一走 `InterfaceLanguage`，iOS 因此获得与 macOS 相同的 11 种语言。
> 下文保留评估过程，作为后续新增语言的参考。

结论：**可以做到，但不是"接一下"**。当前 iOS 端是中文硬编码，共享视图在 iOS 分支上
`t(key)` 直接返回 key 本身。要做到与 macOS 一致的 13 语言，需要先把两处耦合拆开。

## 现状

| 部分 | 现状 |
|---|---|
| `MobileApp.swift`（iOS 专属界面） | 中文硬编码，约 40 条用户可见字符串 |
| `AppleAccountView` / `DocumentLibraryView` / `AccountMethodsView`（共享） | 用 `#if os(macOS)` 包住本地化；iOS 分支 `t(key)` 原样返回 |
| `InterfaceLanguage` + 12 个 `*Translations` 文件 | 只在 macOS target 编译（pbxproj 未包含） |
| `CatalogLanguage.format`（翻译回落链） | 在 `CatalogLabel.swift`，该文件 `import SwiftUI` 且定义 `LocalAssets` |
| `SettingsMainStrings` / `SettingsAppearanceStrings` / `SettingsAccountStrings` | 被 `InterfaceLanguage.entries` 引用，位于独立的 Swift 文件 |

## 要拆的耦合

1. **`CatalogLabel.swift` 混装了两件事**：`CatalogLanguage`（纯查表）与 `LocalAssets`（SwiftUI 资源）。
   需要把 `CatalogLanguage` 拆到独立 Foundation-only 文件，才能进 iOS target。
2. **`Settings*Strings` 三个类型**被翻译聚合器引用，若其中任何一个依赖 AppKit，
   同样要拆出纯数据版本。
3. **`pbxproj` 需要新增 14 个源文件**到 iOS target（InterfaceLanguage + 12 张表 + 拆分后的 CatalogLanguage），
   需要确认没有其他 AppKit 依赖。

## 工作量估计

| 步骤 | 说明 | 预估 |
|---|---|---|
| 拆分 `CatalogLanguage` / `Settings*Strings` | 纯搬移 + 去掉 UI 依赖 | 半天 |
| 把 14 个文件加入 iOS target 并解决编译错误 | pbxproj + 逐文件修复 | 半天到一天 |
| 共享视图的 iOS 分支改用 `InterfaceLanguage` | 删掉 `#if os(macOS)` 的降级分支 | 半天 |
| iOS 专属字符串补英文（约 40 条） | 新增一张 `MobileInterfaceTranslations` | 半天 |
| 验证 | 新增 UI 测试：`-AppleLanguages (en)` 断言英文界面 | 半天 |

合计约 **2–3 个工作日**，且期间 iOS 构建必须保持通过。

## 两个可选方案

**A. 完整方案（推荐如果要做）**
按上面的步骤把 macOS 的翻译体系复用到 iOS，一次拿到 11 种语言，长期维护成本最低
（新增文案只需要加一张表，两端同源）。

**B. 最小方案**
只在 iOS 专属界面加一张 `[String: [String:String]]` 小表（中文/英文），共享视图保持中文。
约半天，但会出现"iOS 设置页中文、业务页英文"的割裂，不推荐对外发布。

## 建议

- 如果 1.0 **只面向中文用户**：保持现状，把「界面语言：中文」写进 App Store 描述，
  避免用户预期错位。
- 如果 1.0 **要面向海外**：走方案 A，并预留 2–3 天，期间不要并行大改 iOS 界面。

当前路线图把这项标为**产品决策**，不是工程遗漏。
