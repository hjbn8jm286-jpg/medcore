"""Bilingual labels and reader-facing content. Both languages share route identifiers."""

PAGES = {
    "home": ("医学学习工作台", "Medical learning workspace"),
    "features": ("功能总览", "Features"),
    "textbooks": ("教材与知识点", "Textbooks & knowledge"),
    "practice": ("题库与练习", "Questions & practice"),
    "ai": ("AI 学习辅助", "AI study assistant"),
    "download": ("下载中心", "Downloads"),
    "changelog": ("更新记录", "Release notes"),
    "roadmap": ("产品路线图", "Roadmap"),
    "help": ("帮助中心", "Help center"),
    "account": ("账户中心", "Account"),
    "privacy": ("隐私政策", "Privacy Policy"),
    "terms": ("服务条款", "Terms"),
    "admin": ("网站管理", "Administration"),
}
INTRO = {
    "home": (
        "内置 41 本权威中西医教材全文、43,874 道核定题库、43,625 条教材证据与出处及 12 语种离线译库，macOS / Windows / Linux / iPad 四端内容完全一致。",
        "41 full medical textbooks, 43,874 verified questions, 43,625 textbook evidence & PDF citations, and a 12-language offline translation pack across macOS, Windows, Linux & iPad.",
    ),
    "features": (
        "从选定教材到复盘错题，按自己的学习顺序使用 MedCore。",
        "Follow a topic from your textbook to practice, then revisit the questions that need another look.",
    ),
    "textbooks": (
        "保留教材、版次和章节之间的关系，随时回到你正在读的位置。",
        "Keep a chapter in the context of its textbook and edition as you move between reading and practice.",
    ),
    "practice": (
        "练习范围由你选定的教材和章节决定。",
        "Choose a textbook and chapter to set the scope of your practice.",
    ),
    "ai": (
        "一道题做错了，可以请 AI 用你的学习语言解释两个选项的区别，再回教材核对依据。",
        "Ask the AI to explain the difference between two answer choices in your study language, then check its reasoning against the textbook.",
    ),
    "download": (
        "按设备选择公开安装包，下载无需登录。",
        "Choose an installer for your device. No sign-in is required.",
    ),
    "changelog": (
        "查看公开发布的版本、变化和安装包。",
        "Browse published versions, changes, and installers.",
    ),
    "roadmap": (
        "查看已经交付的功能，以及正在验证的下一步。",
        "See what has shipped and what is still in validation.",
    ),
    "help": (
        "有关安装、登录与学习资料的常见问题。",
        "Answers about installation, sign-in, and your study materials.",
    ),
    "account": (
        "使用客户端的 MedCore 账号管理登录设备和云端学习记录。",
        "Use your MedCore account to manage sign-ins and review your cloud records.",
    ),
    "privacy": (
        "本政策说明 MedCore 官网和官方桌面客户端如何处理账号、学习资料和可选 AI 请求，以及如何联系我们。",
        "How the MedCore website and official desktop apps handle accounts, study data and optional AI requests, and how to contact us.",
    ),
    "terms": (
        "使用官网下载、账户和学习服务时的约定。",
        "Terms for using the website, downloads, and learning services.",
    ),
    "admin": (
        "管理官网发布、资源和用户反馈。",
        "Manage website releases, resources, and user feedback.",
    ),
}
# Each item is a bilingual heading followed by its bilingual paragraph.
SECTIONS = {
    "features": [
        (
            ("界面可以切换为 12 种语言", "Choose from 12 interface languages"),
            (
                "在 Mac 登录页或「设置 → 语言」中选择简体中文、繁体中文、英语、法语、阿拉伯语、俄语、西班牙语、葡萄牙语、日语、韩语、德语或藏语。下次打开会沿用你的选择。",
                "On the Mac sign-in screen or under Settings → Language, choose Simplified Chinese, Traditional Chinese, English, French, Arabic, Russian, Spanish, Portuguese, Japanese, Korean, German, or Tibetan. MedCore remembers your choice the next time you open it.",
            ),
        ),
        (
            ("教材和题目的译文从哪里来？", "Where do translations of study material come from?"),
            (
                "MedCore 优先显示与当前原文匹配的译文。可用的语言和段落因教材版次、题目而异。如果设备支持这个语言组合，还可以使用本机翻译。找不到可用译文时，仍可阅读原文。",
                "MedCore first looks for a translation that matches the source. Coverage varies by edition, passage, and question. If your device supports the language pair, you can also use on-device translation. The original stays available when a translation is missing.",
            ),
        ),
        (
            ("用学习语言提问", "Ask for an explanation in your study language"),
            (
                "AI 会按当前学习语言生成讲解或回答追问。模型生成的内容会与参考答案分开呈现；复习时可回到原解析和教材核对。",
                "The AI is asked to use your current study language for explanations and follow-up answers. You can compare its response with the original rationale and textbook.",
            ),
        ),
    ],
    "textbooks": [
        (
            ("按版次浏览", "Browse by edition"),
            (
                "先选择教材，再选择正在使用的版本。同一门课的不同版次可以有不同目录。",
                "Select the edition you study with. Different editions of the same subject can have different chapter structures.",
            ),
        ),
        (
            ("从章节进入练习", "Practice from a chapter"),
            (
                "从目录选择一章或一节，查看这个范围里实际安装的题目。",
                "Select a chapter or section to see the questions installed for that part of the book.",
            ),
        ),
        (
            ("关联私人知识点", "Link personal knowledge notes"),
            (
                "将题目关联到自己的知识点，复习时可从概念回到相关练习。",
                "Link questions to personal knowledge notes and return to related practice when revising a concept.",
            ),
        ),
        (
            ("41 本教材全文与 12 语种离线译库", "41 full textbooks & 12-language offline translation pack"),
            (
                "MedCore 2.0.2 (Build 308) 在 macOS、Windows、Linux 与 iPad 四端统一内置 41 本权威中西医教材全文与 1,374,901+ 条离线医学译文，覆盖教材正文、题干、选项与解析。离线译文中机器生成部分尚未经医学人工审校，涉及剂量、单位或临床判断时请始终对照中文原文。",
                "MedCore 2.0.2 (Build 308) bundles 41 full medical textbooks and 1,374,901+ offline translation entries identically across macOS, Windows, Linux, and iPad. Machine-generated translations have not been medically peer-reviewed; always verify doses, units, and clinical thresholds against the original Chinese source.",
            ),
        ),
    ],
    "practice": [
        (
            ("在题目中学习", "Work through a question"),
            (
                "浏览题干、作答并查看参考答案。支持的客观题可以自动判分，简答题可对照采分点自评。",
                "Read the stem, answer, then review the reference answer. Supported objective questions are graded automatically. Use the marking points to review a written answer.",
            ),
        ),
        (
            ("按范围组卷", "Build a practice paper"),
            (
                "从选定教材、章节或错题抽取试题，预览并开始模考。",
                "Draw from selected textbooks, chapters, or past mistakes. Preview your paper before starting a practice exam.",
            ),
        ),
        (
            ("回到薄弱处", "Revisit difficult material"),
            (
                "在错题本和收藏中找到需要再练的题目。",
                "Return to saved questions and past mistakes for another round of practice.",
            ),
        ),
        (
            ("43,874 道核定题库与教材证据定位", "43,874 verified questions with textbook evidence links"),
            (
                "2.0.2 (Build 308) 四端统一包含 43,874 道核定去重题（6,696 道签名核心基础题 + 37,178 道核定习题集题目），并附带 6,447 条核定教材依据定位与 37,178 条习题册 6 字段 PDF 原页出处。切换界面或学习语言时始终保留原题与判分标准。",
                "2.0.2 (Build 308) ships with 43,874 verified deduplicated questions (6,696 signed core questions + 37,178 workbook questions), backed by 6,447 reviewed textbook evidence links and 37,178 6-field workbook PDF citations. Original stems and grading keys are always preserved when switching languages.",
            ),
        ),
    ],
    "ai": [
        (
            ("讲解本题", "Explain a question"),
            (
                "参考题干、选项和已有解析请求讲解。遇到没有原解析的题，可请模型补充说明，再对照教材核实。",
                "Ask for an explanation using the stem, options, and any supplied rationale. Check generated explanations against your textbook, especially when the original has none.",
            ),
        ),
        (
            ("选择服务商和模型", "Choose your provider and model"),
            (
                "在客户端设置里配置自己的 API 密钥并选择模型。可用模型、额度和价格由你所用的服务商决定。",
                "Configure your API key and choose a model in the client settings. Your provider determines model availability, usage limits, and pricing.",
            ),
        ),
        (
            ("发送前核对选段", "Check the excerpt before sending"),
            (
                "本机无法翻译时，可打开「用模型翻译选段」。确认页会列出原文、接收服务商的域名和模型，并提示服务商可能收费。核对原文后点「仅发送这一次」，或关闭窗口继续读原文。教材只发送你选定的片段。",
                "If on-device translation is unavailable, choose “Translate this excerpt with a model.” The preview shows the source text, the provider’s domain, the model, and a notice about possible charges. Review the passage and choose “Send once,” or close the preview to keep reading. For textbook translation, only the excerpt you select is sent.",
            ),
        ),
    ],
    "roadmap": [
        (
            ("已发布 · 2.0.2 (Build 308) 四端内容全面对齐", "Released · 2.0.2 (Build 308) 4-platform alignment"),
            (
                "macOS（Apple 芯片 + Intel 已公证）、Windows（x64 / ARM64）与 Linux（x64 / ARM64）均已公开下载，统一内置 41 本教材全文、43,874 道核定题库、43,625 条出处与证据及一致的 12 语种离线译库。",
                "macOS (notarized Universal), Windows (x64 / ARM64), and Linux (x64 / ARM64) are live with identical 41 textbooks, 43,874 verified questions, 43,625 citations/evidence links, and 12-language offline translation.",
            ),
        ),
        (
            ("公测中 · iPadOS 2.0.2 (Build 308) TestFlight", "In TestFlight · iPadOS 2.0.2 (Build 308)"),
            (
                "iPad 端已完成与桌面端逐字节一致的内容对齐与导出合规核验，Build 308 已上传至 App Store Connect TestFlight 处理分发。",
                "iPadOS 2.0.2 (Build 308) matches desktop content byte-for-byte with verified export compliance and has been uploaded to App Store Connect TestFlight.",
            ),
        ),
        (
            ("下一步规划 · MedCore 3.0", "Next up · MedCore 3.0"),
            (
                "推进模块化按需内容包瘦身、FSRS-5 遗忘曲线与考期倒推调度、引用锁死医学 RAG、iPhone 伴侣端以及 Apple Watch 腕上闪电复习终端。",
                "Modular on-demand content packs, FSRS-5 exam-date scheduling, citation-locked medical RAG, iPhone companion app, and Apple Watch micro-review.",
            ),
        ),
    ],
    "help": [
        (
            ("怎样安装 Mac 版？", "How do I install on Mac?"),
            (
                "在下载中心获取已公证的 MedCore-2.0.2-308.zip（支持 Apple 芯片与 Intel）。解压后将 MedCore.app 拖入「应用程序」文件夹，从那里打开即可，支持应用内自动更新。",
                "Download the Apple-notarized MedCore-2.0.2-308.zip (Apple silicon + Intel), extract it, drag MedCore.app to Applications, and open it there. Built-in Sparkle updates keep it current.",
            ),
        ),
        (
            ("Windows 打开时提示「Windows 已保护你的电脑」（SmartScreen）怎么办？", "What if Windows SmartScreen warns about an unrecognized app?"),
            (
                "Windows 2.0.2 安装包目前尚未购买商业 EV 代码签名证书，首次运行可能弹出 SmartScreen 提示。建议先在 PowerShell 运行 Get-FileHash 核对下载页公布的完整 SHA-256 校验值；确认一致后，在弹窗点击「更多信息」→「仍要运行」即可正常使用。",
                "The Windows 2.0.2 builds do not yet carry a commercial EV code-signing certificate, so SmartScreen may appear on first launch. Verify the full SHA-256 in PowerShell with Get-FileHash against the Downloads page, then click More info → Run anyway.",
            ),
        ),
        (
            ("Linux 版怎么安装与回退？", "How do I install or roll back on Linux?"),
            (
                "运行 uname -m 确认架构（x86_64 选 x64，aarch64 选 ARM64），下载对应的 install-kit.tar.gz 并解压，在目录内运行 ./install 即可完成安装并配置自动更新；如需回退版本可运行 ./rollback。要求 glibc 2.34+、Python 3 与 OpenSSL 3。",
                "Check your architecture with uname -m (x86_64 → x64, aarch64 → ARM64), extract the matching install-kit.tar.gz, and run ./install. Use ./rollback if you ever need to revert. Requires glibc 2.34+, Python 3, and OpenSSL 3.",
            ),
        ),
        (
            ("如何体验 iPad 版（TestFlight）？", "How can I try MedCore on iPad (TestFlight)?"),
            (
                "MedCore iPad 2.0.2 (Build 308) 已上传至 App Store Connect TestFlight。如需加入内测，请发送邮件至 jueshiqinyin@qq.com（注明你的 Apple ID 邮箱与「iPad TestFlight 申请」），我们将在开放名额后发送邀请。",
                "MedCore iPad 2.0.2 (Build 308) has been uploaded to App Store Connect TestFlight. Email jueshiqinyin@qq.com with your Apple ID email and subject 'iPad TestFlight' to request an invite.",
            ),
        ),
        (
            ("可以用藏语等 12 种语言学习吗？", "Can I study in Tibetan and the other 11 languages?"),
            (
                "可以在「设置 → 语言」中切换简体中文、繁体中文、英语、法语、阿拉伯语、俄语、西班牙语、葡萄牙语、日语、韩语、德语或藏语。内置 12 语种离线译库可直接提供离线译文；机器译文中的术语和剂量数值请始终对照原文核实。",
                "Switch among all 12 supported languages under Settings → Language. The bundled offline translation pack works without internet access; always verify medical terms and dosages against the original source.",
            ),
        ),
        (
            ("怎样核对安装包完整性（1.1–1.3 GB 大文件）？", "How can I verify installer integrity?"),
            (
                "因完整内置 41 本教材、43,874 题与 12 语种离线译库，安装包约 1.1–1.3 GB。下载完成后可用 Mac/Linux 终端的 shasum -a 256 或 Windows PowerShell 的 Get-FileHash 与下载页 SHA-256 逐位核对；若校园网下载中断，建议使用支持断点续传的浏览器或 curl -C -。",
                "Because all 41 textbooks, 43,874 questions, and the 12-language offline translation pack are bundled, installers are ~1.1–1.3 GB. Verify checksums with shasum -a 256 (Mac/Linux) or Get-FileHash (Windows); if your network drops, resume with a download manager or curl -C -.",
            ),
        ),
        (
            ("遇到问题或订阅兑换协助怎么联系支持？", "How do I contact support for help or billing?"),
            (
                "请直接发送邮件至 jueshiqinyin@qq.com，注明你使用的平台（Mac/Windows/Linux/iPad）、版本号及问题描述（订单问题请附订单号，切勿发送密码或 API 密钥）。",
                "Email jueshiqinyin@qq.com with your platform (Mac/Windows/Linux/iPad), version, and details (include your order ID for billing inquiries; never send passwords or API keys).",
            ),
        ),
    ],
    "terms": [
        (
            ("学习用途", "Educational use"),
            (
                "MedCore 提供医学学习、复习和练习工具。临床决定需要合格专业人员结合患者情况作出。",
                "MedCore provides tools for studying, revising, and practicing medicine. Clinical decisions require qualified professionals and patient-specific assessment.",
            ),
        ),
        (
            ("资料与授权", "Materials and permissions"),
            (
                "请仅导入或提交你有权使用和分享的资料。公开分享前检查来源、许可和个人信息。",
                "Only import or submit materials you have permission to use and share. Check sources, licenses, and personal information before publication.",
            ),
        ),
        (
            ("账号与支持", "Accounts and support"),
            (
                "妥善保存登录凭证。发现陌生设备或账号活动时，请在客户端核对登录状态。涉及个人信息的请求，请使用隐私政策列明的联系方式。",
                "Keep your sign-in credentials secure. If you notice an unfamiliar device or account activity, check your sign-in status in the app. For requests about personal information, use the contact details in the Privacy Policy.",
            ),
        ),
    ],
}
