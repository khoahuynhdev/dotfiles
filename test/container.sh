#!/usr/bin/env bash
# Run setup in a clean container, twice, as a sudo user. Assert tools are on PATH.
#   test/container.sh [image]          default: ubuntu:26.04
#   KEEP=1 test/container.sh           keep the container for debugging
set -euo pipefail

image=${1:-ubuntu:26.04}
root=$(cd "$(dirname "$0")/.." && pwd)
name=dotfiles-test-$$
tools=(go node docker claude codex nvim tmux zsh starship task)

cleanup() { [ "${KEEP:-0}" = 1 ] || docker rm -f "$name" >/dev/null 2>&1 || true; }
trap cleanup EXIT

run() { docker exec -u dev -w /home/dev "$name" bash -lc "$*"; }

docker run -d --name "$name" "$image" sleep infinity >/dev/null
docker exec "$name" bash -c '
  set -e
  if command -v apt-get >/dev/null; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo passwd >/dev/null
  else
    dnf install -y -q sudo shadow-utils
  fi
  useradd -m -s /bin/bash dev
  echo "dev ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/dev'

# Worktree (tracked + untracked, not ignored) as a fresh repo, so bootstrap skips the clone.
git -C "$root" ls-files -co --exclude-standard -z |
  tar -C "$root" --null -T - -cf - |
  docker exec -i -u dev "$name" bash -c 'mkdir -p ~/dotfiles && tar -C ~/dotfiles -xf - && git -C ~/dotfiles init -q 2>/dev/null || true'

echo "== run 1: bootstrap"
run 'bash ~/dotfiles/bootstrap.sh'

echo "== run 2: task setup (expect no install commands)"
out=$(run 'cd ~/dotfiles && ~/.local/bin/mise exec -- task setup 2>&1')
echo "$out"
if echo "$out" | grep -E 'apt-get install|mise install|install.sh|git clone|chsh|links: |ssh-keygen|allowed_signers'; then
  echo "FAIL: run 2 was not a no-op" >&2
  exit 1
fi

echo "== assert tools"
missing=0
for t in "${tools[@]}"; do
  if docker exec -u dev -w /home/dev "$name" zsh -ic "command -v $t" >/dev/null 2>&1; then
    echo "ok   $t"
  else
    echo "MISS $t"
    missing=1
  fi
done
[ "$missing" = 0 ] && echo "PASS: $image" || { echo "FAIL: $image" >&2; exit 1; }
