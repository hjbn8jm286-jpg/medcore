# 仓库卫生（2026-11-23）

## 实测数据

| 指标 | 数值 |
|---|---|
| `.git` 打包体积（`git count-objects -vH` 的 size-pack） | **141 MiB** |
| 工作区 `Validation/` | **913 MB** |
| `Validation/` 已跟踪文件 | 5,568 个 |
| 其中 `difficulty-audit-20261122` | 4,709 个文件 / 836 MB |
| 未跟踪的验证快照 | 6 个目录 / 约 23 MB |

结论：克隆体积（141 MiB）并不夸张——JSON 压缩率高；真正占盘的是**工作区**里的审核证据。

## 现状判断

- `difficulty-audit-20261122/`、`tcm-catalog-*`、部分 `quiz-localization-*` 是**已跟踪**的
  审核证据（教材难度审计、目录核对、题库本地化核对）。它们不是构建产物，删掉会丢失审核留痕。
- 剩下的 `quiz-localization-20261122-aj..am`、`desktop-language116-*` 是**未跟踪**的重复快照，
  可安全删除，约 23 MB。
- `build/`（962 MB）与 `.build/` 已在 `.gitignore` 中，不会入库。

## 安装包移出 git（2026-11-23 已执行）

- `git rm --cached` 移除了 1.0.0 zip 与 0.2.93 tar.xz 的跟踪（文件仍留在构建机磁盘上）；
- `.gitignore` 增加 `Server/deploy/public-mac/downloads/*`；
- 新增 `scripts/check-site-artifacts.sh`：校验下载页引用的每个包都存在且与
  `releases.json` 的 sha256 一致，缺失或摘要不符即非 0 退出（已实测能拦住缺失场景）。
- 注意：历史里的旧 blob 不会因此消失，clone 体积不变；真正的瘦身需要重写历史。

## 已做的改动

1. `.gitignore` 只忽略**未跟踪**的快照前缀（`quiz-localization-*`、`desktop-language*`、`desktop-*`），
   并注释说明已跟踪的审核证据不受影响。
2. 新增 `scripts/prune-validation.sh`：默认 dry-run，只清理
   `Validation/` 下**未被 git 跟踪**且匹配已知前缀的目录；含已跟踪文件的目录会被跳过并打印原因。

```sh
sh scripts/prune-validation.sh            # 看看能删什么
sh scripts/prune-validation.sh --delete   # 确认后执行
```

## 建议（1.0 之后）

- **不要把二进制或大体积 JSON 继续提交进 git**：本次 1.0 的下载包（23 MB）沿用了既有做法，
  但应改为发布存储（对象存储 / Release 附件），git 里只保留 `releases.json` 与白名单。
- 审核证据可以留在 git（它是留痕），但要接受工作区变大；如需瘦身，
  应迁到独立仓库或对象存储，并同步更新 `docs/` 里的引用路径。
- 历史里的旧大文件不会因为 `.gitignore` 或 `git rm --cached` 变小，要真正瘦身只能重写历史——
  这是破坏性操作，需在发版后单独评估。
