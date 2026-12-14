#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

UI_MODE="auto"
TARGET_USER="${SUDO_USER:-$(id -un)}"
TIMEOUT_SEC=300

usage() {
  cat <<'EOF'
Uso: ./install.sh [opciones]

Opciones:
  --ui auto|gtk|qt|pinentry   Interfaz gráfica del diálogo de PIN (default: auto).
  --user <usuario>            Usuario al que se le habilitará root-lease (default: actual).
  --timeout <segundos>        Timeout del diálogo de PIN en segundos (default: 300).
  -h, --help                  Muestra esta ayuda.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ui)
      UI_MODE="${2:-}"
      shift 2
      ;;
    --user)
      TARGET_USER="${2:-}"
      shift 2
      ;;
    --timeout)
      TIMEOUT_SEC="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Opción desconocida: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if ! id "$TARGET_USER" >/dev/null 2>&1; then
  echo "Error: el usuario '$TARGET_USER' no existe." >&2
  exit 1
fi

if [ "$TARGET_USER" = "root" ]; then
  echo "Error: ejecuta ./install.sh como tu usuario normal (o pasa --user <tu_usuario>)." >&2
  exit 1
fi

if ! [[ "$TIMEOUT_SEC" =~ ^[0-9]+$ ]] || [ "$TIMEOUT_SEC" -lt 15 ] || [ "$TIMEOUT_SEC" -gt 3600 ]; then
  echo "Error: --timeout debe ser un número entre 15 y 3600." >&2
  exit 2
fi

# Verify prerequisites
if [ "$(stat -f -c '%T' /run)" != "tmpfs" ]; then
  echo "Error: /run no es tmpfs. root-lease requiere /run en RAM." >&2
  exit 1
fi

for req in python3 systemctl systemd-run systemd-analyze; do
  if ! command -v "$req" >/dev/null 2>&1; then
    echo "Error: falta el requisito '$req'." >&2
    exit 1
  fi
done

has_gtk4_adw() {
  python3 -c 'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>/dev/null
}

has_pyqt6() {
  python3 -c 'import PyQt6.QtWidgets' 2>/dev/null
}

SELECTED_UI="$UI_MODE"
if [ "$SELECTED_UI" = "auto" ]; then
  if has_gtk4_adw; then
    SELECTED_UI="gtk"
  elif has_pyqt6; then
    SELECTED_UI="qt"
  else
    SELECTED_UI="pinentry"
  fi
fi

case "$SELECTED_UI" in
  gtk)
    if ! has_gtk4_adw; then
      echo "Error: faltan bindings Python de GTK4 + Libadwaita (python-gobject, gtk4, libadwaita)." >&2
      exit 1
    fi
    PROMPT_SRC="${SCRIPT_DIR}/sbin/root-lease-prompt"
    ;;
  qt)
    if ! has_pyqt6; then
      echo "Error: falta PyQt6 (python-pyqt6)." >&2
      exit 1
    fi
    PROMPT_SRC="${SCRIPT_DIR}/sbin/root-lease-prompt-qt"
    ;;
  pinentry)
    PROMPT_SRC=""
    echo "Aviso: usando fallback pinentry (sin diálogo GTK4/PyQt6)."
    ;;
  *)
    echo "Error: --ui inválido '$UI_MODE' (usa auto|gtk|qt|pinentry)." >&2
    exit 2
    ;;
esac

TARGET_LANG="${LANG:-C.UTF-8}"
echo "Instalando root-lease para '${TARGET_USER}' (UI: ${SELECTED_UI}, timeout: ${TIMEOUT_SEC}s)..."

sudo /bin/bash -e -s -- "$SCRIPT_DIR" "$PROMPT_SRC" "$TARGET_USER" "$TARGET_LANG" "$TIMEOUT_SEC" <<'ROOTEOF'
script_dir="$1"
prompt_src="$2"
target_user="$3"
target_lang="$4"
timeout_sec="$5"

install -d -m 0755 /usr/local/bin /usr/local/sbin
install -m 0755 -o root -g root "${script_dir}/bin/root-lease" /usr/local/bin/root-lease
install -m 0755 -o root -g root "${script_dir}/sbin/root-lease-grant" /usr/local/sbin/root-lease-grant
install -m 0755 -o root -g root "${script_dir}/sbin/root-lease-set-pin" /usr/local/sbin/root-lease-set-pin

if [ -n "$prompt_src" ]; then
  install -m 0755 -o root -g root "$prompt_src" /usr/local/sbin/root-lease-prompt
else
  rm -f /usr/local/sbin/root-lease-prompt
fi

install -d -m 0700 -o root -g root /etc/root-lease
python3 - "$target_user" "$target_lang" "$timeout_sec" <<'PYEOF'
import json, os, sys
from pathlib import Path

cfg = {
    "user": sys.argv[1],
    "lang": sys.argv[2],
    "timeout": int(sys.argv[3]),
}
p = Path("/etc/root-lease/config.json")
tmp = p.with_suffix(".tmp")
tmp.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
os.chown(tmp, 0, 0)
os.chmod(tmp, 0o600)
os.replace(tmp, p)
PYEOF

cat > /etc/tmpfiles.d/root-lease.conf <<'EOF'
d /run/root-lease 0750 root root -
d /run/root-lease-state 0700 root root -
EOF
chmod 0644 /etc/tmpfiles.d/root-lease.conf
chown root:root /etc/tmpfiles.d/root-lease.conf
systemd-tmpfiles --create /etc/tmpfiles.d/root-lease.conf

visudo_bin="$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" command -v visudo)"
tmp_sudo="/etc/sudoers.d/99-root-lease.tmp"
trap 'rm -f "$tmp_sudo"' EXIT
cat > "$tmp_sudo" <<EOF
@includedir /run/root-lease
${target_user} ALL=(root) NOPASSWD: /usr/local/sbin/root-lease-grant
EOF
chown root:root "$tmp_sudo"
chmod 0440 "$tmp_sudo"
"$visudo_bin" -cf "$tmp_sudo"
mv -f "$tmp_sudo" /etc/sudoers.d/99-root-lease
trap - EXIT
"$visudo_bin" -c

if [ ! -f /etc/root-lease/pin.hash ]; then
  echo ""
  echo "Configura tu PIN inicial de root-lease:"
  /usr/local/sbin/root-lease-set-pin
else
  echo "PIN existente conservado en /etc/root-lease/pin.hash (cámbialo con 'root-lease set-pin')."
fi
ROOTEOF

echo ""
echo "Instalación completada. Prueba con:"
echo "  root-lease 1m"
echo "  root-lease status"
echo "  root-lease off"
