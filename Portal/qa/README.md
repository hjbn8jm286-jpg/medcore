# 官网浏览器验收

以独立创建的临时浏览器上下文访问本机测试站，覆盖 Chromium、Firefox 和 WebKit。测试使用每种引擎各自的浏览器二进制和空存储。WebKit 的结果不等同于 iPhone 或 iPad 真机验收。

在本目录运行以下命令。URL 替换为测试站地址。脚本仅接受回环地址。

```sh
npm ci
npx playwright install --only-shell chromium webkit firefox
npm test -- http://127.0.0.1:8000
```

运行需要 Node.js 20 或更新版本。如果已有 Playwright 和 axe-core，可通过 `PLAYWRIGHT_MODULE` 指定 Playwright 模块目录，`AXE_SCRIPT` 指定 `axe.min.js`，`PLAYWRIGHT_BROWSERS_PATH` 指定与该模块版本匹配的浏览器下载目录。可以用 `QA_ENGINES=chromium` 做单引擎迭代检查，完整验收请使用默认的三个引擎。机器无 npm 时可直接运行 `node browser.cjs <测试地址>`。

- 每种引擎检查中英文页面的 HTTP 响应、语言、页面标题、规范网址与双语页面关联、内容描述、可见主标题、首屏及延迟加载的图片、脚本错误和横向溢出。
- 视口宽度分别为 1440、768 和 390 CSS 像素。桌面和平板使用浅色系统偏好，手机使用深色系统偏好，各环境都启用减少动态效果。
- Chromium 的桌面和手机模式运行 axe-core 的 WCAG 2.0、2.1 和 2.2 A/AA 相关规则。结果单独列出机器可识别的问题和需要人复核的规则。Screen Reader、原生设备输入、内容准确性和完整 WCAG 符合性需要单独验收。
- 三个引擎分别实测键盘跳至正文（macOS WebKit 使用 Option+Tab）、下载入口、下载页语言切换、匿名下载完整安装包及其 SHA-256、320 像素重排、触摸导航、显示主题记忆。安装包的完整性根据项目发布清单独立核对，可用 `QA_RELEASE_CATALOG` 指定测试清单。
- Chromium 对桌面标准环境、390 像素手机受限环境分别执行三次冷启动，记录英语首页的 LCP、短时间窗口内的 CLS、TTFB、load 及传输字节。手机测试模拟 80 毫秒延迟、5 Mbps 下载、1 Mbps 上传及 4 倍 CPU 限速。结果仅适用于该机器当时的本机网络和测试站配置；它们不代表真实用户的 Core Web Vitals 达标率。

默认将 `results.json` 和各引擎、尺寸截图写入忽略版本控制的 `out/`；可用 `QA_OUTPUT` 设置其他输出目录。自动检查失败或引擎无法启动，命令退出码为 1。访问控制和登录后的业务行为还需要配合门户后端集成测试。

## 已登录浏览器与 HTTPS

启动本机站点并按官网 README 配置一次独立的 member 和 admin 后，在 qa 目录运行 `node authenticated.cjs`。它使用真实浏览器表单登录、检查个人和管理页，再退出；测试不会在输出中记录密码或 Cookie。首次实测发现无来源策略会令浏览器表单收到 403，门户修复为站内保留来源、外站隐藏来源，Apple 完成端点继续禁止发送来源。保留此浏览器测试用于回归。

`python test_portal.py` 验证发布清单、下载、双语站点地图与会话头。使用 `CADDY_BIN=/path/to/caddy python https_stage.py` 可在本机单独验证 HTTPS、可信临时证书、代理、私有缓存及安全 Cookie。证书仅加入测试 HTTP 客户端的信任，不安装到系统。
