# MedCore 官网

独立的中英文医学学习门户。目标域名为 getmedcore.com。本地验收地址为 http://127.0.0.1:51840/zh/ 和 http://127.0.0.1:51840/en/ 。

## 运行与交接

使用 Python 3.11 以上版本和 Server/requirements.lock 中的依赖。以下命令均从项目根目录执行。启动器使用两个独立的 Gunicorn 服务和只监听本机的端口，51840 供浏览器访问，51841 为隔离账号服务。build/portal-stage 保存测试库和只允许当前用户读取的随机密钥。

```sh
python3 -m venv .venv-portal
.venv-portal/bin/python -m pip install -r Server/requirements.lock
.venv-portal/bin/python Portal/ops/stage.py
```

本机已有两个验收账号，其邮箱及随机密码保存在 build/portal-stage/preview-accounts.json 中。可在本机账户页使用密码登录。member 进入个人中心，admin 可以继续进入网站管理。在另一份全新检出中，启动一次服务后执行 Portal/ops/preview_accounts.py 并重新启动。该脚本只能使用固定的本地测试库，注册时在进程内接收验证码。真实用户始终由现有账号服务验证。

## 系统与设计

- app.py 负责统一会话、授权回调、公开下载、反馈和审核。content.py 和 templates 使用统一页面标识管理中文与英语。两种语言均输出完整 HTML、标题、描述和对应语言链接。
- templates/base.html 为页首、跳转至正文、语言及显示主题、页脚。macros.html 中的表单统一包含防跨站提交字段。页面主要操作使用实心蓝色，辅助操作使用描边样式。普通内容中的操作链接有可见的链接标记。
- assets/site.css 的颜色变量统一管理画布、面板、文字、边框和强调色。按钮使用品牌蓝 #2563EB，深色画布为 #0B1220；绿色强调的文字选用适合相应背景的深浅色。长文标题使用衬线字，表单与导航使用系统无衬线字。桌面双栏在窄屏转为单栏，键盘焦点具有清晰外框，动效跟随系统减少动态偏好。
- src/site.ts 只处理主题和键盘菜单。语言切换、登录、反馈和下载均为原生链接或表单。执行 npm --prefix Portal/qa ci 后，以 npm --prefix Portal/qa run build 重新生成 assets/site.js。截图来源、构建号和中英文说明见 ASSETS.md。
- SQLite 网站库保存发布覆盖、用户请求、操作审计、服务错误统计、临时 Apple 流程和会话标签。网站没有用户密码表。角色由服务端按永久用户 ID 判定。Server/portal_account.py 只读取当前用户的已登记设备、同步概览和有效会话，单会话撤销需要近期认证。新增的网页能力不需要更改现有账号表结构。
- 删除请求进入人工审核并显示进度。管理员修改请求状态只更新工单；实际执行注销需要使用现有经身份验证的账号服务，按运营流程核实并记录结果。导出提供已同步记录、资料及服务端随附的文件信息，格式为逐行 JSON，最后一行 type=end 表示传输完整。教材附件二进制由原文件服务管理。
- 管理后台只管理已经录入可信发布清单并通过 SHA-256 检查的安装包。候选文件由维护者放入只读下载目录；网页管理员可以调整中英文更新说明和发布状态。归档的实际安装包仍可按历史构建号下载。测试门户使用 Portal/ops/stage-releases.json，包含构建 235、234、233 和 110。构建号、下载文件和 SHA-256 均来自已核验的 Mac 发布包。

## 测试与运维

系统审计见 AUDIT.zh-CN.md。账号集成和浏览器证据见 qa/。部署、更新、备份、回滚和真实 Apple 网页登录验收见 ops/RUNBOOK.zh-CN.md。测试结果及本次上线判断见 ACCEPTANCE.zh-CN.md。

完成预览账号配置、安装 qa 目录锁定的依赖及三个 Playwright 浏览器后，运行 `PYTHON=/absolute/path/to/venv/bin/python Portal/ops/verify.sh` 可一次执行前端构建与产物比对、官网单元测试、账号集成、既有服务回归、匿名下载、公开和已登录浏览器测试。若浏览器安装在自定义目录，同时设置 PLAYWRIGHT_BROWSERS_PATH。
