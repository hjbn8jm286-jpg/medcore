# Windows 1.0.3（构建 230）官网与桌面发布

- 时间：2026-11-27（上海时区）
- 对齐：Mac MedCore 1.0.3（build 230）官方题库（6696 / 460 / 22 packs）

## 官网下载

- x64：https://getmedcore.com/downloads/MedCore-1.0.3.230-x64-website-setup.zip  
  SHA-256：`f5fc1873c2a614e1643226bcdfdc4628fa7151b67c375d0bf79ca763716b4613`（109,345,272 字节）
- ARM64：https://getmedcore.com/downloads/MedCore-1.0.3.230-arm64-website-setup.zip  
  SHA-256：`b8281e9ad1d250211c17e17111add598dcce962bb944e465149bf1e885b77453`（105,544,057 字节）
- 更新清单：https://api.getmedcore.com/releases/windows/latest.json
- 首页 Windows 卡片与时间线已改为 1.0.3 / 230；旧 1.0.220.0 包仍保留在 downloads。

## 本机 Windows 桌面

- 已安装到 `%LOCALAPPDATA%\MedCore\App`（ARM64，`MedCore.exe` 501760 字节）
- 桌面 `MedCore.lnk` 已指向新安装；inventory `build=230` / `questionCount=6696` / `packCount=22`

## 未包含

- Google 登录、ClassroomLens
- Windows 代码签名（仍为预览包）
