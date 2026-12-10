# MedCore 官网 4.0

## 架构：内容与展示分离

```
content/site.json       品牌、导航（Mega Menu）、页脚
content/releases.json   统一版本清单（平台、版本、构建、大小、SHA-256、发布说明）
build.py                653 行生成器，输出 zh + en 两套
assets/ds.css           335 行设计系统
assets/site.js          主题切换、移动端导航、系统识别
dist/                   生成产物（60 页）
```

发新版本时只需修改 `content/releases.json`，页面、下载中心、
发布记录、平台页会自动同步，不需要逐页改 HTML。

## 构建

```bash
python3 build.py          # 生成到 dist/
cd dist && python3 -m http.server 8100
```

## 已生成的页面（60 = 30 × 中英）

| 分类 | 页面 |
|---|---|
| 首页 | `/` 七屏叙事 |
| 产品 | `/product.html`、`/experience.html` |
| 核心技术 | `/technology.html` + 5 个引擎独立页 |
| 平台 | `/platforms.html` + macOS/Windows/Linux/iOS |
| 下载 | `/download.html` |
| 发布 | `/releases.html` |
| 文档 | `/docs/index.html` + 7 篇（快速入门、安装、教材导入、题库、知识点、账号同步、故障排查） |
| 支持 | `/support.html` |
| 信任 | `/trust.html` + privacy / terms / security |
| 关于 | `/about.html` |
| 英文 | `/en/` 下镜像全部页面 |

## 已验证

- 60 个页面全部返回 200
- CSS / JS / 图标 / 截图资源全部 200
- 首页全部内部链接 200，无死链
- 中英文各 30 页，语言切换链接指向对应页

## 尚未完成（诚实记录）

- 全站搜索：UI 与索引未接入
- 文档正文为结构化摘要，未扩展到完整章节
- 法务页仅中文/英文双语框架，条款细节待补
- 移动端/平板截图、性能报告、无障碍审计未出
- 产品体验中心的「局部放大」「全屏查看」「操作录屏」未实现
- 未部署生产（按约束等你确认）
