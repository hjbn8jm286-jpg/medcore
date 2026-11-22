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
    "privacy": ("隐私政策", "Privacy"),
    "terms": ("服务条款", "Terms"),
    "admin": ("网站管理", "Administration"),
}
INTRO = {
    "home": (
        "从教材的一章，到弄懂一道题。在同一间工作台里练习、复盘，把医学知识串起来。",
        "Move from a textbook chapter to a question you can explain. Practice, review, and connect what you learn in one workspace.",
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
        "围绕眼前这道题，比较选项、理解理由，再追问一个问题。",
        "Explore the reasoning behind a question, compare options, and ask a follow-up.",
    ),
    "download": (
        "获取已通过 Apple 公证的 MedCore Mac 安装包。",
        "Get the Apple-notarized MedCore release for Mac.",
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
        "了解本网站处理哪些资料，以及你可以如何管理它们。",
        "Understand the information this portal handles and the controls available to you.",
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
            ("切换 DeepSeek 模型", "Choose a DeepSeek model"),
            (
                "客户端支持选择 Flash 或 Pro。可用模型和用量以你配置的服务账号为准。",
                "Select Flash or Pro in the client. Availability and usage depend on the provider account you configure.",
            ),
        ),
        (
            ("管理自己的密钥", "Manage your personal key"),
            (
                "在客户端设置中配置个人 API 密钥。官网账户中心无需输入模型密钥。",
                "Configure your API key in the client settings. The website account center does not need your model key.",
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
                "登录账户中心，查看服务器记录数、同步协议和登记设备。离线设备上的待上传修改需要回到客户端查看。",
                "Sign in to Account to see the server record count, sync protocol, and registered devices. Check each client for pending offline edits.",
            ),
        ),
    ],
    "privacy": [
        (
            ("账号和会话", "Account and sessions"),
            (
                "邮箱或 Apple 登录由 MedCore 账号服务验证。网站使用必要的会话 Cookie 保持登录状态，退出后结束当前登录。",
                "The MedCore identity service verifies email and Apple sign-ins. Essential session cookies maintain your login. Signing out ends the current session.",
            ),
        ),
        (
            ("学习资料与站务记录", "Study data and site records"),
            (
                "账户页按当前用户身份读取资料。提交的反馈、删除请求和管理员操作分别记录在网站数据库中，可由授权人员处理。公开产品页不展示私人记录。",
                "Account pages read data for the current user. Submitted feedback, deletion requests, and administrative actions are recorded for authorized staff to process. Public product pages contain no private account records.",
            ),
        ),
        (
            ("导出与删除", "Export and deletion"),
            (
                "登录后可导出账号及已同步记录，或提交删除请求。处理删除请求前需核实身份；在本机保存的文件需要单独管理。隐私问题可从帮助中心提交。",
                "Sign in to export account information and synced records or request deletion. Identity must be verified before deletion. Manage locally stored files separately. Send privacy questions through Help.",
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
                "妥善保存登录凭证。发现异常会话可从账户中心结束该会话，服务问题可通过帮助中心反馈。",
                "Keep your credentials secure. End unrecognized sessions through Account, and report service problems through Help.",
            ),
        ),
    ],
}
