# MedCore Windows 双渠道与 Partner Center（220）

## 本次实际验收
- P408 使用 Windows SDK 10.0.26100 ARM64 MakeAppx，分别打包并解包 ARM64 与 x64 的测试 MSIX。每种架构的 281 个原应用文件逐个 SHA-256 一致，包括 15 个签名题包、2,536 道题和 52 项题库资源。入口是 `MedCore.exe`，不是旧脚本中的 `MedCore.App.exe`。
- 测试版本 `1.0.220.0`，包身份 `MedCore.ReleaseQA` / `CN=MedCore Release QA`。QA 包未签名，未安装，未提交。没有修改 Defender、SmartScreen、开发者设置或任何 Windows 证书信任。此前原生登录窗与教材定位验证是未打包程序验证，不代表 MSIX 安装后的功能已通过。
- 两种架构分别构建。同一 `dotnet publish --self-contained` 的验收产物供两条发布路径使用；在包里不重编译、不替换本机 SQLite、不把教材全文或私人资料打进去。
- 新入口 `Install/package-windows-release.ps1`。`Website` 生成 EXE 安装压缩包，保留现有安装器的构建能力，并在收据中分别记录应用、安装器的实际 Authenticode 状态。`Store` 只构建使用真实商店身份的无签名 MSIX 上传原件；`QA` 独立测试身份，禁止作为商店正式包。旧安装脚本不改，不再用它给 220 Store 正式包重编译。

## 你在 Partner Center 需要做的步骤
1. 从 [Microsoft Store 开发者入口](https://storedeveloper.microsoft.com/) 点 **Get started for free**。以个人名义发布选 **Individual developer**，用个人 Microsoft 账户登录，按页面要求亲自完成证件及自拍验证。若是注册公司持有软件，选 **Company** 并按要求验证法人实体；不要把个人账号当企业账号使用。新注册入口按微软文档免费；若页面显示付费，不付款，检查是否进入旧注册入口。不要在聊天发送证件、密码或验证码。[微软注册指南](https://learn.microsoft.com/en-us/windows/apps/publish/partner-center/open-a-developer-account?tabs=individual)
2. 打开 Partner Center 的 **Apps & Games → New product → MSIX or PWA app**，为 **MedCore** 保留产品名。不要选 MSI/EXE 渠道充当 Store 路径；微软对 Store 的 MSI/EXE 路径要求发行方代码签名，免费的 Store 签名适用 MSIX。产品名若被占用，先报告再定，不擅自改名。[微软分发方式](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/choose-distribution-path)
3. 进入应用 **Product management → Product identity**，复制 **Package/Identity/Name**、**Package/Identity/Publisher**、**Package/Properties/PublisherDisplayName** 的实际值。它们是打包参数，不是账号凭证。由它们生成两份正式身份 MSIX，保持应用 ID MedCore，版本 `1.0.220.0`，末段 0 留给商店，分别为 x64 和 arm64。不要上传内部 QA 身份。软件最低 Windows 版本须依据实测与 .NET 生命周期；当前测试机是 Windows 11 ARM64，x64 已有仿真启动证据，不等于实体 x64 或旧 Windows 10 已验证。[微软 MSIX 包要求](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements)
4. 点 **Start submission**。在 **Pricing and availability** 确认价格、市场与发现范围；如继续免费，Base price 选 **Free**。在 **Properties** 可选教育类，并填写真实可访问的 HTTPS 隐私政策 URL 和支持联系方式。完成 **Age ratings**。停止自动公开可选择 **Publishing hold**，审核通过后再手工控制上线。
5. **Packages** 上传正式身份的 x64 和 ARM64 两个 MSIX（或后续生成的上传文件 / bundle）；等两种架构都通过后台包验证。**Store listings** 至少准备一种支持的语言（先简中，再补英语）、短描述、截图和实际 Store 图标。[微软上传说明](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/upload-app-packages)
6. **Submission options → Restricted capabilities** 说明 `runFullTrust`，提供测试登录的审查说明。准备专用合成学习资料的审核账号，能让审核员完成登录、导入和同步；不要在公开商店文案放测试凭证，更不要用自己的账号。验证完安装、数据、功能和政策后再点 **Submit for certification**。审核与发布成功后 Microsoft Store 对此 MSIX 使用微软签名，不给官网 EXE 补签。[微软提交指南](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/create-app-submission) · [微软免费签名说明](https://learn.microsoft.com/en-us/windows/apps/publish/get-started)

## 商店审核材料草案与上线前测试
- 清单：`Windows.Desktop`、`Executable="MedCore.exe"`、`EntryPoint="Windows.FullTrustApplication"`；包架构必填且互不冒充，原应用字节与题库不改。已有图标派生 44×44、50×50、150×150 PNG，待用 Windows App Certification Kit（WACK）验证。
- 权限说明草案：MedCore 是 Win32/Avalonia 桌面学习应用，需要 `runFullTrust` 运行现有桌面程序、使用系统文件选择器打开用户主动选择的本地资料，以及在用户数据目录使用 SQLite；`internetClient` 用于登录、用户启用的跨设备学习数据同步和用户主动使用的在线功能。不会用权限说明掩盖实际调用。若 Apple 登录使用系统浏览器回传，不预设额外协议权限；先验证现在使用的回传路径，再决定清单扩展。
- 隐私政策：商店填写 [MedCore Privacy Policy](https://getmedcore.com/en/trust/privacy.html)（HTTPS 200 已核验）。历史草稿不用于提交；仍需确认提交版本实际启用的账号、同步和 AI 路径与政策一致。
- 截图：正式 x64/ARM64 包安装后，用合成账户重拍应用实际界面。建议四张真实桌面 PNG：题库/章节筛选、做题与解析、教材导入与定位、学习进度或同步设置（隐藏账户信息、密码和私有资料）。可按 1920×1080 取景；已有网页版、Mac 或旧 Windows 截图不作为这次 MSIX 的完成证据。[微软截图要求](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/screenshots-and-images)
- WACK 与实装：只在可回滚 Windows 测试机走微软支持的测试签名或 Store 测试渠道。内部自签不得标可信生产签名，不关闭安全机制，不在日常机写入信任。
- 两架构分别验：新装/升级/卸载再装；应用目录只读；系统文件选择器从 Documents 和含中文/空格路径导入 TXT/PDF 及现有支持格式，拒绝未选文件；导入副本与原文件互不覆盖；SQLite 开库/并发/重启/版本升级；正常题库全部 2,536 道可过滤；教材书号/页/段落匹配，错版本不跳；Apple 浏览器登录、回到应用、退出以及邮箱登录；跨两个真实测试账号身份边界及同一测试账号两设备同步、离线重放、冲突、重启和恢复。
- 共存与迁移验收：官网下载版与 Store 版不能假设共享安全存储。同一个账户需明确验证数据路径、DPAPI 会话和 SQLite 迁移，先在合成旧档上测试，用可撤回的备份/导入，不自动覆盖已有本地记录。真实审核账号、政策 URL、最终截图、MSIX 实装和同步尚未完成。Mac、Linux 不因 Windows 商店流程停工。
