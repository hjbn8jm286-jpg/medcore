import Foundation

enum ShortcutInterfaceTranslations {
    static let entries: [String:[String:String]] = [
        "自定义快捷键|自訂快速鍵|Customize Shortcuts|Personnaliser les raccourcis|تخصيص الاختصارات|Настройка сочетаний клавиш|Personalizar atajos|Personalizar atalhos|ショートカットをカスタマイズ|단축키 사용자화|Kurzbefehle anpassen",
        "点选组合后按新快捷键。Esc 取消录入。|點選組合後按下新的快速鍵。按 Esc 取消錄入。|Select a shortcut, then press a new key combination. Press Esc to cancel.|Sélectionnez un raccourci, puis appuyez sur la nouvelle combinaison. Appuyez sur Échap pour annuler.|اختر اختصارًا ثم اضغط مجموعة المفاتيح الجديدة. اضغط Esc للإلغاء.|Выберите сочетание, затем нажмите новые клавиши. Нажмите Esc для отмены.|Selecciona un atajo y pulsa la nueva combinación. Pulsa Esc para cancelar.|Selecione um atalho e pressione a nova combinação. Pressione Esc para cancelar.|ショートカットを選び、新しいキーの組み合わせを押してください。Esc キーでキャンセルします。|단축키를 선택한 뒤 새 키 조합을 누르세요. 취소하려면 Esc를 누르세요.|Wähle einen Kurzbefehl aus und drücke eine neue Tastenkombination. Mit Esc brichst du ab.",
        "请按快捷键…|請按下快速鍵…|Press a shortcut…|Appuyez sur un raccourci…|اضغط اختصارًا…|Нажмите сочетание клавиш…|Pulsa un atajo…|Pressione um atalho…|キーの組み合わせを入力…|단축키를 누르세요…|Tastenkombination drücken…",
        "此组合已用于「%@」|此組合已用於「%@」|This shortcut is already assigned to “%@”.|Ce raccourci est déjà attribué à « %@ ».|هذا الاختصار مخصص بالفعل لـ«%@».|Это сочетание уже назначено команде «%@».|Este atajo ya está asignado a «%@».|Este atalho já está atribuído a “%@”.|このショートカットは「%@」に割り当てられています。|이 단축키는 이미 ‘%@’에 지정되어 있습니다.|Dieser Kurzbefehl ist bereits „%@“ zugewiesen.",
        "%@：%@|%@：%@|%@: %@|%@ : %@|%@: %@|%@: %@|%@: %@|%@: %@|%@：%@|%@: %@|%@: %@",
        "恢复默认|還原預設值|Restore Defaults|Rétablir les valeurs par défaut|استعادة الإعدادات الافتراضية|Восстановить по умолчанию|Restaurar valores predeterminados|Restaurar padrões|デフォルトに戻す|기본값 복원|Standardeinstellungen wiederherstellen",
        "完成|完成|Done|Terminé|تم|Готово|Listo|Concluído|完了|완료|Fertig",
        "刷新当前页面|重新整理目前頁面|Refresh Current Page|Actualiser la page active|تحديث الصفحة الحالية|Обновить текущую страницу|Actualizar página actual|Atualizar página atual|現在のページを再読み込み|현재 페이지 새로 고침|Aktuelle Seite neu laden",
        "后退|返回|Back|Précédent|رجوع|Назад|Atrás|Voltar|戻る|뒤로|Zurück",
        "前进|前進|Forward|Suivant|إلى الأمام|Вперёд|Adelante|Avançar|進む|앞으로|Vorwärts",
        "编辑外部文档|編輯外部文件|Edit External Document|Modifier le document externe|تحرير مستند خارجي|Редактировать внешний документ|Editar documento externo|Editar documento externo|外部書類を編集|외부 문서 편집|Externes Dokument bearbeiten",
        "收藏题目|收藏題目|Favorite Question|Ajouter la question aux favoris|إضافة السؤال إلى المفضلة|Добавить вопрос в избранное|Añadir pregunta a favoritos|Adicionar questão aos favoritos|問題をお気に入りに追加|문제를 즐겨찾기에 추가|Frage zu Favoriten hinzufügen",
        "保存知识点|儲存知識點|Save Key Concept|Enregistrer la notion clé|حفظ المفهوم الأساسي|Сохранить ключевое понятие|Guardar concepto clave|Salvar conceito-chave|重要ポイントを保存|핵심 개념 저장|Schlüsselbegriff speichern"
    ].reduce(into: [:]) { result, row in
        let labels = row.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let locales = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
        precondition(labels.count == locales.count)
        result[labels[0]] = Dictionary(uniqueKeysWithValues: zip(locales, labels))
    }
    static func text(_ key: String, _ language: String) -> String {
        entries[key]?[language] ?? InterfaceLanguage.text(key, language)
    }
    static func format(_ key: String, _ language: String, _ arguments: CVarArg...) -> String {
        String(format: text(key, language), locale: Locale(identifier: language), arguments: arguments)
    }
}
