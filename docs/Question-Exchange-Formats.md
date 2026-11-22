# 题目文件兼容范围

文件工作台支持单文件拖入、导入预览和确认写入私人库。原始文件单批最多 10 MB，最多 10,000 题。模考交卷后的“导出本卷”保留本次题序。学生版用于发卷，重建可判分题库需要教师版。

| 格式 | 当前支持范围 |
|---|---|
| JSON / JSONL | ExchangeQuestion 字段，分别为对象数组和每行一个对象，教师版包含题型、答案、解析及分类。 |
| TXT / Markdown / TeX | 可编辑的字段模板，使用教材、题干、选项、答案、解析等中文标签及独立的三个连字符分题。Markdown 使用缩进文本，TeX 使用 ctexart 与 verbatim。导入直接读取可见文字。TXT 还可通过 Word 试卷识别流程读取编号题。 |
| GIFT | 单选、带权重的多选、判断和单答案填空。导入保留正确选项集合和整题解析。部分分值、逐选项反馈和 GIFT 显示样式不进入本地模型。学生版用于阅读。 |
| PB | 使用同目录 question-bank.proto。每条记录是一个长度限定的 UTF-8 题目 JSON 字节串，字段编号为 1。其他 protobuf 模型需按其 schema 转换。 |
| Parquet | 原生读写 MedCore 单列 question_json 的 UTF8 BYTE_ARRAY 文件，按题序存储。第三方按 textbook、prompt、options、answer、explanation 等字段分列的文件通过可选 DuckDB CLI 读取。 |
| CSV / TSV | 现有五列表头的单选题。 |
| DOC / DOCX / PDF / RTF | 原有文字和试卷模板解析。输出 DOCX、PDF 或 RTF，扫描 PDF 需要 OCR。 |

PDF 快捷操作会生成临时 PDF 并在默认阅读器打开。长期保存可从导出菜单选 PDF。知识点页面预览当前知识点，试题详情预览当前题，模考试卷只在交卷后开放导出。
