#!/usr/bin/env bash
# Link repo files into $HOME from a table: "<repo path> <home path>" per line.
# Correct links are skipped. Real files/dirs are moved to <path>.bak.<epoch>. Wrong links are replaced.
#   scripts/links.sh [--check] [table]
# --check: change nothing; exit 0 if every link is correct, 1 if not.
set -euo pipefail

check=0
[ "${1:-}" = --check ] && { check=1; shift; }
root=$(cd "$(dirname "$0")/.." && pwd)
table=${1:-$root/links.txt}
case $table in /*) ;; *) table=$root/$table ;; esac

while read -r src dst _; do
  case $src in '' | '#'*) continue ;; esac
  src=$root/$src
  dst=${dst/#\~/$HOME}
  if [ ! -e "$src" ]; then
    echo "links: missing in repo: $src" >&2
    exit 1
  fi
  [ "$(readlink "$dst" 2>/dev/null)" = "$src" ] && continue
  [ "$check" = 1 ] && exit 1
  mkdir -p "$(dirname "$dst")"
  if [ -L "$dst" ]; then
    rm "$dst"
  elif [ -e "$dst" ]; then
    mv "$dst" "$dst.bak.$(date +%s)"
    echo "links: backed up $dst"
  fi
  ln -s "$src" "$dst"
  echo "links: $dst -> $src"
done <"$table"
