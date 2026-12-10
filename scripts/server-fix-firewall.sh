#!/bin/sh
# 服务器 OS 级防火墙排查与放行（在 OrcaTerm / VNC 里以 root 执行）。
#
# 背景：腾讯云控制台的「防火墙」放行了 22/80/443，但从外网测试：
#   ICMP 可达（ping 通）
#   TCP 22/80/443 全部超时
# 典型原因是实例自身的 firewalld/iptables 未放行，或 sshd 未监听。
#
# 用法：sh fix-firewall.sh          # 只诊断并放行端口
#       sh fix-firewall.sh --check  # 只看现状，不做修改
set -eu
CHECK_ONLY=0
[ "${1:-}" = "--check" ] && CHECK_ONLY=1

echo "==> 1. 系统"
cat /etc/os-release 2>/dev/null | head -2 || true
echo "    内核: $(uname -r)"

echo "==> 2. 监听状态"
(ss -lntp 2>/dev/null || netstat -lntp 2>/dev/null) | grep -E ':(22|80|443)\b' || echo "    ⚠️ 22/80/443 均无监听"

echo "==> 3. sshd"
systemctl is-active sshd 2>/dev/null || systemctl is-active ssh 2>/dev/null || echo "    sshd 状态未知"

echo "==> 4. 防火墙状态"
if command -v firewall-cmd >/dev/null 2>&1; then
    echo "    firewalld: $(firewall-cmd --state 2>/dev/null || echo 未运行)"
    echo "    已放行端口: $(firewall-cmd --list-ports 2>/dev/null || echo 无)"
    echo "    已放行服务: $(firewall-cmd --list-services 2>/dev/null || echo 无)"
elif command -v ufw >/dev/null 2>&1; then
    ufw status 2>/dev/null | head -5 || true
else
    echo "    未安装 firewalld/ufw"
fi
echo "    iptables 规则数: $(iptables -S 2>/dev/null | wc -l | tr -d ' ')"

if [ "$CHECK_ONLY" = 1 ]; then
    echo
    echo "（--check 模式，未做修改）"
    exit 0
fi

echo "==> 5. 放行 22/80/443"
if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    for port in 22 80 443; do
        firewall-cmd --permanent --add-port=${port}/tcp >/dev/null 2>&1 || true
    done
    firewall-cmd --reload >/dev/null
    echo "    已放行: $(firewall-cmd --list-ports)"
else
    echo "    firewalld 未运行，无需放行（若仍有拦截，检查云厂商安全组与 iptables）"
fi

echo "==> 6. 复检监听"
(ss -lntp 2>/dev/null || netstat -lntp 2>/dev/null) | grep -E ':(22|80|443)\b' || echo "    仍无监听"

echo
echo "完成。回到构建机测试："
echo "  nc -vz -G 5 43.131.245.138 22"
echo "  ssh -i ~/.ssh/medcore_deploy root@43.131.245.138 'echo SSH_OK'"
