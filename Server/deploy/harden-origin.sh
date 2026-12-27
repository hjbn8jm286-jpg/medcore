#!/bin/sh
# Non-destructive origin hardening helper. Does not change DNS or close SSH.
# Run on the API host after reviewing the current firewall and SSH config.
set -eu

echo "This helper only prints and optionally applies SSH key-only login."
echo "It does not close port 22, does not change Cloudflare, and does not restart MedCore."

if [ "${1:-}" != "--apply-ssh-key-only" ]; then
    echo "Dry run. Re-run with --apply-ssh-key-only after confirming key login works."
    echo "Recommended later steps, after api.getmedcore.com is proxied by Cloudflare:"
    echo "  1. Allow 80/443 only from Cloudflare addresses."
    echo "  2. Keep SSH on a management allowlist."
    echo "  3. Leave 8000 and 2019 closed."
    exit 0
fi

if [ ! -s "${HOME}/.ssh/authorized_keys" ] && [ ! -s /root/.ssh/authorized_keys ]; then
    echo "Refusing to disable password login: no authorized_keys found."
    exit 1
fi

install -d -m 700 /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/medcore-key-only.conf << 'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
PermitRootLogin prohibit-password
EOF
if command -v sshd >/dev/null 2>&1; then
    sshd -t
fi
echo "Wrote /etc/ssh/sshd_config.d/medcore-key-only.conf. Reload sshd only after a second key session is confirmed."
