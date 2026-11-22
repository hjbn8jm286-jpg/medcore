# 基础服务封装

位置：Sources/MedCoreCore/Services。共享核心不依赖 SwiftUI/AppKit。

- NetworkClient：原生 URLSession、HTTPS、同源 HTTPS 重定向、HTTP 状态错误、请求/资源超时、逐字节累计响应大小限制、取消传播、泛型 JSON 解码。非 2xx 不返回业务数据；不自动重试写请求；不记录 URL、请求头、正文。不支持大教材包流式落盘/断点续传，这将随教材包协议实现。
- CryptoService：SHA-256、AES-GCM 随机 nonce、认证上下文。KeychainStore actor 使用设备本地且解锁可访问的 Keychain 项保存密钥，提供读/写/删除。加密工具存在不代表现有 SQLite 文件已整体加密；尚未启用数据库加密或云端端到端加密。
- AppLog：系统 OSLog，仅允许枚举事件与随机关联 ID，不接受用户备注、凭证、题目正文和路径等任意日志文本。私人导入完成后已接入事件记录。
- LocalFiles：固定根目录、单级文件名、拒绝路径穿越及已有符号链接、原子替换、读取大小上限。用于应用内部受控目录；不是对抗其他本地进程竞态的文件系统安全边界。外部文件通过现有原生安全作用域适配器处理。

检查入口：MedCoreChecks。覆盖认证加密往返、篡改/上下文不符拒绝、文件往返、路径穿越/符号链接/超限拒绝及 HTTP 明文 URL 拒绝。不访问真实网络、不修改用户 Keychain。真实网络错误/重定向集成和 Keychain 签名环境读写尚未测试。

实施顺序：服务底座 → 教材包稳定身份/版本/校验与安装更新 → 百万题基准 → 筛选搜索 → 智能组卷 → 考试恢复 → 私人备份 → OCR → 云同步 → Google Docs → iPadOS。
