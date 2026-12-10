# 官网 4.0 质量报告

生成时间：2026-11-24
环境：本地 `python3 -m http.server`，单机回环，不代表生产 CDN 表现。

## 页面体积

| 页面 | 大小 | 响应 |
|---|---|---|
| 首页 `/` | 16.0 KB | 11 ms |
| product | 9.3 KB | 3 ms |
| experience | 9.5 KB | 3 ms |
| technology | 8.8 KB | 3 ms |
| platforms | 9.6 KB | 2 ms |
| download | 12.4 KB | 1 ms |
| releases | 10.3 KB | 1 ms |
| docs 首页 | 8.3 KB | 1 ms |
| docs/getting-started | 10.0 KB | 2 ms |
| support | 10.0 KB | 2 ms |
| trust | 8.8 KB | 1 ms |
| about | 9.0 KB | 1 ms |
| `/en/` | 16.0 KB | 1 ms |

平均 **10.6 KB**（HTML，未压缩）。

## 静态资源

| 资源 | 大小 |
|---|---|
| ds.css | 23.5 KB |
| site.js | 4.0 KB |
| icon.png | 3.8 KB |
| search-index.json | 23.1 KB（按需加载，首屏不请求） |

全部为本地文件，无第三方字体或 CDN 依赖。

## 无障碍结构检查（首页）

| 项 | 结果 |
|---|---|
| `lang` 属性 | ✓ |
| 跳转主内容链接 | ✓ |
| `main` 地标 | ✓ |
| 导航 aria-label | ✓ |
| 搜索按钮 aria-label | ✓ |
| 图片 alt | ✓ |
| 唯一 h1 | ✓ |
| h2 层级存在 | ✓ |
| 语义 header / footer | ✓ |
| 按钮 type | ✓ |

另有 `:focus-visible` 焦点样式与 `prefers-reduced-motion` 支持。

## 链接完整性

站内链接全部有效；下载链接指向生产 `/downloads/`，由 Caddy 提供，本地 dist 不含这些文件。

## 已知限制

- 未运行 Lighthouse 等工具，以上均为直接测量的体积与结构检查，不虚报分数。
- 移动端/平板截图未产出：本机屏幕被虚拟机窗口占用，区域截图抓到了错误窗口，需换一种截图方式重新采集。
- 色彩对比度未做逐元素测算。
