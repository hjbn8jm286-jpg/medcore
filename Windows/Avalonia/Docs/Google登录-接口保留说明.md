# Google 登录：Windows 版接口保留说明

## 决策

按产品要求，**Google 登录在 Windows 客户端界面中移除**，但**底层接口完整保留**。

## 保留了什么

`MedCore.Core/Data/GoogleSignInProvider.cs` —— 完整可用的 Google OAuth 实现：

```csharp
public const bool EnabledInUi = false;   // 界面开关，false = 不暴露

Task<Flow> StartAsync(int loopbackPort = 0, CancellationToken ct = default);
Task<SessionInfo> CompleteAsync(Flow flow, string code, CancellationToken ct = default);
```

通过 `AccountService.Google` 访问。

## 实现依据（服务端 google_auth.py）

```
POST /v1/auth/google/start
  { redirectURI, codeChallenge }
  redirectURI 必须是 http://127.0.0.1:<1024-65535>/
  codeChallenge = base64url(sha256(codeVerifier))，无填充
  → { flowID, state, authorizationURL }

POST /v1/auth/google/complete
  { flowID, state, code, codeVerifier }
  → { userID, accessToken, renewalProof? }
```

客户端已实现 PKCE 生成、回环端口预留、base64url 编码，与上述规则一致。

## 为什么这样做

服务端 `/v1/auth/google/*` 仍然存在且可用。保留客户端接口意味着日后若要恢复
Windows 的 Google 登录，只需在界面上加一个按钮调用
`App.Account.Google.StartAsync()`，不需要重写协议层。

## 界面现状

`Views/AccountView` 只提供邮箱验证码与邮箱密码两种登录方式，
不含任何 Google 入口。功能对照矩阵中该项标记为 ❌（按决策不实现）。
