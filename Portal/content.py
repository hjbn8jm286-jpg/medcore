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
        "读懂错题解析，找到教材依据，再练一次同一知识点。",
        "Read the explanation, find the passage behind it, and practise the same concept again.",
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
            ("读译文时回看原文", "Read a translation alongside its source"),
            (
                "Mac 构建 235 随附的多语教材节选覆盖两本书的 25 页。其他段落可在设备支持时使用本机翻译。阅读私人 PDF 时，可提取当前页文字，扫描页可尝试文字识别；遇到剂量、单位或辨认不清的文字，请回看 PDF 原页。",
                "Mac Build 235 includes translated excerpts from 25 pages across two books. For other passages, on-device translation is available for supported language pairs. In a personal PDF, MedCore can extract text from the current page or recognize text in a scan. Check doses, units, and unclear characters against the original page.",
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
            ("题干有译文，解析也有吗？", "Does a translated question include a translated rationale?"),
            (
                "覆盖情况按题干、选项和解析分别核对。Mac 构建 235 的 6,696 道公共题中，17 道至少有一种完整匹配的译文，另有 53 道有部分匹配译文。其余内容可阅读原文，或使用设备支持的翻译。切换语言会保留原题与判分答案。",
                "Coverage is checked separately for the stem, choices, and rationale. Of the 6,696 public questions in Mac Build 235, 17 have a complete matching translation in at least one language. A further 53 have partial translations. For other content, read the source or use a translation supported by your device. The original question and grading key are preserved when you switch languages.",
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
            ("已发布 · Mac 学习工作台", "Released · Mac workspace"),
            (
                "官网下载、章节练习、组卷与错题复盘已经进入 Mac 公开版本。",
                "The public Mac release includes textbook-based practice, paper building, and review.",
            ),
        ),
        (
            ("已验证 · 统一身份", "Verified · Unified identity"),
            (
                "正式 Mac 客户端通过了邮箱与 Apple 身份绑定、切换登录和解绑的实测。",
                "The released Mac client passed live checks for linking email and Apple, signing in to the same account, and unlinking.",
            ),
        ),
        (
            ("验证中 · 移动与私人文件", "In validation · Mobile & private files"),
            (
                "iPad 真机已在隔离环境恢复教材和阅读位置。iPhone 真机和生产文件恢复仍待验收。",
                "A physical iPad restored textbooks and reading position in an isolated environment. Physical iPhone testing and production file recovery remain open.",
            ),
        ),
    ],
    "help": [
        (
            ("可以用藏语学习吗？", "Can I study in Tibetan?"),
            (
                "可以在 Mac 的「设置 → 语言」选择藏语（བོད་སྐད་），并请自己的模型用藏语解释选段。目前随附的题库和教材没有经过医学专业审校的藏语译本。模型译文中的术语和数值仍需对照原文核实。",
                "Choose Tibetan (བོད་སྐད་) under Settings → Language on Mac. You can also ask your model to explain an excerpt in Tibetan. The bundled textbooks and question bank currently have no medically reviewed Tibetan editions. Check medical terms and numbers in model output against the source.",
            ),
        ),
        (
            ("怎样安装 Mac 版？", "How do I install on Mac?"),
            (
                "在下载中心获取安装包。解压后将 MedCore 拖入「应用程序」，从那里打开。请核对下载页上的最低系统版本。",
                "Download the installer, extract it, drag MedCore to Applications, and open it there. Check the minimum macOS version on the download page.",
            ),
        ),
        (
            ("怎样回到原来的账号？", "How do I return to my existing account?"),
            (
                "使用之前登录的邮箱或已绑定的 Apple 身份。邮箱相同本身不会触发账号合并。",
                "Use the email address or linked Apple identity you previously signed in with. Matching email addresses alone do not merge accounts.",
            ),
        ),
        (
            ("怎样核对安装包？", "How can I verify the download?"),
            (
                "在 Mac 终端输入 shasum -a 256 加空格，拖入下载文件后回车，将结果与下载页逐位比较。",
                "In Terminal type shasum -a 256 followed by a space, drag in the downloaded file and press Return. Compare the result with the download page.",
            ),
        ),
        (
            ("在什么地方查看云端记录？", "Where can I see my cloud records?"),
            (
                "在 MedCore 客户端登录后，打开设置中的账号与同步，查看当前账号的同步状态。离线修改的进度可在作出修改的设备上查看。",
                "Sign in to the MedCore app and open Account & Sync in Settings to check your sync status. Check the device where you made an offline change to see its progress.",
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
