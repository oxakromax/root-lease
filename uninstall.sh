#!/usr/bin/env bash
set -euo pipefail

echo "Desinstalando root-lease..."

sudo /bin/bash -e <<'ROOTEOF'
systemctl stop root-lease-expire.timer root-lease-expire.service 2>/dev/null || true
systemctl reset-failed root-lease-expire.timer root-lease-expire.service 2>/dev/null || true

rm -rf /run/root-lease /run/root-lease-state
rm -f /etc/sudoers.d/99-root-lease
rm -f /etc/tmpfiles.d/root-lease.conf
rm -rf /etc/root-lease
rm -f /usr/local/sbin/root-lease-grant
rm -f /usr/local/sbin/root-lease-set-pin
rm -f /usr/local/sbin/root-lease-link-phone
rm -f /usr/local/sbin/root-lease-prompt
rm -f /usr/local/bin/root-lease

visudo_bin="$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" command -v visudo)"
"$visudo_bin" -c
ROOTEOF

echo "root-lease desinstalado por completo."
