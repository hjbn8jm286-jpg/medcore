import Foundation

enum NavigationInterfaceTranslations {
    private static let locales = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
    static func difficultyLabel(_ level: Int, _ language: String) -> String {
        let titles = ["基础记忆", "概念理解", "情境应用", "综合分析", "复杂推理"]
        guard (1...titles.count).contains(level) else {
            return InterfaceLanguage.format("难度 %lld", language, Int64(level))
        }
        return "L" + String(level) + " · " + InterfaceLanguage.text(titles[level - 1], language)
    }

    static let entries = [
        "基础记忆|基礎記憶|Recall|Mémorisation|تذكّر|Запоминание|Memoria|Memorização|基礎記憶|기초 암기|Grundwissen",
        "概念理解|概念理解|Understanding|Compréhension|فهم المفاهيم|Понимание|Comprensión|Compreensão|概念理解|개념 이해|Verständnis",
        "情境应用|情境應用|Application|Application|تطبيق|Применение|Aplicación|Aplicação|知識の応用|상황 적용|Anwendung",
        "综合分析|綜合分析|Analysis|Analyse|تحليل متكامل|Комплексный анализ|Análisis integrado|Análise integrada|総合分析|종합 분석|Analyse",
        "复杂推理|複雜推理|Complex reasoning|Raisonnement complexe|استدلال معقّد|Сложное рассуждение|Razonamiento complejo|Raciocínio complexo|複合推論|복합 추론|Komplexes Schlussfolgern",

        "返回原题 / 目录|返回原題／目錄|Back to question or contents|Retour à la question ou au sommaire|العودة إلى السؤال أو الفهرس|К вопросу или оглавлению|Volver a la pregunta o al índice|Voltar à questão ou ao sumário|問題または目次に戻る|문제 또는 목차로 돌아가기|Zurück zur Frage oder zum Inhalt",
        "拖到窗口外|拖到視窗外|Drag outside the window|Glisser hors de la fenêtre|اسحب إلى خارج النافذة|Перетащите за пределы окна|Arrastrar fuera de la ventana|Arrastar para fora da janela|ウインドウの外へドラッグ|창 밖으로 드래그|Aus dem Fenster ziehen",
        "在独立窗口打开|在獨立視窗開啟|Open in Separate Window|Ouvrir dans une autre fenêtre|افتح في نافذة مستقلة|Открыть в отдельном окне|Abrir en otra ventana|Abrir em outra janela|別ウインドウで開く|별도 창에서 열기|In eigenem Fenster öffnen",
        "显示独立窗口|顯示獨立視窗|Show Separate Window|Afficher la fenêtre séparée|أظهر النافذة المستقلة|Показать отдельное окно|Mostrar ventana separada|Mostrar janela separada|別ウインドウを表示|별도 창 표시|Eigenes Fenster anzeigen",
        "移回此处|移回此處|Move Back Here|Ramener ici|أعد إلى هنا|Вернуть сюда|Volver a colocar aquí|Mover de volta para cá|ここに戻す|여기로 되돌리기|Hierher zurückverschieben",
        "内容已在独立窗口打开，关闭独立窗口即可移回。|內容已在獨立視窗開啟。關閉該視窗即可移回。|This content is open in a separate window. Close that window to move it back here.|Ce contenu est ouvert dans une autre fenêtre. Fermez-la pour le ramener ici.|المحتوى مفتوح في نافذة مستقلة. أغلقها لإعادته إلى هنا.|Материал открыт в отдельном окне. Закройте его, чтобы вернуть материал сюда.|Este contenido está abierto en otra ventana. Ciérrala para devolverlo aquí.|O conteúdo está em outra janela. Feche a janela para movê-lo de volta.|別ウインドウで表示中です。閉じるとここに戻ります。|콘텐츠가 별도 창에 열려 있습니다. 창을 닫으면 여기로 돌아옵니다.|Dieser Inhalt ist in einem eigenen Fenster geöffnet. Schließe es, um den Inhalt hierher zurückzuholen.",
        "教材已在主窗口右侧打开；拖出仅在主动操作后发生。|教材已在主視窗右側開啟。拖曳後才會另開視窗。|The textbook is open on the right. Drag it out to open a separate window.|Le manuel est ouvert à droite. Faites-le glisser hors de la fenêtre pour le détacher.|الكتاب مفتوح على اليمين. اسحبه للخارج لفتحه في نافذة مستقلة.|Учебник открыт справа. Перетащите его за пределы окна, чтобы открыть отдельно.|El manual está abierto a la derecha. Arrástralo fuera para abrir otra ventana.|O livro está aberto à direita. Arraste-o para fora para abrir outra janela.|教科書は右側に表示されています。外へドラッグすると別ウインドウで開きます。|교재가 오른쪽에 열려 있습니다. 창 밖으로 드래그하면 분리됩니다.|Das Lehrbuch ist rechts geöffnet. Ziehe es hinaus, um es in einem eigenen Fenster zu öffnen.",
        "教材原文|教材原文|Textbook Text|Texte du manuel|نص الكتاب|Текст учебника|Texto del manual|Texto do livro|教科書本文|교재 본문|Lehrbuchtext",
        "做题|做題|Practice|Exercices|التدريب|Практика|Practicar|Praticar|問題演習|문제 풀기|Üben",
        "组卷模考|組卷模考|Mock Exams|Examens blancs|اختبارات تجريبية|Пробные экзамены|Simulacros|Simulados|模擬試験|모의시험|Probeprüfungen",
        "学习|學習|Study|Étude|الدراسة|Учёба|Estudio|Estudo|学習|학습|Lernen",
        "工作空间|工作空間|Workspace|Espace de travail|مساحة العمل|Рабочая область|Espacio de trabajo|Área de trabalho|ワークスペース|작업 공간|Arbeitsbereich",
        "教材与题库|教材與題庫|Textbooks and Question Banks|Manuels et banques de questions|الكتب وبنوك الأسئلة|Учебники и банки заданий|Manuales y bancos de preguntas|Livros e bancos de questões|教科書と問題集|교재 및 문제 은행|Lehrbücher und Fragenbanken",
        "题库资源|題庫資源|Question Banks|Banques de questions|بنوك الأسئلة|Банки заданий|Bancos de preguntas|Bancos de questões|問題集|문제 은행|Fragenbanken",
        "错题复习|錯題複習|Review Mistakes|Revoir les erreurs|مراجعة الأخطاء|Работа над ошибками|Repasar errores|Revisar erros|間違いの復習|오답 복습|Fehler wiederholen",
        "我的收藏|我的收藏|My Favorites|Mes favoris|مفضلتي|Избранное|Mis favoritos|Meus favoritos|お気に入り|내 즐겨찾기|Meine Favoriten",
        "知识点|知識點|Key Concepts|Notions clés|مفاهيم أساسية|Ключевые понятия|Conceptos clave|Conceitos-chave|重要ポイント|핵심 개념|Schlüsselbegriffe",
        "教材资源库|教材資源庫|Textbook Library|Bibliothèque de manuels|مكتبة الكتب الدراسية|Библиотека учебников|Biblioteca de manuales|Biblioteca de livros|教科書ライブラリ|교재 라이브러리|Lehrbuchbibliothek",
        "个人管理|個人管理|Personal Dashboard|Tableau de bord personnel|لوحة التحكم الشخصية|Личный кабинет|Panel personal|Painel pessoal|マイページ|개인 대시보드|Persönliche Übersicht",
        "导入与导出|匯入與匯出|Import and Export|Importer et exporter|استيراد وتصدير|Импорт и экспорт|Importar y exportar|Importar e exportar|読み込みと書き出し|가져오기 및 내보내기|Import und Export",
        "切换已安装题库|切換已安裝題庫|Switch Installed Question Bank|Changer de banque de questions installée|بدّل بنك الأسئلة المثبت|Сменить установленный банк заданий|Cambiar banco de preguntas instalado|Trocar banco de questões instalado|インストール済み問題集を切り替え|설치된 문제 은행 전환|Installierte Fragenbank wechseln",
        "搜索当前题库|搜尋目前題庫|Search This Question Bank|Rechercher dans cette banque de questions|ابحث في بنك الأسئلة الحالي|Поиск в этом банке заданий|Buscar en este banco de preguntas|Buscar neste banco de questões|この問題集を検索|현재 문제 은행 검색|Diese Fragenbank durchsuchen",
        "查找章节|尋找章節|Find a Chapter|Rechercher un chapitre|ابحث عن فصل|Найти главу|Buscar un capítulo|Buscar um capítulo|章を検索|장 찾기|Kapitel suchen",
        "章节资源|章節資源|By Chapter|Par chapitre|حسب الفصل|По главам|Por capítulo|Por capítulo|章別|장별|Nach Kapitel",
        "全部题型|所有題型|All Question Types|Tous les types de questions|كل أنواع الأسئلة|Все типы заданий|Todos los tipos de preguntas|Todos os tipos de questão|すべての問題形式|모든 문제 유형|Alle Fragetypen",
        "章节目录|章節目錄|Chapter Contents|Sommaire des chapitres|فهرس الفصول|Оглавление по главам|Índice de capítulos|Sumário de capítulos|章の目次|장 목차|Kapitelübersicht",
        "当前范围暂无题目|目前範圍暫無題目|No questions in this selection|Aucune question dans cette sélection|لا توجد أسئلة في هذا النطاق|В выбранном разделе нет заданий|No hay preguntas en esta selección|Não há questões nesta seleção|この範囲に問題はありません|선택한 범위에 문제가 없습니다|Keine Fragen im ausgewählten Bereich",
        "正在载入当前范围…|正在載入目前範圍…|Loading selection…|Chargement de la sélection…|جارٍ تحميل النطاق…|Загрузка выбранного раздела…|Cargando selección…|Carregando seleção…|選択範囲を読み込み中…|선택 범위를 불러오는 중…|Auswahl wird geladen…",
        "全部教材（%lld）|所有教材（%lld）|All Textbooks (%lld)|Tous les manuels (%lld)|جميع الكتب (%lld)|Все учебники (%lld)|Todos los manuales (%lld)|Todos os livros (%lld)|すべての教科書（%lld）|모든 교재 (%lld)|Alle Lehrbücher (%lld)",
        "%lld 题|%lld 題|%lld questions|%lld questions|الأسئلة: %lld|Заданий: %lld|Preguntas: %lld|Questões: %lld|%lld 問|%lld문제|Fragen: %lld",
        "设置|設定|Settings|Réglages|الإعدادات|Настройки|Ajustes|Configurações|設定|설정|Einstellungen",
        "本机保存|儲存在本機|Saved Locally|Enregistré en local|محفوظ محليًا|Сохранено на устройстве|Guardado en este equipo|Salvo neste dispositivo|この端末に保存済み|이 기기에 저장됨|Lokal gespeichert",
        "本章全部题目|本章所有題目|All Questions in This Chapter|Toutes les questions de ce chapitre|كل أسئلة هذا الفصل|Все задания этой главы|Todas las preguntas del capítulo|Todas as questões deste capítulo|この章のすべての問題|이 장의 모든 문제|Alle Fragen in diesem Kapitel"
,
        "已载入 %lld 题|已載入 %lld 題|Loaded: %lld questions|Questions chargées : %lld|الأسئلة المحمّلة: %lld|Загружено заданий: %lld|Preguntas cargadas: %lld|Questões carregadas: %lld|%lld 問を読み込み済み|%lld문제 불러옴|Geladene Fragen: %lld",
        "题目未能载入|無法載入題目|Couldn't load questions|Impossible de charger les questions|تعذّر تحميل الأسئلة|Не удалось загрузить задания|No se pudieron cargar las preguntas|Não foi possível carregar as questões|問題を読み込めませんでした|문제를 불러오지 못했습니다|Fragen konnten nicht geladen werden",
        "读取失败，未当作零题打开原文。请重选范围后重试。|讀取失敗。請重新選取範圍再試一次。|Loading failed. Select the range again to retry.|Le chargement a échoué. Sélectionnez de nouveau la section pour réessayer.|تعذّر التحميل. أعد اختيار النطاق للمحاولة مجددًا.|Не удалось загрузить задания. Выберите раздел ещё раз.|Error de carga. Vuelve a seleccionar el intervalo para reintentar.|Falha no carregamento. Selecione o intervalo novamente.|読み込みに失敗しました。範囲を選び直して再試行してください。|불러오지 못했습니다. 범위를 다시 선택해 주세요.|Laden fehlgeschlagen. Wähle den Bereich erneut.",
        "选择题目后可在此作答。|選擇題目後即可在此作答。|Select a question to answer it here.|Sélectionnez une question pour y répondre ici.|اختر سؤالًا للإجابة عنه هنا.|Выберите задание, чтобы ответить здесь.|Selecciona una pregunta para responder aquí.|Selecione uma questão para responder aqui.|問題を選ぶとここで解答できます。|문제를 선택하면 여기서 답할 수 있습니다.|Wähle eine Frage aus, um sie hier zu beantworten.",
        "此窗口保留原题；返回主窗后可切换下一题。|此視窗保留原題。返回主視窗後可切換題目。|This window keeps the current question. Return to the main window to switch questions.|Cette fenêtre conserve la question affichée. Revenez à la fenêtre principale pour changer de question.|تظل هذه النافذة على السؤال الحالي. عد إلى النافذة الرئيسية لتغيير السؤال.|В этом окне остаётся текущий вопрос. Чтобы выбрать другой, вернитесь в главное окно.|Esta ventana conserva la pregunta actual. Vuelve a la ventana principal para cambiar de pregunta.|Esta janela mantém a questão atual. Volte à janela principal para trocar de questão.|このウインドウには現在の問題が表示されます。問題を切り替えるにはメインウインドウに戻ってください。|이 창에는 현재 문제가 표시됩니다. 문제를 바꾸려면 기본 창으로 돌아가세요.|Dieses Fenster zeigt weiterhin die aktuelle Frage. Zum Wechseln kehre ins Hauptfenster zurück.",
        "请选择题型|請選擇題型|Select a question type|Sélectionnez un type de question|اختر نوعًا من الأسئلة|Выберите тип задания|Selecciona un tipo de pregunta|Selecione um tipo de questão|問題形式を選択|문제 유형 선택|Wähle einen Fragetyp",
        "选择教材或题目|選擇教材或題目|Select a textbook or question|Sélectionnez un manuel ou une question|اختر كتابًا دراسيًا أو سؤالًا|Выберите учебник или задание|Selecciona un manual o una pregunta|Selecione um livro ou uma questão|教科書または問題を選択|교재 또는 문제 선택|Wähle ein Lehrbuch oder eine Frage",
        "筛选|篩選|Filters|Filtres|عوامل التصفية|Фильтры|Filtros|Filtros|絞り込み|필터|Filter",
        "全部章节|所有章節|All Chapters|Tous les chapitres|كل الفصول|Все главы|Todos los capítulos|Todos os capítulos|すべての章|모든 장|Alle Kapitel",
        "全部考点|所有考點|All Topics|Tous les sujets|كل الموضوعات|Все темы|Todos los temas|Todos os tópicos|すべてのトピック|모든 주제|Alle Themen",
        "题型 · 全部|題型・全部|Question Types: All|Types de questions : tous|أنواع الأسئلة: الكل|Типы заданий: все|Tipos de preguntas: todos|Tipos de questão: todos|問題形式：すべて|문제 유형: 전체|Fragetypen: Alle",
        "题型 · 已筛选|題型・已篩選|Question Types: Filtered|Types de questions : filtrés|أنواع الأسئلة: تمت تصفيتها|Типы заданий: отфильтрованы|Tipos de preguntas: filtrados|Tipos de questão: filtrados|問題形式：絞り込み済み|문제 유형: 필터 적용됨|Fragetypen: Gefiltert",
        "全部难度|所有難度|All Difficulty Levels|Tous les niveaux|كل مستويات الصعوبة|Все уровни сложности|Todos los niveles de dificultad|Todos os níveis de dificuldade|すべての難易度|모든 난이도|Alle Schwierigkeitsgrade",
        "难度 %lld|難度 %lld|Difficulty %lld|Difficulté %lld|الصعوبة %lld|Сложность %lld|Dificultad %lld|Dificuldade %lld|難易度 %lld|난이도 %lld|Schwierigkeit %lld",
        "加载更多题目|載入更多題目|Load More Questions|Charger plus de questions|حمّل المزيد من الأسئلة|Загрузить ещё задания|Cargar más preguntas|Carregar mais questões|問題をさらに読み込む|문제 더 불러오기|Weitere Fragen laden",
    ].reduce(into: [String:[String:String]]()) { result, line in
        let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        precondition(parts.count == locales.count)
        result[parts[0]] = Dictionary(uniqueKeysWithValues: zip(locales, parts))
    }
}
