import Foundation

enum ImportInterfaceTranslations {
 static let entries:[String:[String:String]] = {
 let codes=["en","fr","ar","ru","es","pt","ja","ko","de"]
 let rows:[String:[String]] = [
 "文件工作台":["File workspace","Espace de fichiers","مساحة الملفات","Работа с файлами","Espacio de archivos","Área de arquivos","ファイル作業スペース","파일 작업 공간","Datei-Arbeitsbereich"],
 "导入题目":["Import questions","Importer des questions","استيراد الأسئلة","Импорт вопросов","Importar preguntas","Importar questões","問題を読み込む","문제 가져오기","Fragen importieren"],
 "导出与编辑":["Export and edit","Exporter et modifier","تصدير وتحرير","Экспорт и редактирование","Exportar y editar","Exportar e editar","書き出しと編集","내보내기 및 편집","Exportieren und bearbeiten"],
 "打印与共享":["Print and share","Imprimer et partager","طباعة ومشاركة","Печать и общий доступ","Imprimir y compartir","Imprimir e compartilhar","印刷と共有","인쇄 및 공유","Drucken und teilen"],
 "正在处理，请稍候…":["Processing…","Traitement en cours…","جارٍ المعالجة…","Обработка…","Procesando…","Processando…","処理中…","처리 중…","Wird verarbeitet…"],
 "操作未完成":["Operation not completed","Opération non terminée","لم تكتمل العملية","Операция не завершена","Operación no completada","Operação não concluída","操作を完了できませんでした","작업을 완료하지 못했습니다","Vorgang nicht abgeschlossen"],
 "原始诊断：%@":["Original diagnostic: %@","Diagnostic d’origine : %@","التشخيص الأصلي: %@","Исходная диагностика: %@","Diagnóstico original: %@","Diagnóstico original: %@","元の診断情報：%@","원본 진단: %@","Originaldiagnose: %@"],
 "请检查文件格式与内容后重试。原文件和已有题目保持不变。":["Check the file format and content, then retry. Original files and existing questions are unchanged.","Vérifiez le format et le contenu, puis réessayez. Les fichiers originaux et les questions existantes sont inchangés.","تحقق من تنسيق الملف ومحتواه ثم أعد المحاولة. لم تتغير الملفات الأصلية والأسئلة الموجودة.","Проверьте формат и содержимое файла и повторите попытку. Исходные файлы и существующие вопросы не изменены.","Comprueba el formato y el contenido y vuelve a intentarlo. Los archivos originales y las preguntas existentes no cambian.","Verifique o formato e o conteúdo e tente novamente. Os arquivos originais e as questões existentes não foram alterados.","形式と内容を確認して再試行してください。元のファイルと既存の問題は変更されません。","파일 형식과 내용을 확인한 후 다시 시도하세요. 원본 파일과 기존 문제는 변경되지 않습니다.","Prüfen Sie Format und Inhalt und versuchen Sie es erneut. Originaldateien und vorhandene Fragen bleiben unverändert."],
 "预览导入":["Preview import","Aperçu de l’importation","معاينة الاستيراد","Предпросмотр импорта","Vista previa de importación","Prévia da importação","読み込みプレビュー","가져오기 미리보기","Importvorschau"],
 "确认导入":["Confirm import","Confirmer l’importation","تأكيد الاستيراد","Подтвердить импорт","Confirmar importación","Confirmar importação","読み込みを確定","가져오기 확인","Import bestätigen"],
 "批量选择文件或图片…":["Choose files or images…","Choisir des fichiers ou images…","اختيار ملفات أو صور…","Выбрать файлы или изображения…","Elegir archivos o imágenes…","Escolher arquivos ou imagens…","ファイルや画像を選択…","파일 또는 이미지 선택…","Dateien oder Bilder auswählen…"],
 "文件校验结果（%lld）":["File validation (%lld)","Validation des fichiers (%lld)","التحقق من الملفات (%lld)","Проверка файлов (%lld)","Validación de archivos (%lld)","Validação de arquivos (%lld)","ファイル検証結果（%lld）","파일 검증 결과 (%lld)","Dateiprüfung (%lld)"],
 "待处理 %lld 份":["%lld files pending","%lld fichiers en attente","%lld ملفات قيد الانتظار","Ожидают обработки: %lld","%lld archivos pendientes","%lld arquivos pendentes","未処理 %lld 件","대기 중인 파일 %lld개","%lld Dateien ausstehend"],
 "待导入 %lld 题":["%lld questions to import","%lld questions à importer","%lld أسئلة للاستيراد","Вопросов для импорта: %lld","%lld preguntas para importar","%lld questões para importar","読み込み待ち %lld 問","가져올 문제 %lld개","%lld Fragen zum Importieren"],
 "导入 %lld 题，跳过 %lld 道重复题。":["Imported %lld questions; skipped %lld duplicates.","%lld questions importées ; %lld doublons ignorés.","تم استيراد %lld سؤالاً وتجاوز %lld مكرراً.","Импортировано %lld вопросов; пропущено %lld повторов.","Se importaron %lld preguntas y se omitieron %lld duplicadas.","%lld questões importadas; %lld duplicadas ignoradas.","%lld 問を読み込み、重複 %lld 問を除外しました。","문제 %lld개를 가져오고 중복 %lld개를 건너뛰었습니다.","%lld Fragen importiert; %lld Duplikate übersprungen."],
 "查看已有题目":["View existing questions","Voir les questions existantes","عرض الأسئلة الموجودة","Показать существующие вопросы","Ver preguntas existentes","Ver questões existentes","既存の問題を表示","기존 문제 보기","Vorhandene Fragen ansehen"],
 "查看刚导入的题":["View imported questions","Voir les questions importées","عرض الأسئلة المستوردة","Показать импортированные вопросы","Ver preguntas importadas","Ver questões importadas","読み込んだ問題を表示","가져온 문제 보기","Importierte Fragen ansehen"],
 "校正文档内容":["Review document content","Vérifier le contenu du document","مراجعة محتوى المستند","Проверить содержимое документа","Revisar el contenido del documento","Revisar o conteúdo do documento","文書の内容を確認","문서 내용 검토","Dokumentinhalt prüfen"],
 "一键加入私人题库":["Add to private question bank","Ajouter à la banque privée","إضافة إلى بنك الأسئلة الخاص","Добавить в личный банк вопросов","Añadir al banco privado","Adicionar ao banco privado","個人問題集に追加","개인 문제 은행에 추가","Zur privaten Fragensammlung hinzufügen"],
 "加入本批预览":["Add to batch preview","Ajouter à l’aperçu du lot","إضافة إلى معاينة الدفعة","Добавить в предпросмотр пакета","Añadir a la vista previa del lote","Adicionar à prévia do lote","今回のプレビューに追加","일괄 미리보기에 추가","Zur Stapelvorschau hinzufügen"],
 "请先复制题目文字或图片。":["Copy question text or an image first.","Copiez d’abord le texte ou une image de la question.","انسخ نص السؤال أو صورة أولاً.","Сначала скопируйте текст вопроса или изображение.","Copia primero el texto o una imagen de la pregunta.","Copie primeiro o texto ou uma imagem da questão.","先に問題のテキストまたは画像をコピーしてください。","먼저 문제 텍스트나 이미지를 복사하세요.","Kopieren Sie zuerst den Fragetext oder ein Bild."],
 "难度 %lld":["Difficulty %lld","Difficulté %lld","الصعوبة %lld","Сложность %lld","Dificultad %lld","Dificuldade %lld","難易度 %lld","난이도 %lld","Schwierigkeit %lld"]
 ]
 return rows.mapValues { values in Dictionary(uniqueKeysWithValues:zip(codes,values)) }.reduce(into:[:]) { result,pair in
  var values=pair.value;values["zh-Hans"]=pair.key;values["zh-Hant"]=pair.key.applyingTransform(StringTransform("Hans-Hant"),reverse:false) ?? pair.key;result[pair.key]=values
 }
 }()
}
enum ImportDiagnosticPresentation {
 static func message(_ raw:String,language:String)->String {
  InterfaceLanguage.text("操作未完成",language)+"\n"+InterfaceLanguage.format("原始诊断：%@",language,raw)
 }
}
#if os(macOS)
func checkImportDiagnosticPresentation() throws {
 let raw="Synthetic service detail E42 — 数据未改"
 for code in InterfaceLanguage.codes {
  let value=ImportDiagnosticPresentation.message(raw,language:code)
  guard (value.hasSuffix(raw) || value.hasSuffix(raw+"\u{2069}")),value.components(separatedBy:raw).count==2 else {throw OriginalTextError.invalid("Diagnostic details changed: \(code)")}
 }
 print("Import diagnostics: original details preserved in all 11 wrappers; no file/service operation")
}
#endif
