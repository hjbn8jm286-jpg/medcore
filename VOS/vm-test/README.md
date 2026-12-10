# VOS 虚拟机运行测试

## 已准备好的状态（2026-11-24 15:54）

| 项 | 状态 |
|---|---|
| VOS 部署 | ✅ 5 台 VM 全部部署（每台 72 个模块，`~/vos/`） |
| 启动器 | ✅ 每台有 `~/.local/bin/vos` |
| 统一状态 | ✅ 5/5 读到 `nodes: 7/7`、`deepseek: True`、`backup: 1233` |
| 租约保护 | ✅ 5 台受保护至 **10:10 UTC**（防空闲释放） |
| 冒烟测试 | ✅ 5 pass / 0 fail |

## 怎么跑

```sh
sh VOS/vm-test/run.sh              # 全部 5 台
sh VOS/vm-test/run.sh arch         # 指定一台
```

断言：UI 渲染（`VOS 6.0` 标题）+ 统一状态（`nodes.total == 7`）。

## 手动试

```sh
# 单次渲染（不需要 TTY）
ssh ubuntu 'export PATH=$HOME/.local/bin:$PATH; vos --once'

# 状态 JSON
ssh ubuntu 'export PATH=$HOME/.local/bin:$PATH; vos status'

# 交互模式（需要 TTY）
ssh -t ubuntu 'export PATH=$HOME/.local/bin:$PATH; vos'
```

## 交互模式按键

| 键 | 作用 |
|---|---|
| `:` | 进入命令模式（输入后回车） |
| `status` / `cycle` / `backup` / `verify` / `monitor` | 路由到对应模块 |
| `r` | 刷新 |
| `q` | 退出 |

## 已知边界

1. **交互模式需要 TTY**——`ssh -t` 或本地终端；`ssh` 不带 `-t` 会回退到单次渲染。
2. **数据来自推送**——Mac 每 60 秒 `vos push-status` 到各 VM 的 `/tmp/vos-status.json`；VM 自己连不到 Mac（Mac 未开 SSH）。
3. **Web 模式只在 Mac 上**——`vos web --port 8801` 是 launchd 常驻，VM 上未启动 web。
4. **macos-vm 用的是 macOS 自带 Python 3.9**——TUI 正常，但缺一些新语法支持。

## 测试完记得

```sh
# 释放租约，让 standby 恢复空闲释放
for n in ubuntu fedora opensuse arch macos-vm; do
  python3 Veltrix-Bridge/lease.py release --node $n
done
```
