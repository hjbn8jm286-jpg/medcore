# IPv6 直连（免代理访问）

## 背景

从中国大陆访问 `43.131.245.138`（腾讯云轻量·首尔）的 TCP 22/80/443 会被线路阻断：
ICMP 通、TCP 超时。代理可正常访问，手机 5G 也正常，因此判断为**特定宽带的 TCP 阻断**。

2026-11-23 在腾讯云为实例开启 IPv6，实测 **IPv6 直连可用**：

```
IPv6 地址   240d:c000:f05f:8f00:a868:c31c:b612:0
443/80      直连可达（未走代理）
证书与 SNI  正常，页面与 API 均返回正确内容
```

## 生效条件

需要在阿里云云解析添加两条 AAAA 记录（当前**尚未添加**）：

| 类型 | 主机记录 | 记录值 | TTL |
|---|---|---|---|
| AAAA | `@` | `240d:c000:f05f:8f00:a868:c31c:b612:0` | 600 |
| AAAA | `api` | `240d:c000:f05f:8f00:a868:c31c:b612:0` | 600 |

## 验证

```sh
# 1. 解析是否生效
dig +short AAAA getmedcore.com
dig +short AAAA api.getmedcore.com

# 2. 不走代理的实际访问（curl 默认会优先使用 IPv6）
curl -6 -sS https://getmedcore.com/ | grep "Mac 版"
curl -6 -sS https://api.getmedcore.com/healthz
```

浏览器与 App 会自动优先走 IPv6；IPv4-only 的网络仍走原有 IPv4 路径（受线路限制时需代理）。

## 回滚

删除这两条 AAAA 记录即可，不影响现有 A 记录与 IPv4 服务。

## 说明

- 服务端无需改动：Caddy 已监听 `[::]:443` 与 `[::]:80`（docker-proxy 转发）。
- 证书按域名签发，IPv6 访问同样走 SNI，无需额外配置。
- 该地址为实例当前 IPv6，若重建实例需要重新配置。
