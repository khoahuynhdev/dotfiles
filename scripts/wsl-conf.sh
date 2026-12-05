#!/usr/bin/env bash
# Render /etc/wsl.conf from a template. Keeps the existing [user] default.
#   scripts/wsl-conf.sh [--check] <template> [dest]
# --check: exit 0 if dest is up to date, 1 if not. Without it: write (needs root), back up old file.
set -euo pipefail

check=0
[ "${1:-}" = --check ] && { check=1; shift; }
tpl=$1
dst=${2:-/etc/wsl.conf}

user=$(sed -n '/^\[user\]/,/^\[/{s/^[[:space:]]*default[[:space:]]*=[[:space:]]*//p}' "$dst" 2>/dev/null | head -n1)
new=$(cat "$tpl")
[ -n "$user" ] && new=$(printf '%s\n\n[user]\ndefault=%s' "$new" "$user")

if [ -f "$dst" ] && [ "$(cat "$dst")" = "$new" ]; then exit 0; fi
[ "$check" = 1 ] && exit 1

[ -f "$dst" ] && cp "$dst" "$dst.bak.$(date +%s)"
printf '%s\n' "$new" >"$dst"
echo "wsl.conf: wrote $dst (default user: ${user:-none})"
