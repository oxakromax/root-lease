#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

UI_MODE="auto"
TARGET_USER="${SUDO_USER:-$(id -un)}"
TIMEOUT_SEC=300
INSTALL_DEPS=1

usage() {
  cat <<'EOF'
Uso: ./install.sh [opciones]

Opciones:
  --ui auto|gtk|qt|pinentry   Interfaz gráfica del diálogo de PIN (default: auto).
  --user <usuario>            Usuario al que se le habilitará root-lease (default: actual).
  --timeout <segundos>        Timeout del diálogo de PIN en segundos (default: 300).
  --no-deps                   No instalar dependencias automáticamente.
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
    --no-deps)
      INSTALL_DEPS=0
      shift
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

case "$UI_MODE" in
  auto|gtk|qt|pinentry) ;;
  *)
    echo "Error: --ui inválido '$UI_MODE' (usa auto|gtk|qt|pinentry)." >&2
    exit 2
    ;;
esac

# Verify core OS requirements (Linux + systemd + tmpfs /run)
if [ "$(stat -f -c '%T' /run)" != "tmpfs" ]; then
  echo "Error: /run no es tmpfs. root-lease requiere /run en RAM." >&2
  exit 1
fi

for req in systemctl systemd-run systemd-analyze; do
  if ! command -v "$req" >/dev/null 2>&1; then
    echo "Error: falta '$req' (root-lease requiere systemd)." >&2
    exit 1
  fi
done

detect_pkg_mgr() {
  if command -v pacman >/dev/null 2>&1; then
    echo "pacman"
  elif command -v apt-get >/dev/null 2>&1; then
    echo "apt"
  elif command -v dnf >/dev/null 2>&1; then
    echo "dnf"
  elif command -v zypper >/dev/null 2>&1; then
    echo "zypper"
  else
    echo "unknown"
  fi
}

install_pkgs() {
  local mgr="$1"
  shift
  [ "$#" -eq 0 ] && return 0

  echo "Instalando dependencias con ${mgr}: $*"
  case "$mgr" in
    pacman)
      sudo pacman -S --needed --noconfirm "$@"
      ;;
    apt)
      sudo apt-get update -qq
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
      ;;
    dnf)
      sudo dnf install -y "$@"
      ;;
    zypper)
      sudo zypper --non-interactive install "$@"
      ;;
    *)
      echo "No se reconoció el gestor de paquetes; instala manualmente: $*" >&2
      return 1
      ;;
  esac
}

has_gtk4_adw() {
  command -v python3 >/dev/null 2>&1 && \
    python3 -c 'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>/dev/null
}

has_pyqt6() {
  command -v python3 >/dev/null 2>&1 && \
    python3 -c 'import PyQt6.QtWidgets' 2>/dev/null
}

has_pinentry() {
  for b in pinentry-qt pinentry-gnome3 pinentry-gtk-2 pinentry-gtk pinentry; do
    command -v "$b" >/dev/null 2>&1 && return 0
  done
  return 1
}

resolve_dependencies() {
  local mgr
  mgr="$(detect_pkg_mgr)"
  local pkgs=()

  if ! command -v python3 >/dev/null 2>&1; then
    case "$mgr" in
      pacman) pkgs+=(python) ;;
      apt|dnf|zypper) pkgs+=(python3) ;;
    esac
  fi

  if ! command -v notify-send >/dev/null 2>&1; then
    case "$mgr" in
      pacman|dnf) pkgs+=(libnotify) ;;
      apt) pkgs+=(libnotify-bin) ;;
      zypper) pkgs+=(libnotify-tools) ;;
    esac
  fi

  local need_ui=""
  case "$UI_MODE" in
    auto)
      if ! has_gtk4_adw && ! has_pyqt6; then
        need_ui="gtk"
      fi
      ;;
    gtk)
      has_gtk4_adw || need_ui="gtk"
      ;;
    qt)
      has_pyqt6 || need_ui="qt"
      ;;
    pinentry)
      has_pinentry || need_ui="pinentry"
      ;;
  esac

  case "$need_ui" in
    gtk)
      case "$mgr" in
        pacman) pkgs+=(python-gobject gtk4 libadwaita) ;;
        apt) pkgs+=(python3-gi gir1.2-gtk-4.0 gir1.2-adw-1) ;;
        dnf) pkgs+=(python3-gobject gtk4 libadwaita) ;;
        zypper) pkgs+=(python3-gobject typelib-1_0-Gtk-4_0 typelib-1_0-Adw-1) ;;
      esac
      ;;
    qt)
      case "$mgr" in
        pacman) pkgs+=(python-pyqt6) ;;
        apt|dnf) pkgs+=(python3-pyqt6) ;;
        zypper) pkgs+=(python3-qt6) ;;
      esac
      ;;
    pinentry)
      case "$mgr" in
        pacman) pkgs+=(pinentry) ;;
        apt) pkgs+=(pinentry-gnome3) ;;
        dnf|zypper) pkgs+=(pinentry-qt) ;;
      esac
      ;;
  esac

  if [ "${#pkgs[@]}" -gt 0 ]; then
    if [ "$INSTALL_DEPS" -eq 0 ]; then
      echo "Aviso: faltan dependencias (${pkgs[*]}), omitidas por --no-deps." >&2
    elif [ "$mgr" = "unknown" ]; then
      echo "Aviso: gestor de paquetes no soportado automáticamente. Instala Python 3 + GTK4/Libadwaita (o PyQt6)." >&2
    else
      install_pkgs "$mgr" "${pkgs[@]}"
    fi
  fi
}

# Ask sudo password once upfront so dependency install + setup don't prompt twice.
# With an active lease `sudo -v` would still ask, so try without a password first.
sudo -n true 2>/dev/null || sudo -v

resolve_dependencies

if ! command -v python3 >/dev/null 2>&1; then
  echo "Error: falta 'python3' y no se pudo instalar automáticamente." >&2
  exit 1
fi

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
install -m 0755 -o root -g root "${script_dir}/sbin/root-lease-link-phone" /usr/local/sbin/root-lease-link-phone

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

# If Countersign (csign) is installed and paired, also allow approving from the phone.
# A phone that is already linked is kept: changing it must be an explicit decision.
if [ -f /etc/root-lease/phone.json ]; then
  echo "Celular vinculado conservado (cámbialo con 'root-lease link-phone')."
else
  /usr/local/sbin/root-lease-link-phone --if-available
fi
ROOTEOF

echo ""
echo "Instalación completada. Prueba con:"
echo "  root-lease 1m"
echo "  root-lease status"
echo "  root-lease off"
