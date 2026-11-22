# Phase 0 · 工程地基

## 本轮验收范围
- 原生 SwiftUI/AppKit 应用入口，与 Foundation/SQLite/CryptoKit 共享核心分开编译。
- MedCoreCore 不引用 macOS UI；声明 iOS 17 平台，尚未进行 iPad 构建验证。
- MedCoreChecks 独立命令行检查入口，不启动图形界面、不依赖 Swift Testing。
- 每个公共演示教材一个 SQLite 文件；运行查询以 mode=ro 挂载。私人数据库独立保存个人记录。
- SQLite 私人库使用 WAL；Store actor 串行访问；连接随对象生命周期释放。
- 私人数据库 PRAGMA user_version + schema_history，迁移事务失败回滚，拒绝未来版本。
- 原型整数题号迁移为教材命名空间与本地题号组合，避免不同教材相同题号覆盖私人记录。
- 旧版未知题号保留为 legacy-unresolved 引用，不静默删除；旧 medcore.sqlite 保留备份。
- 参数验证、游标分页、题目范围索引、答题时间线索引、待同步索引。

## 工程结构
Sources/MedCore：macOS 应用及平台交互。
Sources/MedCoreCore：领域模型、存储边界、SQLite 实现、迁移。
Sources/CSQLite：系统 SQLite 桥接。
Sources/MedCoreChecks：隔离、迁移与持久化检查。

## 可重复验证
swift build --scratch-path /private/tmp/medcore-verified
swift run --scratch-path /private/tmp/medcore-verified MedCoreChecks

检查覆盖：教材文件隔离；错题记录；备注含引号保存并重开恢复；同本地题号不同教材身份区分；旧整数题号数据迁移；重复打开迁移幂等；未来 schema 拒绝。

## 必须保留的边界
这轮是原型地基加固，不是所有生产表结构冻结。正式下载包接入前：
1. 用 PackageManifest 的不可变 packageID/textbookID 替代当前演示包由教材名称派生的命名空间，显示名称不参与永久身份；本地题号必须是发布者稳定 ID，包重建不可重新编号。
2. 完成包 schema 版本、签名、校验和、原子更新和包内 ID 对照迁移；现仅私人库具备版本迁移。
3. 现有 v0 outbox 历史 JSON 原样保留；真正上传前需要版本化事件转换。备注等操作尚未加入发件箱。
4. 私人题目表目前保留原型字段；多选、判断、材料题、试卷蓝图、考试快照及焦点日志需在各功能实现时通过后续迁移新增，不提前承诺完整实现。
5. 尚未提供 Xcode app target、签名发布、性能压测或真实内容服务。

后续迭代必须新增版本迁移，不直接修改已发布迁移；先通过迁移与隔离检查，再扩展功能。

## 数据交换增量
私人库 schema v2 新增 private_questions，按教材+精确题干哈希去重，导入全批校验后事务提交。公共包不接收私人导入。
支持导入 UTF-8 JSON/CSV/TSV；支持导出 JSON/CSV/TSV/TXT。CSV/TSV 字段使用标准双引号转义，支持字段内换行、引号和分隔符。导入上限每批 10 MB/10000 题；输出上限 10000 题，超限会明确失败，不截断静默丢题。
教师版保留答案解析；学生版 CSV/TSV/TXT 清空答案解析，不能用于无损重导。JSON 仅提供教师版完整题目交换。此处是题目交换，不含全部备注、记录和账号数据，不能当作完整私人备份。
系统直接打印支持当前教材/错题范围及学生/教师版本；可在 macOS 打印面板选择系统 PDF 输出。打印页面尚未完成视觉验收。
尚未支持 DOCX/XLSX/PDF 内容导入、OCR、压缩包及流式大文件导入。
