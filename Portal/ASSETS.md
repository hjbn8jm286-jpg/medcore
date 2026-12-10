# MedCore 产品截图

## Mac 客户端 1.0.4（Build 235）

2026-11-28 从 Build 235（提交 `41bde6f`）的原生 macOS 视图取图。隔离取图程序加载该提交的 SwiftUI 组件和正式应用的本地化资源，使用单独的偏好设置和临时题库。取图输入为客户端内置的公开人体解剖学题 `E1CB0001-0000-4000-8000-000000000001:247`。该题的出处由客户端按版次、题目和段落校验值匹配至第六版《人体解剖学》（ISBN 9787524700302）原文页标 99。题目中的错误选择由隔离演示会话提供。

| 文件（语言后缀为 `zh` 或 `en`） | 尺寸 | 画面及使用说明 |
| --- | --- | --- |
| `assets/build235-review-{zh,en}.webp` | 1400 × 1320 | 原生题目详情中的肾实质题，展示错误作答、正确选项和参考解析。英文版使用客户端匹配当前题目数据的英文译文。 |
| `assets/build235-evidence-{zh,en}.webp` | 1220 × 350 | 原生教材依据窗口中的导航、版次、ISBN、原文页标和定位短句。两张均裁至书目信息区域。英文界面保留所引用的中文原文，以及纸本页码须单独核对的提示。 |
| `assets/build235-practice-{zh,en}.webp` | 1400 × 776 | 「随堂测验」的未作答状态，重新练习同一题，显示题干与可选答案。 |
| `assets/build235-consent-{zh,en}.webp` | 1260 × 760 | Mac 端模型选段翻译确认视图，显示所选源文、接收服务商与模型、可能收费的提示，以及关闭和单次发送操作。英语界面选中中文题干；中文界面选中对应英文题干。截图过程未调用服务商。 |

以上图片保留客户端原始控件和文字，仅裁切、缩放和 WebP 编码。题库取自正式公共资源，未使用真实账号的作答、笔记或 API 密钥。三步示例展示同一道题在三个功能中的状态。

## 早期界面素材

2026-11-21 在本机已安装的 MedCore macOS 0.2.94（构建 111）中截取。安装包的公开发布版本以下载清单为准。三张图片均取自简体中文界面，英文页面也应标明截图语言。

| 文件 | 来源与建议用途 | English alternative text |
| --- | --- | --- |
| `assets/product-study.webp` | 首页及题库介绍。人体解剖学 → 第一章 运动系统 → 第三节 关节学，显示章节、题目列表、一道单选题及其选项。 | MedCore for Mac in Chinese, showing an anatomy chapter, its question list, and a multiple-choice question about bone connections. |
| `assets/product-knowledge.webp` | 教材与知识系统介绍。知识点 → 公共 · 只读 → 中医基础理论，显示教材和章节筛选及知识点总览。 | The Chinese public knowledge library in MedCore, with textbook and chapter filters and an overview of concepts in traditional Chinese medicine. |
| `assets/product-mock.webp` | 学习系统介绍。组卷模考 → 教材题库，显示教材版本、章节、题量、限时及严格模考选项。 | The Chinese mock-exam settings in MedCore, including the textbook edition, chapter, question count, time limit, and strict exam mode. |

素材仅经过裁切、缩放和 WebP 编码。逐张核对成图后，画面只包含公开学习内容与客户端控件，不含桌面、其他应用、账号标识或私人学习记录。后续更新应从实际客户端重新取图，并同步复核替代文字、来源版本与页面说明。

原首页的心脏图为原创生成的解剖风格装饰插画；新首页使用 Build 235 的原生学习界面。它不充当教材原图、临床依据或客户端截图。品牌 T 标记及页面排版由官网本地资源渲染。
