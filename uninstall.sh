#!/usr/bin/env bash
set -euo pipefail

# English, Spanish or Portuguese, like gettext would choose: the language set with
# install.sh --lang; else LANGUAGE (ignored under the C locale); else the first of
# LC_ALL, LC_MESSAGES and LANG that is set; else English.
pick_lang() {
  local configured="$1" locale="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" rest item
  case "$configured" in en|es|pt) echo "$configured"; return ;; esac
  case "${locale%%.*}" in
    ""|C|POSIX) ;;
    *)
      rest="${LANGUAGE:-}"
      while [ -n "$rest" ]; do
        item="${rest%%:*}"
        item="${item:0:2}"
        case "${item,,}" in en|es|pt) echo "${item,,}"; return ;; esac
        [ "$rest" = "${rest#*:}" ] && break
        rest="${rest#*:}"
      done
      ;;
  esac
  locale="${locale:0:2}"
  case "${locale,,}" in es|pt) echo "${locale,,}" ;; *) echo en ;; esac
}
# The language chosen with install.sh --lang, if any, is in the installed command.
configured="$(sed -n 's/^CONFIGURED_LANG="\(en\|es\|pt\)"$/\1/p' /usr/local/bin/root-lease 2>/dev/null || true)"
RL_LANG="$(pick_lang "$configured")"

# t "English" "Español" "Português"
t() {
  case "$RL_LANG" in
    es) printf '%s\n' "$2" ;;
    pt) printf '%s\n' "$3" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

t "Uninstalling root-lease..." "Desinstalando root-lease..." "Desinstalando o root-lease..."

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

t "root-lease fully uninstalled." "root-lease desinstalado por completo." "root-lease desinstalado por completo."
