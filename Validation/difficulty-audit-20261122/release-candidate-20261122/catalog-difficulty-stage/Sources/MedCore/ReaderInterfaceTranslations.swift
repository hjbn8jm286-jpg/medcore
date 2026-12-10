// Offline interface strings only. Never pass textbook text to this catalog.
enum ReaderInterfaceTranslations {
    static let entries: [String: [String: String]] = [
        "教材原文": ["zh-Hans": "教材原文",
            "zh-Hant": "教材原文", "en": "Textbook text", "fr": "Texte du manuel", "ar": "نص الكتاب", "ru": "Текст учебника", "es": "Texto del manual", "pt": "Texto do livro", "ja": "教科書本文", "ko": "교재 원문", "de": "Lehrbuchtext"
        ],
        "上一页": ["zh-Hans": "上一页",
            "zh-Hant": "上一頁", "en": "Previous Page", "fr": "Page précédente", "ar": "الصفحة السابقة", "ru": "Предыдущая страница", "es": "Página anterior", "pt": "Página anterior", "ja": "前のページ", "ko": "이전 페이지", "de": "Vorherige Seite"
        ],
        "页码": ["zh-Hans": "页码",
            "zh-Hant": "頁碼", "en": "Page Number", "fr": "Numéro de page", "ar": "رقم الصفحة", "ru": "Номер страницы", "es": "Número de página", "pt": "Número de página", "ja": "ページ番号", "ko": "쪽 번호", "de": "Seitennummer"
        ],
        "印刷页码": ["zh-Hans": "印刷页码",
            "zh-Hant": "印刷頁碼", "en": "Printed Page Number", "fr": "Numéro de page imprimée", "ar": "رقم الصفحة المطبوعة", "ru": "Номер печатной страницы", "es": "Número de página impresa", "pt": "Número da página impressa", "ja": "印刷版のページ番号", "ko": "인쇄본 쪽 번호", "de": "Seitennummer der Druckausgabe"
        ],
        "前往": ["zh-Hans": "前往",
            "zh-Hant": "前往", "en": "Go", "fr": "Aller", "ar": "انتقال", "ru": "Перейти", "es": "Ir", "pt": "Ir", "ja": "移動", "ko": "이동", "de": "Los"
        ],
        "下一页": ["zh-Hans": "下一页",
            "zh-Hant": "下一頁", "en": "Next Page", "fr": "Page suivante", "ar": "الصفحة التالية", "ru": "Следующая страница", "es": "Página siguiente", "pt": "Próxima página", "ja": "次のページ", "ko": "다음 페이지", "de": "Nächste Seite"
        ],
        "缩小": ["zh-Hans": "缩小",
            "zh-Hant": "縮小", "en": "Zoom Out", "fr": "Réduire le zoom", "ar": "تصغير", "ru": "Уменьшить", "es": "Alejar", "pt": "Diminuir zoom", "ja": "縮小", "ko": "축소", "de": "Verkleinern"
        ],
        "放大": ["zh-Hans": "放大",
            "zh-Hant": "放大", "en": "Zoom In", "fr": "Agrandir", "ar": "تكبير", "ru": "Увеличить", "es": "Acercar", "pt": "Aumentar zoom", "ja": "拡大", "ko": "확대", "de": "Vergrößern"
        ],
        "更多": ["zh-Hans": "更多",
            "zh-Hant": "更多", "en": "More", "fr": "Plus", "ar": "المزيد", "ru": "Ещё", "es": "Más", "pt": "Mais", "ja": "その他", "ko": "더 보기", "de": "Mehr"
        ],
        "从第1页": ["zh-Hans": "从第1页",
            "zh-Hant": "從第1頁", "en": "Go to First Page", "fr": "Aller à la première page", "ar": "انتقال إلى الصفحة الأولى", "ru": "К первой странице", "es": "Ir a la primera página", "pt": "Ir para a primeira página", "ja": "最初のページへ", "ko": "첫 페이지로", "de": "Zur ersten Seite"
        ],
        "还原100%": ["zh-Hans": "还原100%",
            "zh-Hant": "還原100%", "en": "Reset Zoom to 100%", "fr": "Rétablir le zoom à 100 %", "ar": "إعادة التكبير إلى 100٪", "ru": "Вернуть масштаб 100 %", "es": "Restablecer zoom al 100 %", "pt": "Restaurar zoom para 100%", "ja": "倍率を100%に戻す", "ko": "배율을 100%로 복원", "de": "Zoom auf 100 % zurücksetzen"
        ],
        "手形平移": ["zh-Hans": "手形平移",
            "zh-Hant": "手形平移", "en": "Hand Tool", "fr": "Outil Main", "ar": "أداة اليد", "ru": "Инструмент «Рука»", "es": "Herramienta Mano", "pt": "Ferramenta Mão", "ja": "手のひらツール", "ko": "손 도구", "de": "Hand-Werkzeug"
        ],
        "字体": ["zh-Hans": "字体",
            "zh-Hant": "字型", "en": "Font", "fr": "Police", "ar": "الخط", "ru": "Шрифт", "es": "Fuente", "pt": "Fonte", "ja": "フォント", "ko": "글꼴", "de": "Schriftart"
        ],
        "字号": ["zh-Hans": "字号",
            "zh-Hant": "字級", "en": "Font Size", "fr": "Taille du texte", "ar": "حجم الخط", "ru": "Размер шрифта", "es": "Tamaño de letra", "pt": "Tamanho da fonte", "ja": "文字サイズ", "ko": "글자 크기", "de": "Schriftgröße"
        ],
        "%lld 磅": ["zh-Hans": "%lld 磅",
            "zh-Hant": "%lld 點", "en": "%lld pt", "fr": "%lld pt", "ar": "%lld نقطة", "ru": "%lld пт", "es": "%lld pt", "pt": "%lld pt", "ja": "%lld ポイント", "ko": "%lld포인트", "de": "%lld pt"
        ],
        "朗读当前页": ["zh-Hans": "朗读当前页",
            "zh-Hant": "朗讀目前頁面", "en": "Read Current Page Aloud", "fr": "Lire la page à voix haute", "ar": "قراءة الصفحة الحالية بصوت عالٍ", "ru": "Прочитать текущую страницу вслух", "es": "Leer esta página en voz alta", "pt": "Ler a página atual em voz alta", "ja": "現在のページを読み上げる", "ko": "현재 페이지 소리 내어 읽기", "de": "Aktuelle Seite vorlesen"
        ],
        "继续朗读": ["zh-Hans": "继续朗读",
            "zh-Hant": "繼續朗讀", "en": "Resume Reading Aloud", "fr": "Reprendre la lecture", "ar": "استئناف القراءة", "ru": "Продолжить чтение", "es": "Reanudar lectura", "pt": "Retomar leitura", "ja": "読み上げを再開", "ko": "읽어주기 계속", "de": "Vorlesen fortsetzen"
        ],
        "暂停朗读": ["zh-Hans": "暂停朗读",
            "zh-Hant": "暫停朗讀", "en": "Pause Reading Aloud", "fr": "Mettre la lecture en pause", "ar": "إيقاف القراءة مؤقتًا", "ru": "Приостановить чтение", "es": "Pausar lectura", "pt": "Pausar leitura", "ja": "読み上げを一時停止", "ko": "읽어주기 일시 정지", "de": "Vorlesen pausieren"
        ],
        "停止朗读": ["zh-Hans": "停止朗读",
            "zh-Hant": "停止朗讀", "en": "Stop Reading Aloud", "fr": "Arrêter la lecture", "ar": "إيقاف القراءة", "ru": "Остановить чтение", "es": "Detener lectura", "pt": "Parar leitura", "ja": "読み上げを停止", "ko": "읽어주기 중지", "de": "Vorlesen beenden"
        ],
        "查找正文": ["zh-Hans": "查找正文",
            "zh-Hant": "搜尋正文", "en": "Find in Text", "fr": "Rechercher dans le texte", "ar": "بحث في النص", "ru": "Поиск по тексту", "es": "Buscar en el texto", "pt": "Buscar no texto", "ja": "本文を検索", "ko": "본문 검색", "de": "Im Text suchen"
        ],
        "询问选文 AI": ["zh-Hans": "询问选文 AI",
            "zh-Hant": "向 AI 詢問選取文字", "en": "Ask AI About Selected Text", "fr": "Interroger l’IA sur le texte sélectionné", "ar": "اسأل الذكاء الاصطناعي عن النص المحدد", "ru": "Спросить ИИ о выделенном тексте", "es": "Preguntar a la IA sobre el texto seleccionado", "pt": "Perguntar à IA sobre o texto selecionado", "ja": "選択した文章についてAIに質問", "ko": "선택한 텍스트를 AI에 질문", "de": "KI zum ausgewählten Text fragen"
        ],
        "收起教材信息": ["zh-Hans": "收起教材信息",
            "zh-Hant": "收合教材資訊", "en": "Hide Textbook Details", "fr": "Masquer les informations du manuel", "ar": "إخفاء معلومات الكتاب", "ru": "Скрыть сведения об учебнике", "es": "Ocultar información del manual", "pt": "Ocultar informações do livro", "ja": "教科書情報を隠す", "ko": "교재 정보 접기", "de": "Lehrbuchdetails ausblenden"
        ],
        "展开教材信息": ["zh-Hans": "展开教材信息",
            "zh-Hant": "展開教材資訊", "en": "Show Textbook Details", "fr": "Afficher les informations du manuel", "ar": "إظهار معلومات الكتاب", "ru": "Показать сведения об учебнике", "es": "Mostrar información del manual", "pt": "Mostrar informações do livro", "ja": "教科書情報を表示", "ko": "교재 정보 펼치기", "de": "Lehrbuchdetails einblenden"
        ],
        "导入已清理 TXT": ["zh-Hans": "导入已清理 TXT",
            "zh-Hant": "匯入已清理的 TXT", "en": "Import Cleaned TXT", "fr": "Importer le TXT nettoyé", "ar": "استيراد ملف TXT المنقّح", "ru": "Импортировать очищенный TXT", "es": "Importar TXT depurado", "pt": "Importar TXT revisado", "ja": "整形済みのTXTを読み込む", "ko": "정리된 TXT 가져오기", "de": "Bereinigte TXT-Datei importieren"
        ],
        "返回原题": ["zh-Hans": "返回原题",
            "zh-Hant": "返回原題", "en": "Back to Question", "fr": "Retour à la question", "ar": "العودة إلى السؤال", "ru": "Вернуться к вопросу", "es": "Volver a la pregunta", "pt": "Voltar à questão", "ja": "問題に戻る", "ko": "문제로 돌아가기", "de": "Zurück zur Frage"
        ],
        "关闭": ["zh-Hans": "关闭",
            "zh-Hant": "關閉", "en": "Close", "fr": "Fermer", "ar": "إغلاق", "ru": "Закрыть", "es": "Cerrar", "pt": "Fechar", "ja": "閉じる", "ko": "닫기", "de": "Schließen"
        ],
        "关闭查找": ["zh-Hans": "关闭查找",
            "zh-Hant": "關閉搜尋", "en": "Close Search", "fr": "Fermer la recherche", "ar": "إغلاق البحث", "ru": "Закрыть поиск", "es": "Cerrar búsqueda", "pt": "Fechar busca", "ja": "検索を閉じる", "ko": "검색 닫기", "de": "Suche schließen"
        ],
        "第%lld页": ["zh-Hans": "第%lld页",
            "zh-Hant": "第%lld頁", "en": "Page %lld", "fr": "Page %lld", "ar": "الصفحة %lld", "ru": "Страница %lld", "es": "Página %lld", "pt": "Página %lld", "ja": "%lldページ", "ko": "%lld쪽", "de": "Seite %lld"
        ],
        "共%lld页": ["zh-Hans": "共%lld页",
            "zh-Hant": "共%lld頁", "en": "%lld pages total", "fr": "%lld pages au total", "ar": "عدد الصفحات: %lld", "ru": "Всего страниц: %lld", "es": "Total de páginas: %lld", "pt": "Total de páginas: %lld", "ja": "全%lldページ", "ko": "총 %lld쪽", "de": "Seiten insgesamt: %lld"
        ],
        "第%lld页 · %@": ["zh-Hans": "第%lld页 · %@",
            "zh-Hant": "第%lld頁 · %@", "en": "Page %lld · %@", "fr": "Page %lld · %@", "ar": "الصفحة %lld · %@", "ru": "Страница %lld · %@", "es": "Página %lld · %@", "pt": "Página %lld · %@", "ja": "%lldページ · %@", "ko": "%lld쪽 · %@", "de": "Seite %lld · %@"
        ],
        "朗读第%lld页": ["zh-Hans": "朗读第%lld页",
            "zh-Hant": "朗讀第%lld頁", "en": "Reading page %lld aloud", "fr": "Lecture de la page %lld", "ar": "قراءة الصفحة %lld بصوت عالٍ", "ru": "Чтение страницы %lld вслух", "es": "Leyendo en voz alta la página %lld", "pt": "Lendo a página %lld em voz alta", "ja": "%lldページを読み上げ中", "ko": "%lld쪽 읽어주는 중", "de": "Seite %lld wird vorgelesen"
        ],
        "ISBN %@ · 仅本机阅读": ["zh-Hans": "ISBN %@ · 仅本机阅读",
            "zh-Hant": "ISBN %@ · 僅限本機閱讀", "en": "ISBN %@ · On-device reading only", "fr": "ISBN %@ · Lecture sur cet appareil uniquement", "ar": "ISBN %@ · القراءة على هذا الجهاز فقط", "ru": "ISBN %@ · Чтение только на этом устройстве", "es": "ISBN %@ · Lectura solo en este dispositivo", "pt": "ISBN %@ · Leitura apenas neste dispositivo", "ja": "ISBN %@ · この端末でのみ閲覧", "ko": "ISBN %@ · 이 기기에서만 읽기", "de": "ISBN %@ · Lesen nur auf diesem Gerät"
        ],
        "依据未打开：%@": ["zh-Hans": "依据未打开：%@",
            "zh-Hant": "依據未開啟：%@", "en": "Could not open the source: %@", "fr": "Impossible d’ouvrir la source : %@", "ar": "تعذّر فتح المصدر: %@", "ru": "Не удалось открыть источник: %@", "es": "No se pudo abrir la fuente: %@", "pt": "Não foi possível abrir a fonte: %@", "ja": "出典を開けませんでした：%@", "ko": "근거를 열 수 없음: %@", "de": "Quelle konnte nicht geöffnet werden: %@"
        ],
        "朗读、查找⌘F、询问AI⌘⇧A、字体、平移和导入": ["zh-Hans": "朗读、查找⌘F、询问AI⌘⇧A、字体、平移和导入",
            "zh-Hant": "朗讀、搜尋⌘F、詢問 AI ⌘⇧A、字型、平移與匯入", "en": "Read aloud, find (⌘F), ask AI (⌘⇧A), change font, pan, and import", "fr": "Lecture à voix haute, recherche (⌘F), IA (⌘⇧A), police, déplacement et importation", "ar": "القراءة بصوت عالٍ، البحث (⌘F)، سؤال الذكاء الاصطناعي (⌘⇧A)، الخط، التحريك والاستيراد", "ru": "Чтение вслух, поиск (⌘F), вопрос ИИ (⌘⇧A), шрифт, перемещение и импорт", "es": "Lectura en voz alta, búsqueda (⌘F), consulta a la IA (⌘⇧A), fuente, desplazamiento e importación", "pt": "Leitura em voz alta, busca (⌘F), pergunta à IA (⌘⇧A), fonte, deslocamento e importação", "ja": "読み上げ、検索（⌘F）、AIに質問（⌘⇧A）、フォント、移動、読み込み", "ko": "읽어주기, 검색(⌘F), AI에게 질문(⌘⇧A), 글꼴, 이동 및 가져오기", "de": "Vorlesen, Suchen (⌘F), KI fragen (⌘⇧A), Schrift, Verschieben und Importieren"
        ],
        "自动候选，未人工核验，不代表答案正确。": ["zh-Hans": "自动候选，未人工核验，不代表答案正确。",
            "zh-Hant": "自動推薦，未經人工核對，不代表答案正確。", "en": "Automatically suggested and not manually verified. This does not confirm the answer.", "fr": "Suggestion automatique non vérifiée manuellement. Elle ne confirme pas la réponse.", "ar": "اقتراح آلي لم يُراجع يدويًا، ولا يؤكد صحة الإجابة.", "ru": "Подобрано автоматически, без ручной проверки. Это не подтверждает правильность ответа.", "es": "Sugerencia automática sin revisión manual. No confirma la respuesta.", "pt": "Sugestão automática sem revisão humana. Não confirma a resposta.", "ja": "自動で提示された候補で、目視確認はされていません。解答の正しさを保証するものではありません。", "ko": "자동 추천이며 사람이 검토하지 않았습니다. 정답임을 보장하지 않습니다.", "de": "Automatisch vorgeschlagen und nicht manuell geprüft. Dies bestätigt die Antwort nicht."
        ],
        "页码据对页推定，原文段落已核对。": ["zh-Hans": "页码据对页推定，原文段落已核对。",
            "zh-Hant": "頁碼依對頁推定，原文段落已核對。", "en": "The page number was inferred from the facing page. The source passage was verified.", "fr": "La pagination a été déduite de la page en vis-à-vis. Le passage source a été vérifié.", "ar": "استُدلّ على رقم الصفحة من الصفحة المقابلة، وتحقّقنا من الفقرة الأصلية.", "ru": "Номер страницы определён по соседней странице разворота. Фрагмент оригинала сверён.", "es": "El número se dedujo de la página opuesta. El fragmento original se verificó.", "pt": "A numeração foi deduzida pela página oposta. O trecho original foi conferido.", "ja": "ページ番号は見開きの反対側から推定しました。該当箇所の原文は照合済みです。", "ko": "쪽 번호는 마주 보는 페이지를 바탕으로 추정했으며 원문 단락은 대조했습니다.", "de": "Die Seitennummer wurde aus der gegenüberliegenden Seite abgeleitet. Der Originalabsatz wurde geprüft."
        ],
        "拖动教材信息分隔线；双击收起或展开": ["zh-Hans": "拖动教材信息分隔线；双击收起或展开",
            "zh-Hant": "拖曳教材資訊分隔線；按兩下收合或展開", "en": "Drag the textbook details divider. Double-click to hide or show details.", "fr": "Faites glisser le séparateur. Double-cliquez pour masquer ou afficher les informations du manuel.", "ar": "اسحب فاصل معلومات الكتاب، أو انقر عليه مرتين لإخفاء المعلومات أو إظهارها.", "ru": "Перетащите разделитель. Двойной щелчок скрывает или показывает сведения об учебнике.", "es": "Arrastra el separador. Haz doble clic para ocultar o mostrar la información del manual.", "pt": "Arraste o divisor. Clique duas vezes para ocultar ou mostrar as informações do livro.", "ja": "教科書情報の仕切りをドラッグします。ダブルクリックで表示・非表示を切り替えます。", "ko": "교재 정보 구분선을 드래그하세요. 두 번 클릭하면 정보가 접히거나 펼쳐집니다.", "de": "Trennlinie der Lehrbuchdetails ziehen. Doppelklicken, um Details ein- oder auszublenden."
        ],
        "尚未导入本机原文。": ["zh-Hans": "尚未导入本机原文。",
            "zh-Hant": "尚未匯入本機原文。", "en": "No textbook text has been imported to this device.", "fr": "Le texte original n’a pas encore été importé sur cet appareil.", "ar": "لم يُستورد نص الكتاب إلى هذا الجهاز بعد.", "ru": "Текст учебника ещё не импортирован на это устройство.", "es": "Aún no se ha importado el texto original a este dispositivo.", "pt": "O texto original ainda não foi importado para este dispositivo.", "ja": "この端末にはまだ原文が読み込まれていません。", "ko": "이 기기에 원문을 아직 가져오지 않았습니다.", "de": "Der Originaltext wurde noch nicht auf dieses Gerät importiert."
        ],
        "此页原文待补，未推断缺失内容。": ["zh-Hans": "此页原文待补，未推断缺失内容。",
            "zh-Hant": "此頁原文待補，未推定缺少的內容。", "en": "The original text for this page is missing. Nothing has been filled in by inference.", "fr": "Le texte original de cette page manque. Aucun contenu n’a été reconstitué par déduction.", "ar": "النص الأصلي لهذه الصفحة غير متاح، ولم يُملأ المحتوى المفقود بالتخمين.", "ru": "Оригинал этой страницы отсутствует. Пропуски не восполнялись догадками.", "es": "Falta el texto original de esta página. No se ha reconstruido el contenido que falta.", "pt": "Falta o texto original desta página. Nenhum conteúdo ausente foi preenchido por inferência.", "ja": "このページの原文は未収録です。欠けた内容は推測で補っていません。", "ko": "이 페이지의 원문이 아직 없습니다. 누락된 내용을 추정해 채우지 않았습니다.", "de": "Der Originaltext dieser Seite fehlt. Fehlende Inhalte wurden nicht ergänzt."
        ],
        "正在验证并定位教材依据…": ["zh-Hans": "正在验证并定位教材依据…",
            "zh-Hant": "正在驗證並定位教材依據…", "en": "Verifying and locating the textbook passage…", "fr": "Vérification et recherche du passage du manuel…", "ar": "جارٍ التحقق من المقطع وتحديد موضعه في الكتاب…", "ru": "Проверяем и ищем фрагмент в учебнике…", "es": "Verificando y localizando el fragmento del manual…", "pt": "Verificando e localizando o trecho do livro…", "ja": "教科書の該当箇所を確認しています…", "ko": "교재 근거를 확인하고 찾는 중…", "de": "Lehrbuchstelle wird gesucht und geprüft…"
        ],
        "教材尚未打开，请查看下方提示。": ["zh-Hans": "教材尚未打开，请查看下方提示。",
            "zh-Hant": "教材尚未開啟，請查看下方提示。", "en": "The textbook is not open. See the message below.", "fr": "Le manuel n’est pas ouvert. Consultez le message ci-dessous.", "ar": "الكتاب غير مفتوح. راجع الرسالة أدناه.", "ru": "Учебник не открыт. См. сообщение ниже.", "es": "El manual no está abierto. Consulta el mensaje de abajo.", "pt": "O livro não está aberto. Veja o aviso abaixo.", "ja": "教科書は開いていません。下のメッセージを確認してください。", "ko": "교재가 열리지 않았습니다. 아래 안내를 확인하세요.", "de": "Das Lehrbuch ist nicht geöffnet. Beachten Sie den Hinweis unten."
        ],
        "文本超过10 MB。": ["zh-Hans": "文本超过10 MB。",
            "zh-Hant": "文字檔超過 10 MB。", "en": "The text file exceeds 10 MB.", "fr": "Le fichier texte dépasse 10 Mo.", "ar": "يتجاوز حجم الملف النصي 10 ميغابايت.", "ru": "Размер текстового файла превышает 10 МБ.", "es": "El archivo de texto supera los 10 MB.", "pt": "O arquivo de texto excede 10 MB.", "ja": "テキストファイルが10 MBを超えています。", "ko": "텍스트 파일이 10MB를 초과합니다.", "de": "Die Textdatei ist größer als 10 MB."
        ],
        "已保存到本机教材原文目录。净读版优先显示，旧版文件保留。": ["zh-Hans": "已保存到本机教材原文目录。净读版优先显示，旧版文件保留。",
            "zh-Hant": "已儲存至本機教材原文資料夾。優先顯示淨讀版，舊版檔案已保留。", "en": "Saved to the local textbook folder. The cleaned copy is shown first; older files are kept.", "fr": "Enregistré dans le dossier local du manuel. La copie nettoyée est prioritaire ; les anciens fichiers sont conservés.", "ar": "حُفظ النص في مجلد الكتاب على هذا الجهاز. تُعرض النسخة المنقّحة أولًا وتبقى الملفات القديمة محفوظة.", "ru": "Сохранено в локальную папку учебника. Сначала показывается очищенная копия; старые файлы сохранены.", "es": "Guardado en la carpeta local del manual. Se muestra primero la copia depurada y se conservan los archivos anteriores.", "pt": "Salvo na pasta local do livro. A cópia revisada tem prioridade e os arquivos anteriores são mantidos.", "ja": "端末の教科書フォルダに保存しました。整形済みの版を優先して表示し、以前のファイルは保持します。", "ko": "기기의 교재 원문 폴더에 저장했습니다. 정리본을 우선 표시하고 이전 파일은 보관합니다.", "de": "Im lokalen Lehrbuchordner gespeichert. Die bereinigte Fassung wird bevorzugt angezeigt, ältere Dateien bleiben erhalten."
        ],
        "请先选中文字，再按⌘⇧A；不会发送整页。": ["zh-Hans": "请先选中文字，再按⌘⇧A；不会发送整页。",
            "zh-Hant": "請先選取文字，再按 ⌘⇧A；不會傳送整頁。", "en": "Select text first, then press ⌘⇧A. The full page will not be sent.", "fr": "Sélectionnez du texte, puis appuyez sur ⌘⇧A. La page entière ne sera pas envoyée.", "ar": "حدّد النص أولًا، ثم اضغط ⌘⇧A. لن تُرسل الصفحة كاملةً.", "ru": "Сначала выделите текст, затем нажмите ⌘⇧A. Страница целиком не отправляется.", "es": "Selecciona texto y pulsa ⌘⇧A. No se enviará la página completa.", "pt": "Selecione o texto e pressione ⌘⇧A. A página inteira não será enviada.", "ja": "文章を選択してから⌘⇧Aを押してください。ページ全体が送信されることはありません。", "ko": "텍스트를 먼저 선택한 다음 ⌘⇧A를 누르세요. 페이지 전체는 전송되지 않습니다.", "de": "Wählen Sie zuerst Text aus und drücken Sie dann ⌘⇧A. Die ganze Seite wird nicht gesendet."
        ],
        "本机图文原文已验证并载入；图表置于对应印刷页正文后，无同步或外部服务。": ["zh-Hans": "本机图文原文已验证并载入；图表置于对应印刷页正文后，无同步或外部服务。",
            "zh-Hant": "本機圖文原文已驗證並載入；圖表位於對應印刷頁的正文之後，不同步也不使用外部服務。", "en": "The local illustrated text was verified and loaded. Figures and tables follow the corresponding printed page text. No sync or external service is used.", "fr": "Le texte illustré local a été vérifié et chargé. Les figures et tableaux suivent le texte de la page imprimée correspondante. Aucun service externe ni synchronisation.", "ar": "تم التحقق من النص المصوّر المحلي وتحميله. تأتي الأشكال والجداول بعد نص الصفحة المطبوعة المقابلة. لا تُستخدم المزامنة أو الخدمات الخارجية.", "ru": "Локальный иллюстрированный текст проверен и загружен. Иллюстрации и таблицы следуют за текстом соответствующей печатной страницы. Синхронизация и внешние службы не используются.", "es": "Se verificó y cargó el texto ilustrado local. Las figuras y tablas aparecen después del texto de su página impresa. No se usa sincronización ni servicios externos.", "pt": "O texto ilustrado local foi verificado e carregado. As figuras e tabelas vêm após o texto da página impressa correspondente. Não há sincronização nem serviços externos.", "ja": "端末内の図表付き原文を検証し、読み込みました。図表は対応する印刷ページの本文の後に表示されます。同期や外部サービスは利用していません。", "ko": "기기에 저장된 그림과 표가 포함된 원문을 검증하고 불러왔습니다. 그림과 표는 해당 인쇄본 페이지의 본문 뒤에 표시됩니다. 동기화나 외부 서비스는 사용하지 않습니다.", "de": "Der lokale illustrierte Text wurde geprüft und geladen. Abbildungen und Tabellen folgen nach dem Text der jeweiligen Druckseite. Es werden keine Synchronisierung oder externen Dienste genutzt."
        ],
        "此版教材尚无已确认原文。": ["zh-Hans": "此版教材尚无已确认原文。",
            "zh-Hant": "此版教材尚無已確認的原文。", "en": "No verified source text is available for this edition.", "fr": "Aucun texte source vérifié n’est disponible pour cette édition.", "ar": "لا يتوفر نص أصلي موثّق لهذه الطبعة.", "ru": "Для этого издания нет проверенного оригинального текста.", "es": "No hay texto original verificado para esta edición.", "pt": "Não há texto original verificado para esta edição.", "ja": "この版で確認済みの原文はまだありません。", "ko": "이 판본에 대해 검증된 원문이 아직 없습니다.", "de": "Für diese Ausgabe ist kein überprüfter Originaltext verfügbar."
        ],
        "尚未导入本机教材原文。": ["zh-Hans": "尚未导入本机教材原文。",
            "zh-Hant": "尚未匯入本機教材原文。", "en": "No textbook text has been imported to this device.", "fr": "Le texte du manuel n’a pas encore été importé sur cet appareil.", "ar": "لم يُستورد نص الكتاب إلى هذا الجهاز بعد.", "ru": "Текст учебника ещё не импортирован на это устройство.", "es": "Aún no se ha importado el texto del manual a este dispositivo.", "pt": "O texto do livro ainda não foi importado para este dispositivo.", "ja": "この端末にはまだ教科書の原文が読み込まれていません。", "ko": "이 기기에 교재 원문을 아직 가져오지 않았습니다.", "de": "Der Lehrbuchtext wurde noch nicht auf dieses Gerät importiert."
        ],
        "本机教材原文缺失，无法打开依据。请返回原题。": ["zh-Hans": "本机教材原文缺失，无法打开依据。请返回原题。",
            "zh-Hant": "本機教材原文缺失，無法開啟依據。請返回原題。", "en": "The local textbook text is missing, so the passage cannot be opened. Return to the question.", "fr": "Le texte local du manuel manque. Impossible d’ouvrir le passage. Revenez à la question.", "ar": "نص الكتاب المحلي غير موجود، لذا يتعذّر فتح المقطع. عُد إلى السؤال.", "ru": "Локальный текст учебника отсутствует, поэтому фрагмент не открыть. Вернитесь к вопросу.", "es": "Falta el texto local del manual y no se puede abrir el fragmento. Vuelve a la pregunta.", "pt": "O texto local do livro não foi encontrado e não é possível abrir o trecho. Volte à questão.", "ja": "端末内に教科書の原文がないため、該当箇所を開けません。問題に戻ってください。", "ko": "기기에 교재 원문이 없어 근거를 열 수 없습니다. 문제로 돌아가세요.", "de": "Der lokale Lehrbuchtext fehlt. Die Textstelle lässt sich nicht öffnen. Kehren Sie zur Frage zurück."
        ],
        "本机教材版本与已核验版本不符，未跳转。请返回原题。": ["zh-Hans": "本机教材版本与已核验版本不符，未跳转。请返回原题。",
            "zh-Hant": "本機教材版本與已核驗的版本不符，未跳轉。請返回原題。", "en": "The local edition does not match the verified edition. No page was opened. Return to the question.", "fr": "L’édition locale ne correspond pas à l’édition vérifiée. Aucune page n’a été ouverte. Revenez à la question.", "ar": "الطبعة المحلية لا تطابق الطبعة التي جرى التحقق منها. لم تُفتح أي صفحة. عُد إلى السؤال.", "ru": "Локальное издание не совпадает с проверенным. Переход отменён. Вернитесь к вопросу.", "es": "La edición local no coincide con la verificada. No se abrió ninguna página. Vuelve a la pregunta.", "pt": "A edição local não corresponde à edição verificada. Nenhuma página foi aberta. Volte à questão.", "ja": "端末内の版が確認済みの版と異なるため、ページを開きませんでした。問題に戻ってください。", "ko": "기기에 저장된 교재 판본이 검증된 판본과 달라 페이지를 열지 않았습니다. 문제로 돌아가세요.", "de": "Die lokale Ausgabe stimmt nicht mit der geprüften Ausgabe überein. Die Seite wurde nicht geöffnet. Kehren Sie zur Frage zurück."
        ],
        "本机原文已载入；未连接同步或外部服务。": ["zh-Hans": "本机原文已载入；未连接同步或外部服务。",
            "zh-Hant": "已載入本機原文，未連接同步或外部服務。", "en": "Local textbook text loaded. No sync or external service is connected.", "fr": "Texte local chargé. Aucun service externe ni de synchronisation n’est connecté.", "ar": "تم تحميل نص الكتاب المحلي. لا اتصال بالمزامنة أو الخدمات الخارجية.", "ru": "Локальный текст учебника загружен. Синхронизация и внешние службы не подключены.", "es": "Se cargó el texto local del manual. No hay conexión con servicios externos ni de sincronización.", "pt": "O texto local do livro foi carregado. Não há conexão com sincronização ou serviços externos.", "ja": "端末内の原文を読み込みました。同期や外部サービスには接続していません。", "ko": "기기의 교재 원문을 불러왔습니다. 동기화나 외부 서비스에 연결하지 않았습니다.", "de": "Lokaler Lehrbuchtext geladen. Es besteht keine Verbindung zu Synchronisierung oder externen Diensten."
        ],
        "插图图层未启用：%@ 正文和已核验依据仍可阅读。": ["zh-Hans": "插图图层未启用：%@ 正文和已核验依据仍可阅读。",
            "zh-Hant": "插圖圖層未啟用：%@ 正文及已核驗的依據仍可閱讀。", "en": "Illustrations are unavailable: %@ The text and verified passages can still be read.", "fr": "Les illustrations ne sont pas disponibles : %@ Le texte et les passages vérifiés restent lisibles.", "ar": "الرسوم التوضيحية غير متاحة: %@ لا يزال النص والمقاطع المتحقّق منها متاحين للقراءة.", "ru": "Иллюстрации недоступны: %@ Текст и проверенные фрагменты по-прежнему можно читать.", "es": "Las ilustraciones no están disponibles: %@ El texto y los fragmentos verificados siguen disponibles.", "pt": "As ilustrações não estão disponíveis: %@ O texto e os trechos verificados ainda podem ser lidos.", "ja": "図版は利用できません：%@ 本文と確認済みの該当箇所は引き続き読めます。", "ko": "그림을 표시할 수 없습니다: %@ 본문과 검증된 근거는 계속 읽을 수 있습니다.", "de": "Abbildungen sind nicht verfügbar: %@ Der Text und geprüfte Stellen bleiben lesbar."
        ],
        "请选择教材。": ["zh-Hans": "请选择教材。", "zh-Hant": "請選擇教材。", "en": "Select a textbook.", "fr": "Sélectionnez un manuel.", "ar": "اختر كتابًا.", "ru": "Выберите учебник.", "es": "Selecciona un manual.", "pt": "Selecione um livro.", "ja": "教科書を選択してください。", "ko": "교재를 선택하세요.", "de": "Wählen Sie ein Lehrbuch aus."],
        "本机有此版原文，但该章/节未找到唯一可靠标题定位。未跳转到第1页；可从教材原文入口按页码或查找正文。": ["zh-Hans": "本机有此版原文，但该章/节未找到唯一可靠标题定位。未跳转到第1页；可从教材原文入口按页码或查找正文。", "zh-Hant": "本機有此版原文，但找不到能唯一定位該章節的可靠標題。未跳至第1頁；可在教材原文中按頁碼前往或搜尋正文。", "en": "This edition is available locally, but no unique chapter or section heading was found. The reader did not jump to page 1. Open the textbook text to go to a page or search.", "fr": "Cette édition est disponible sur l’appareil, mais aucun titre unique ne permet de trouver le chapitre ou la section. La page 1 n’a pas été ouverte. Ouvrez le texte du manuel pour aller à une page ou rechercher un passage.", "ar": "هذه الطبعة متوفرة على الجهاز، لكن تعذّر تحديد عنوان فريد للفصل أو القسم. لم تُفتح الصفحة الأولى. افتح نص الكتاب للانتقال برقم الصفحة أو البحث في النص.", "ru": "Это издание есть на устройстве, но однозначный заголовок главы или раздела не найден. Переход на страницу 1 не выполнен. Откройте текст учебника для перехода по номеру страницы или поиска.", "es": "La edición está disponible en el dispositivo, pero no se encontró un encabezado único para el capítulo o la sección. No se abrió la página 1. Abre el texto del manual para ir a una página o buscar en el texto.", "pt": "Esta edição está disponível neste dispositivo, mas não foi encontrado um título único para o capítulo ou a seção. A página 1 não foi aberta. Abra o texto do livro para usar o número de página ou pesquisar.", "ja": "この版の原文は端末にありますが、章や節を一意に特定できる見出しが見つかりませんでした。1ページ目には移動していません。教科書本文を開き、ページ番号を指定するか本文を検索してください。", "ko": "이 판본의 원문은 기기에 있지만 장이나 절을 정확히 찾을 수 있는 고유한 제목이 없습니다. 1쪽으로 이동하지 않았습니다. 교재 원문을 열어 쪽 번호로 이동하거나 본문을 검색하세요.", "de": "Diese Ausgabe liegt lokal vor, aber es wurde keine eindeutige Kapitel- oder Abschnittsüberschrift gefunden. Seite 1 wurde nicht geöffnet. Öffnen Sie den Lehrbuchtext, um zu einer Seite zu gehen oder im Text zu suchen."],
        "此版教材原文未能载入：%@": ["zh-Hans": "此版教材原文未能载入：%@", "zh-Hant": "此版教材原文無法載入：%@", "en": "Could not load the text for this edition: %@", "fr": "Impossible de charger le texte de cette édition : %@", "ar": "تعذّر تحميل نص هذه الطبعة: %@", "ru": "Не удалось загрузить текст этого издания: %@", "es": "No se pudo cargar el texto de esta edición: %@", "pt": "Não foi possível carregar o texto desta edição: %@", "ja": "この版の原文を読み込めませんでした：%@", "ko": "이 판본의 원문을 불러올 수 없습니다: %@", "de": "Der Text dieser Ausgabe konnte nicht geladen werden: %@"]
    ]
}
