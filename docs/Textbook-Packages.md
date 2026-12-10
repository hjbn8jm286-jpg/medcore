# 教材包协议 v1

## 已实现的本地核心
输入是一份独立只读 SQLite 库、原始 UTF-8 manifest JSON、Ed25519 分离签名，以及调用方固定的受信发布公钥。签名覆盖原始 manifest 字节，manifest.sha256 覆盖 SQLite 全部字节。不得信任下载包自带的公钥。现尚无生产公钥、远程下载服务、用户安装界面或密钥轮换机制。

manifest 字段：packageID、textbookID（UUID）、title、contentVersion（正整数）、schemaVersion（当前 1）、questionCount、sha256。显示名称可变，题目身份为 packageID:publisherLocalID，不随教材重命名改变。发布者必须永久保留 localID，不能给另一道题复用；同教材暂只允许一个活动包，不支持同教材多版并存。

数据库 PRAGMA user_version=1，questions 为实体表，包含 id、textbook、prompt、options（JSON 字符串数组）、answer（从 0 开始）、explanation、chapter、knowledge、kind、difficulty、stem_hash。当前仅单选，难度 1–5。建议主键 id 以及 (chapter,kind,difficulty,id) 索引。正式层级暂以章/知识点字符串表达，独立层级实体后续再版本化演进。

校验项：manifest 签名、文件 SHA-256、SQLite quick_check、schema 版本、题数、重复 ID/题干哈希、基础范围约束；逐题解码选项并检查题干哈希。哈希采用兼容 Unicode 标准化与首尾空白去除，保留医学符号，不把 + 与 - 合并。仍不等于近似题查重或医学质量审查。

## 安装与恢复
1. 复制为用户目录内的唯一候选文件，安装前检查单包 4 GB 上限。
2. 校验候选文件，不写当前公共包。
3. 私人目录库 schema v3 中 installed_packages 保存活动文件指针、版本与 manifest。
4. 一笔 SQLite 事务提交新指针；失败回滚并清理候选。
5. 释放旧读取快照；后续按新指针以 mode=ro 挂载。

校验失败时原包不变。进程在目录指针提交前退出，最多遗留无引用文件；提交后指向完整已校验文件。旧包文件暂保留，不做自动删除，磁盘回收与启动孤儿扫描尚未实现。不承诺突然断电时跨文件系统的强持久化，后续需增加 fsync/恢复演练。

同 packageID 仅接受更高 contentVersion，textbookID 不可变化。与演示教材显示名称或私人分组前缀冲突时拒绝。旧演示库及其个人记录继续沿用旧命名空间，不静默改写历史身份；正式包用新身份，不自动将演示题映射为正式题。

## 检查
MedCoreChecks 覆盖首次签名安装、同包更名升级、升级后错题/备注保留、降级拒绝、签名/文件哈希拒绝、重开恢复。尚未覆盖多进程同时安装、磁盘耗尽、断电和远程下载中断。

## 章节资源增量
私人目录库 schema v4 取消 textbookID 单列唯一，改为 (textbookID, chapterID) 范围唯一。Manifest 增加可选 chapterID 与 chapterTitle，必须同时提供或同时省略。每个章节独立 packageID、文件、哈希、版本和签名；同包升级不得改变所属教材及章节身份。当前 UI 目录暂以“教材 · 章节”独立条目呈现；尚未实现教材树与远程章节目录。

本地未安装章节不创建题库文件。removePackage 删除指定章节目录项及该包历史文件，不删除私人答题/错题/备注；稳定 ID 重装可恢复关联。删除中途磁盘错误可能遗留无引用文件，需后续磁盘管理处理。

每教材至少十万道原创精品题是内容交付目标，而非空库预分配或自动生成题目数量。存储不预分配整本题库；章节按实际内容占用空间。发布目录应提供章题数、下载字节、安装字节与版本，教材总题数按不重复章范围汇总。

## 章节目录客户端（2026-11-23 已实现）
- `ChapterResource` 新增可选 `version`（目录声明的章节内容版本）。
- `ChapterPlanner.plan(catalog:installed:)` 比对本地已装版本，产出 install / upgrade / current。
- `ChapterInstaller` 下载 manifest/签名/数据库（各自有上限），校验清单 packageID 与目录一致，
  再交给 `installPackage` 做签名、哈希、题数与 schema 校验；任一步失败原包不变。
- 仍未做：服务端目录生成与发布、下载进度、断点续传、磁盘配额。
