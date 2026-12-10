#!/bin/sh
# MedCore 服务器初始化（OpenCloudOS / RHEL 系）。
#
# 在服务器上以 root 执行，或在腾讯云「OrcaTerm」里整段粘贴：
#   sh server-bootstrap.sh
#
# 做四件事：装 Docker + compose 插件、加 2GB swap（2GB 内存跑镜像构建偏紧）、
# 建部署目录与专用密钥、打印后续步骤。
set -eu

echo "==> 系统信息"
cat /etc/os-release 2>/dev/null | head -2 || true
echo "    内存: $(free -h 2>/dev/null | awk '/Mem:/{print $2}')   磁盘: $(df -h / | awk 'NR==2{print $4}') 可用"

echo "==> 安装 Docker"
if ! command -v docker >/dev/null 2>&1; then
    if command -v dnf >/dev/null 2>&1; then
        dnf install -y dnf-plugins-core >/dev/null
        dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo >/dev/null 2>&1 || true
        dnf install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
    else
        yum install -y yum-utils >/dev/null
        yum-config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo >/dev/null 2>&1 || true
        yum install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
    fi
fi
systemctl enable --now docker >/dev/null 2>&1 || true
docker --version
docker compose version

echo "==> 配置 swap（已有则跳过）"
if ! swapon --show | grep -q .; then
    fallocate -l 2G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    echo "    已启用 2GB swap"
else
    echo "    已有 swap，跳过"
fi

echo "==> 部署目录"
mkdir -p /srv/medcore
echo "    已创建 /srv/medcore"

cat <<'NEXT'

==> 下一步（按顺序）
1) 腾讯云控制台 → 轻量应用服务器 → 防火墙 → 放行：
     TCP 22（SSH，建议限制来源 IP）
     TCP 80、443（Caddy 签发证书与对外服务）
2) 把部署公钥加入服务器（任选其一）：
     a. 控制台 → SSH 密钥 → 创建密钥 → 粘贴公钥 → 绑定到实例并重启
     b. 或在本终端执行：
        mkdir -p ~/.ssh && chmod 700 ~/.ssh
        echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBxbeArEFYrE38BVtSrgCpMh/+S3IeNcof/OKTowBpWX medcore-deploy' >> ~/.ssh/authorized_keys
        chmod 600 ~/.ssh/authorized_keys
3) 回到构建机，执行部署（需要先填好 production.env）：
     ssh -i ~/.ssh/medcore_deploy root@43.131.245.138 'docker compose version'
NEXT

echo
echo "初始化完成。"
