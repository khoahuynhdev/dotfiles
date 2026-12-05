#!/usr/bin/env bash
# Install git, curl, mise and task, clone the dotfiles, run "task setup". Safe to re-run.
# Set BOOTSTRAP_SKIP_SETUP=1 to stop after task is installed.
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

[ -f "$DOTFILES_DIR/Taskfile.yml" ] || git clone --branch "$DOTFILES_REF" "$DOTFILES_REPO" "$DOTFILES_DIR"

[ -x "$MISE" ] || curl -fsSL https://mise.run | sh

mkdir -p "$(dirname "$MISE_CONFIG")"
if [ -e "$MISE_CONFIG" ] && [ ! -L "$MISE_CONFIG" ]; then
  mv "$MISE_CONFIG" "$MISE_CONFIG.bak.$(date +%s)"
fi
ln -sfn "$DOTFILES_DIR/mise/config.toml" "$MISE_CONFIG"
"$MISE" install task

# shellcheck disable=SC2016
activate='eval "$(~/.local/bin/mise activate bash)"'
grep -qxF "$activate" "$HOME/.bashrc" 2>/dev/null || echo "$activate" >> "$HOME/.bashrc"

if [ "${BOOTSTRAP_SKIP_SETUP:-0}" = 1 ]; then
  echo "bootstrap: done. Next: cd $DOTFILES_DIR && task setup"
  exit 0
fi
# Call task directly: "mise exec" would install every tool before the OS packages exist.
"$("$MISE" which task)" -d "$DOTFILES_DIR" setup
echo "bootstrap: done. Open a new login shell (zsh, docker group)."
