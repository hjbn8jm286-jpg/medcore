# 发布流程

## 发布新版本时只改一个文件

`content/releases.json`。改完执行：

```bash
python3 build.py            # 重新生成 74 个页面与搜索索引
python3 check.py            # 质量门禁
python3 validate-releases.py https://getmedcore.com   # 对照生产校验
```

三个命令全部返回 0 才可部署。

## 门禁内容（check.py）

| 检查 | 失败含义 |
|---|---|
| 页面数 >= 60 | 生成不完整 |
| 站内无死链 | 有导航或正文指向不存在的页面 |
| 发布清单必填字段 | releases.json 缺 file/size/date/version/channel |
| SHA-256 格式 | 不是 64 位十六进制 |
| 文件大小 > 0 | 占位值未替换 |
| 中英文页面数一致 | 漏生成某个语言版本 |
| 每个中文页有英文对应 | 国际化缺口 |
| 无障碍 7 项 | lang / skip / main / h1 / alt / header / footer |
| 单页 < 80KB | 页面膨胀 |
| CSS < 80KB | 样式膨胀 |
| 索引覆盖全部页面 | 搜索漏页 |

## 发布校验（validate-releases.py）

对每个发布项做 HEAD 请求取真实大小，与清单比对；
清单提供 SHA-256 时再完整下载比对摘要。

任一项不符即返回非 0，**此时不应开放对应下载**。

首次运行已抓到一个真实错误：Windows 安装包清单记录 84,090,424 字节，
服务器实际 80,228,922 字节（早期打包版本残留），已修正。

## 历史版本的 SHA

macOS 215 未提供 SHA-256，校验器跳过摘要比对，仅比对文件大小。
如需补录，在 `content/releases.json` 对应条目添加 `sha256` 字段。
