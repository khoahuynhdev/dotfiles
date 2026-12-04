#!/usr/bin/env bash
# Install git, curl, mise and task, then clone the dotfiles. Safe to re-run.
#   curl -fsSL https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/bootstrap.sh | bash
set -euo pipefail

DOTFILES_DIR=${DOTFILES_DIR:-$HOME/dotfiles}
DOTFILES_REPO=${DOTFILES_REPO:-https://github.com/khoahuynhdev/dotfiles.git}
DOTFILES_REF=${DOTFILES_REF:-main}
MISE=$HOME/.local/bin/mise
MISE_CONFIG=$HOME/.config/mise/config.toml

if ! command -v git >/dev/null || ! command -v curl >/dev/null; then
  if command -v apt-get >/dev/null; then
    sudo apt-get update -qq
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git curl ca-certificates
  elif command -v dnf >/dev/null; then
    sudo dnf install -y -q git curl
  else
    echo "bootstrap: unsupported system, need apt-get or dnf" >&2
    exit 1
  fi
fi

[ -d "$DOTFILES_DIR/.git" ] || git clone --branch "$DOTFILES_REF" "$DOTFILES_REPO" "$DOTFILES_DIR"

[ -x "$MISE" ] || curl -fsSL https://mise.run | sh

mkdir -p "$(dirname "$MISE_CONFIG")"
if [ -e "$MISE_CONFIG" ] && [ ! -L "$MISE_CONFIG" ]; then
  mv "$MISE_CONFIG" "$MISE_CONFIG.bak.$(date +%s)"
fi
ln -sfn "$DOTFILES_DIR/mise/config.toml" "$MISE_CONFIG"
"$MISE" install

# shellcheck disable=SC2016
activate='eval "$(~/.local/bin/mise activate bash)"'
grep -qxF "$activate" "$HOME/.bashrc" 2>/dev/null || echo "$activate" >> "$HOME/.bashrc"

"$MISE" exec -- task --version
echo "bootstrap: done. Open a new shell, then run: task -d $DOTFILES_DIR --list"
