# MedCore 真实账号与私人文件恢复验收

2026-11-21。真实邮箱和 Apple 系统授权在 Mac 上完成，账号写入独立测试库。移动端文件测试使用另一套隔离数据库和测试账号。生产数据库、现有用户文件和桌面正式安装均未修改。

| 验收项 | 实际结果 |
|---|---|
| 真实身份绑定与解绑 | 签名测试客户端用 Gmail 转发 MedCore 生成的验证码到指定 QQ 邮箱。通过邮箱验证后绑定 Apple，再用 Apple 验证解绑邮箱、用新验证码重新绑定邮箱、验证邮箱解绑 Apple。第二轮重新绑定后，使用单独的 Apple 登录入口取得同一 User ID，最后解绑成功。两轮共产生 14 条成功的认证接口记录。生产 SMTP 和生产绑定接口未计入验收。 |
| 服务端自动化 | 61 个测试通过，0 失败，0 跳过。覆盖认证、冲突、账号隔离、备份恢复及原有功能。私人文件测试核对文件内容、范围读取、重复写入、版本冲突、偏好值边界、删除测试账号、另一账号数据保留，以及静止文件卷复制到新目录后的恢复。 |
| Mac 回归 | 桌面客户端编译成功。账号专项输出 8 条 PASS，综合回归输出 43 条 PASS。这是各程序的通过记录，部分覆盖重叠。 |
| 安装包和系统授权 | 独立 iPhone/iPad 通用客户端可编译，开发签名通过严格校验，包含 Sign in with Apple 权限。移动端使用与 Mac 共享的登录方式管理界面、Apple 授权流程和业务同步适配器。 |
| iPhone 和 iPad 界面 | 在 iPhone 18 Pro 和 iPad Pro 13 英寸模拟器安装应用。使用应用的邮箱密码登录入口，从空目录恢复 PDF、PNG、第 2 页、字号 21、深色和名称降序。iPad 在界面内改到第 3 页、字号 22。卸载 iPhone 模拟器应用、重装登录后恢复第 3 页、字号 22，成功解码并显示原图。最终构建在两台模拟器再次通过。 |
| Mac 读回移动端修改 | 使用与桌面应用相同的文件同步代码，在全新的 Mac 测试目录读回 iPad 修改的页码、字号、外观和排序，并逐个核对 PDF、PNG 的 SHA-256。Mac 本项通过测试程序执行。 |
| 文件断网与冲突 | Mac 测试程序模拟网络不可达，页码修改持久保留。第二客户端在线修改同一条记录后，第一个客户端恢复网络遇到版本冲突。显式选择本机版本后，第二客户端成功读回所选页码。 |
| 真机和正式环境 | iPad Air 已注册到团队 3P3Y8A46T6，开发描述文件包含该设备和 Apple 登录权限，签名校验、安装与启动通过。真机在隔离服务完成邮箱密码登录、打开 PDF 和图片，服务端确认页码更新至 3、字号更新至 22。卸载测试副本并重装后，首次登录未连通；重试后登录成功，从隔离服务重新下载两个文件，恢复第 3 页、字号 22、深色和名称降序。测试结束后装回常规签名开发版。iPhone 真机和锁屏后网络恢复仍待验收。正式站的新版登录方式管理接口此前只读检查返回 404。 |

## 实现与数据变化

- Mobile/MedCore.xcodeproj、Mobile/MobileApp.swift、Mobile/MedCore.entitlements 和 Mobile/LibraryUITests.swift 提供通用客户端和界面验收。支持登录、账号管理、题库分页练习、客观题和自评题、协议同步及私人文件阅读。
- Sources/MedCore/DocumentLibraryView.swift、PrivateSyncRuntime.swift、MedCoreSettings.swift 与 Sources/MedCoreCore/PrivateDocumentLibrary.swift、Services/NetworkClient.swift 接入桌面及移动端私人文件同步。客户端分别保存各账号的原件缓存和待提交修改。对外传输使用 HTTPS。文件内容校验通过后才进入本地缓存。
- Sources/MedCore/AppleAccountView.swift 跨平台复用，ExamDefinition.swift、ExamDocuments.swift 和 PaperSyncAdapter.swift 共享试卷定义及同步逻辑。Validation/SwiftHarness/prepare_paper_harness.py 同步更新源文件位置。
- Server/private_library.py、account.py、private_sync.py、test_private_library.py 及 deploy 下的 Dockerfile、Caddyfile、compose.private-library.yaml 接入可选私人数据卷。每个账号有独立目录、按内容摘要存储的文件和 library.sqlite。entries 记录名称、类型、摘要、大小、页码或设置值、版本、操作标识。本轮文件功能无需修改生产账号表；发布前仍需核对此前统一账号版本的迁移。
- 账号导出响应提供需登录的原件与清单下载入口。整套文件一键打包导出尚未验收。云端个人设置本轮覆盖书目字号、阅读外观、书目排序。

## 上线结论

本轮通过隔离环境功能验收，正式发布仍需 iPhone 真机回归、生产独立文件卷及备份恢复演练、生产接口部署确认。模拟器用例覆盖前台自动同步与重装，不代表系统挂起后的后台调度。按服务端限额上传的大型真实教材、长时间弱网和全量桌面功能的移动端对等性未完成验收。涉及生产库或云资源的变更须另行确认。

原始请求只保留路径、时间和状态码。可核查的摘要见同目录 evidence.log。MacRestore.swift、mobile_fixture.py 和 Mobile/LibraryUITests.swift 分别对应 Mac 恢复、测试素材和移动端界面断言。
