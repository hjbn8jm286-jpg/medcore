#!/usr/bin/env python3
"""Grok Bot UI 适配器 —— AppleScript/辅助功能界面自动化（非官方接口，明示）。

这不是程序化 API：通过 System Events 驱动 Grok Bot 客户端 GUI 输入并读取回复。
需要在本机授予「辅助功能」权限；界面变化可能失效。绝不当成官方自动调用，结果标注来源。

子命令：
  check          探测 Grok Bot 是否运行 + 辅助功能是否已授权（退出码 0=可用）
  send <prompt>  激活 Grok Bot、输入并发送 prompt，等待后尽力读取回复并打印
"""
import subprocess
import sys
import time
from pathlib import Path

APP = '/Applications/Grok Bot.app'

SEND_AS = '''
on run argv
  set thePrompt to item 1 of argv
  tell application "Grok Bot" to activate
  delay 1
  tell application "System Events"
    tell process "Grok Bot"
      set frontmost to true
      delay 0.5
      keystroke thePrompt
      delay 0.3
      key code 36
    end tell
  end tell
  return "sent"
end run
'''

READ_AS = '''
on run argv
  tell application "System Events"
    tell process "Grok Bot"
      try
        set theValues to value of attribute "AXValue" of every static text of window 1
        return (theValues as text)
      on error
        return ""
      end try
    end tell
  end tell
end run
'''


def grok_running():
    return subprocess.run(['pgrep', '-x', 'Grok Bot'], stdout=subprocess.DEVNULL).returncode == 0


def check():
    if not Path(APP).is_dir():
        print('Grok Bot.app 不存在')
        return 2
    if not grok_running():
        print('Grok Bot 未运行')
        return 3
    probe = subprocess.run(
        ['osascript', '-e',
         'tell application "System Events" to tell process "Grok Bot" to get name of windows'],
        capture_output=True, text=True, timeout=20)
    if probe.returncode != 0:
        print('辅助功能未授权：' + (probe.stderr.strip() or '错误码 %d' % probe.returncode))
        print('请在 系统设置 → 隐私与安全 → 辅助功能 中，为运行本脚本的宿主应用勾选授权。')
        return 4
    print('Grok Bot 运行中，辅助功能已授权')
    return 0


def send(prompt, wait=25):
    if check() != 0:
        return 4
    sent = subprocess.run(['osascript', '-e', SEND_AS, prompt],
                          capture_output=True, text=True, timeout=30)
    if sent.returncode != 0:
        print('发送失败：' + (sent.stderr.strip() or '退出码 %d' % sent.returncode))
        return 5
    print('[grok-ui] 已输入并发送；等待回复 ' + str(wait) + 's …')
    time.sleep(wait)
    read = subprocess.run(['osascript', '-e', READ_AS],
                          capture_output=True, text=True, timeout=30)
    reply = (read.stdout or '').strip()
    if not reply:
        print('[grok-ui] 已发送到 Grok Bot，但回复未能自动读取'
              '（Electron 界面未通过辅助功能暴露文本，需人工查看 Grok Bot）。')
        return 6
    print(reply)
    return 0


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv:
        print(__doc__)
        return 2
    if argv[0] == 'check':
        return check()
    if argv[0] == 'send':
        if len(argv) < 2:
            print('send 需要 prompt 参数')
            return 2
        wait = 25
        if '--wait' in argv:
            try:
                wait = int(argv[argv.index('--wait') + 1])
            except (ValueError, IndexError):
                pass
        return send(' '.join(argv[1:]))
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main())
