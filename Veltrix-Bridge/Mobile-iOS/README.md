# VELTRIX Mobile (iPhone / iPad)

SwiftUI 原生客户端骨架。与 `aos_omniverse_gateway` 共享协议：设备注册 → 会话 → 任务。

## 现状（诚实）

- 本目录为**可编译源码骨架**，不是已上架 App。
- **真机验收**需要 Apple Developer 签名、本机配对与私有网络网关；模拟器不得替代 O18 真机项。
- 计算与虚拟机仍在 Mac / 授权节点；手机不做本地全量 AI。

## 构建

```bash
cd Veltrix-Bridge/Mobile-iOS
swift build   # 协议客户端库
# 完整 App：用 Xcode 打开 Package.swift 后添加 iOS App target，或导入 XcodeGen 工程
```

## 协议要点

- `POST /v1/device/register` → device_id + enroll_secret（Keychain）
- `POST /v1/session/open` → session_id
- `GET /v1/host/presence` → 主机在线/离线（不得假装任务已执行）
