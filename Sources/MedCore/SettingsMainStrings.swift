import Foundation

enum SettingsMainStrings {
    static let entries: [String: [String: String]] = {
        let columns = ["zh-Hans", "zh-Hant", "en", "fr", "ar", "ru", "es", "pt", "ja", "ko", "de"]
        let rows = """
        输入字号|輸入文字大小|Text entry size|Taille du texte saisi|حجم خط الإدخال|Размер шрифта при вводе|Tamaño del texto de entrada|Tamanho do texto digitado|入力文字サイズ|입력 글자 크기|Schriftgröße bei der Eingabe
        查询可用模型|查詢可用模型|Find available models|Rechercher les modèles disponibles|البحث عن النماذج المتاحة|Найти доступные модели|Buscar modelos disponibles|Buscar modelos disponíveis|利用可能なモデルを取得|사용 가능한 모델 조회|Verfügbare Modelle abrufen
        请填写个人 API Key。|請輸入個人 API 金鑰。|Enter your personal API key.|Saisissez votre clé API personnelle.|أدخل مفتاح API الشخصي.|Введите личный ключ API.|Introduce tu clave de API personal.|Insira sua chave de API pessoal.|個人用の API キーを入力してください。|개인 API 키를 입력하세요.|Geben Sie Ihren persönlichen API-Schlüssel ein.
        模型列表请求返回 HTTP %@。请检查地址与密钥，或手动填写模型 ID。|模型清單要求傳回 HTTP %@。請檢查網址與金鑰，或手動輸入模型 ID。|The model list request returned HTTP %@. Check the address and key, or enter the model ID manually.|La requête de liste des modèles a renvoyé HTTP %@. Vérifiez l’adresse et la clé, ou saisissez l’identifiant du modèle manuellement.|أعاد طلب قائمة النماذج HTTP %@. تحقّق من العنوان والمفتاح، أو أدخل معرّف النموذج يدويًا.|Запрос списка моделей вернул HTTP %@. Проверьте адрес и ключ или введите идентификатор модели вручную.|La solicitud de modelos devolvió HTTP %@. Comprueba la dirección y la clave o introduce el ID del modelo manualmente.|A solicitação da lista de modelos retornou HTTP %@. Verifique o endereço e a chave ou digite o ID do modelo manualmente.|モデル一覧の取得時に HTTP %@ が返されました。アドレスとキーを確認するか、モデル ID を手入力してください。|모델 목록 요청에서 HTTP %@ 응답을 받았습니다. 주소와 키를 확인하거나 모델 ID를 직접 입력하세요.|Die Modellabfrage ergab HTTP %@. Prüfen Sie Adresse und Schlüssel oder geben Sie die Modell-ID manuell ein.
        服务商未返回模型，可手动填写模型 ID。|服務商未傳回模型，可手動輸入模型 ID。|The provider returned no models. You can enter the model ID manually.|Le fournisseur n’a renvoyé aucun modèle. Vous pouvez saisir son identifiant manuellement.|لم يُرجع المزوّد أي نماذج. يمكنك إدخال معرّف النموذج يدويًا.|Поставщик не вернул список моделей. Идентификатор модели можно ввести вручную.|El proveedor no devolvió ningún modelo. Puedes introducir el ID del modelo manualmente.|O provedor não retornou nenhum modelo. Você pode digitar o ID do modelo manualmente.|プロバイダからモデルが返されませんでした。モデル ID を手入力できます。|제공업체에서 모델을 반환하지 않았습니다. 모델 ID를 직접 입력할 수 있습니다.|Der Anbieter hat keine Modelle zurückgegeben. Sie können die Modell-ID manuell eingeben.
        模型配置已保存|模型設定已儲存|Model configuration saved|Configuration du modèle enregistrée|تم حفظ إعدادات النموذج|Настройки модели сохранены|Configuración del modelo guardada|Configuração do modelo salva|モデル設定を保存しました|모델 설정 저장됨|Modellkonfiguration gespeichert
        教材 API 连接成功 · %@ 个章节包|教材 API 連線成功 · %@ 個章節套件|Textbook API connected · %@ chapter packages|API des manuels connectée · %@ packs de chapitres|تم الاتصال بواجهة الكتب · %@ من حزم الفصول|API учебников доступен · пакеты глав: %@|Conexión con la API de manuales correcta · %@ paquetes de capítulos|Conexão com a API de livros didáticos bem-sucedida · %@ pacotes de capítulos|教材 API に接続しました · 章パッケージ %@ 件|교재 API 연결 성공 · 장 패키지 %@개|Lehrbuch-API erreichbar · %@ Kapitelpakete
        默认服务器为 https://api.getmedcore.com，可在此改为你的 HTTPS 地址。未登录时使用本机数据库。|預設伺服器為 https://api.getmedcore.com，可在此改為你的 HTTPS 位址。未登入時使用本機資料庫。|The default server is https://api.getmedcore.com. You can enter your own HTTPS address here. When signed out, MedCore uses the local database.|Le serveur par défaut est https://api.getmedcore.com. Vous pouvez saisir votre propre adresse HTTPS. Sans connexion à un compte, MedCore utilise la base de données locale.|الخادم الافتراضي هو https://api.getmedcore.com. يمكنك إدخال عنوان HTTPS الخاص بك هنا. عند عدم تسجيل الدخول، يستخدم MedCore قاعدة البيانات المحلية.|Сервер по умолчанию: https://api.getmedcore.com. Здесь можно указать свой HTTPS-адрес. Без входа в аккаунт MedCore использует локальную базу данных.|El servidor predeterminado es https://api.getmedcore.com. Puedes indicar aquí tu propia dirección HTTPS. Sin iniciar sesión, MedCore usa la base de datos local.|O servidor padrão é https://api.getmedcore.com. Você pode inserir seu próprio endereço HTTPS aqui. Sem fazer login, o MedCore usa o banco de dados local.|既定のサーバーは https://api.getmedcore.com です。ここで独自の HTTPS アドレスを指定できます。未ログイン時はローカルデータベースを使います。|기본 서버는 https://api.getmedcore.com입니다. 여기에 원하는 HTTPS 주소를 입력할 수 있습니다. 로그인하지 않으면 MedCore는 로컬 데이터베이스를 사용합니다.|Der Standardserver ist https://api.getmedcore.com. Hier können Sie eine eigene HTTPS-Adresse eintragen. Ohne Anmeldung verwendet MedCore die lokale Datenbank.
        重试|再試一次|Try again|Réessayer|إعادة المحاولة|Повторить|Reintentar|Tentar novamente|再試行|다시 시도|Erneut versuchen
        请填写 HTTPS 接口地址和模型 ID，密钥单独填写。|請輸入 HTTPS 介面網址和模型 ID，並另行輸入金鑰。|Enter an HTTPS endpoint and model ID. Enter the key separately.|Saisissez une adresse HTTPS et l’identifiant du modèle. Saisissez la clé séparément.|أدخل عنوان HTTPS ومعرّف النموذج. أدخل المفتاح بشكل منفصل.|Укажите адрес HTTPS и идентификатор модели. Ключ вводится отдельно.|Introduce una dirección HTTPS y el ID del modelo. Introduce la clave por separado.|Insira um endereço HTTPS e o ID do modelo. Informe a chave separadamente.|HTTPS 接続先とモデル ID を入力してください。キーは別欄に入力します。|HTTPS 주소와 모델 ID를 입력하세요. 키는 별도로 입력하세요.|Geben Sie einen HTTPS-Endpunkt und die Modell-ID ein. Geben Sie den Schlüssel separat ein.
        接口地址无效。|介面網址無效。|The endpoint address is invalid.|L’adresse de l’API est invalide.|عنوان الواجهة غير صالح.|Недопустимый адрес API.|La dirección de la API no es válida.|O endereço da API é inválido.|接続先のアドレスが無効です。|API 주소가 올바르지 않습니다.|Die API-Adresse ist ungültig.
        请在设置中保存个人模型的 API Key。|請在設定中儲存個人模型的 API 金鑰。|Save your personal model’s API key in Settings.|Enregistrez la clé API de votre modèle personnel dans les réglages.|احفظ مفتاح API لنموذجك الشخصي في الإعدادات.|Сохраните ключ API своей модели в настройках.|Guarda la clave de API de tu modelo personal en Ajustes.|Salve a chave de API do seu modelo pessoal nos Ajustes.|設定で個人モデルの API キーを保存してください。|설정에서 개인 모델의 API 키를 저장하세요.|Speichern Sie den API-Schlüssel Ihres Modells in den Einstellungen.
        个人模型返回 HTTP %@，请检查地址、密钥和模型 ID。|個人模型傳回 HTTP %@，請檢查網址、金鑰和模型 ID。|Your model returned HTTP %@. Check the address, key, and model ID.|Votre modèle a renvoyé HTTP %@. Vérifiez l’adresse, la clé et l’identifiant du modèle.|أعاد نموذجك HTTP %@. تحقّق من العنوان والمفتاح ومعرّف النموذج.|Ваша модель вернула HTTP %@. Проверьте адрес, ключ и идентификатор модели.|Tu modelo devolvió HTTP %@. Comprueba la dirección, la clave y el ID del modelo.|Seu modelo retornou HTTP %@. Verifique o endereço, a chave e o ID do modelo.|個人モデルから HTTP %@ が返されました。アドレス、キー、モデル ID を確認してください。|개인 모델이 HTTP %@ 응답을 반환했습니다. 주소, 키, 모델 ID를 확인하세요.|Ihr Modell hat HTTP %@ zurückgegeben. Prüfen Sie Adresse, Schlüssel und Modell-ID.
        """
        return Dictionary(uniqueKeysWithValues: rows.split(separator: "\n").map { line in
            let values = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            precondition(values.count == columns.count)
            return (values[0], Dictionary(uniqueKeysWithValues: zip(columns, values)))
        })
    }()
}

#if os(macOS)
@MainActor func checkSettingsLanguage() throws {
    let required = [
        "设置", "学习偏好", "全智能模式", "语言与外观", "账号与同步", "通知与权限", "关于 MedCore",
        "输入字号", "自定义快捷键", "个人模型", "思考模式", "网络连接", "服务器地址", "iCloud Drive · 私人题库",
        "应用图标 · 12 款", "每日复习提醒", "检查版本更新"
    ]
    let diagnostic = "provider diagnostic: HTTP 502"
    for language in InterfaceLanguage.codes {
        let missing = "__medcore_missing_settings_translation__"
        let resource = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
        for key in required {
            let value = InterfaceLanguage.text(key, language)
            let packaged = resource?.localizedString(forKey: key, value: missing, table: nil)
            guard !value.isEmpty, language == "zh-Hans" || (packaged != missing && packaged == value) else {
                throw OriginalTextError.invalid("Settings key missing: \(language) \(key)")
            }
        }
        let result = CloudInterfaceMessage.formatted("教材 API 连接成功 · %@ 个章节包", ["12"]).rendered(language)
        let personalModelError = PersonalAISettings.present("个人模型返回 HTTP 429，请检查地址、密钥和模型 ID。").rendered(language)
        guard result.contains("12"), !result.contains("%@"), personalModelError.contains("429"), !personalModelError.contains("%@"),
              CloudInterfaceMessage.diagnostic(diagnostic).rendered(language).hasSuffix(diagnostic) else {
            throw OriginalTextError.invalid("Settings runtime localisation failed: \(language)")
        }
    }
    print("Settings localisation: six sections, representative controls and dynamic messages in all 11 languages")
}
#endif
