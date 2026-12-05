#!/usr/bin/env bash
# Clean-container test of the Linux setup, as a sudo user:
#   1. bootstrap.sh clones the worktree (from a git bundle) and runs task setup
#   2. every setup step is up to date afterwards (task --dry setup runs nothing)
#   3. every tool in mise/config.toml and packages/<distro>.txt is installed
#   4. an interactive zsh starts without errors
#
#   test/container.sh [image]            default: ubuntu:26.04
# Environment:
#   KEEP=1          keep the container (debug: docker exec -it -u dev <name> zsh)
#   CACHE=<value>   download cache: a docker volume name (default dotfiles-test-cache)
#                   or a host directory (contains "/", e.g. for actions/cache)
#   GITHUB_TOKEN    passed to mise, avoids the GitHub API rate limit
#   LOG=<file>      full log (default: a temp file, path printed at the end)
# Commands in single quotes run inside the container; ~ and $ must expand there.
# shellcheck disable=SC2016,SC2088
set -euo pipefail

image=${1:-ubuntu:26.04}
root=$(cd "$(dirname "$0")/.." && pwd)
name=dotfiles-test-$$
cache=${CACHE:-dotfiles-test-cache}
log=${LOG:-$(mktemp -t dotfiles-test.XXXXXX.log)}
work=$(mktemp -d)
: >"$log"

cleanup() {
  rm -rf "$work"
  [ "${KEEP:-0}" = 1 ] && echo "kept container: $name" && return
  docker rm -f "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

step() { echo "== $*"; }
fail() {
  echo "FAIL: $*" >&2
  echo "-- last 40 lines of $log:" >&2
  tail -n 40 "$log" >&2
  exit 1
}
# Run as the test user in a login shell, output to the log. Test-only env: caches and token.
env_args=(-e MISE_CACHE_DIR=/cache/mise -e GOMODCACHE=/cache/gomod -e GOCACHE=/cache/gobuild)
[ -n "${GITHUB_TOKEN:-}" ] && env_args+=(-e MISE_GITHUB_TOKEN="$GITHUB_TOKEN")
run() { docker exec "${env_args[@]}" -u dev -w /home/dev "$name" bash -lc "$1" >>"$log" 2>&1; }
out() { docker exec "${env_args[@]}" -u dev -w /home/dev "$name" bash -lc "$1" 2>>"$log"; }

# --- worktree -> git bundle (tracked + untracked, not ignored; one commit on branch "test") ---
step "bundle worktree"
mkdir "$work/repo"
git -C "$root" ls-files -co --exclude-standard -z |
  tar -C "$root" --null -T - -cf - | tar -C "$work/repo" -xf -
git -C "$work/repo" init -q -b test
git -C "$work/repo" add -A
git -C "$work/repo" -c user.name=test -c user.email=test@localhost -c commit.gpgsign=false \
  commit -q -m "container test snapshot"
git -C "$work/repo" bundle create -q "$work/dotfiles.bundle" refs/heads/test

# --- container + sudo user ---
step "container $image (log: $log)"
case $cache in
  */*) mkdir -p "$cache" && mount=(-v "$cache:/cache") ;;
  *) mount=(-v "$cache:/cache") ;;
esac
docker run -d --name "$name" "${mount[@]}" "$image" sleep infinity >/dev/null
docker exec "$name" bash -c '
  set -e
  if command -v apt-get >/dev/null; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo passwd >/dev/null
  else
    dnf install -y -q sudo shadow-utils
  fi
  useradd -m -s /bin/bash dev
  echo "dev ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/dev
  # Download cache outside $HOME, so $HOME stays a normal fresh home.
  mkdir -p /cache/mise /cache/gomod /cache/gobuild
  chown -R dev:dev /cache' >>"$log" 2>&1 || fail "container setup"
docker cp "$root/bootstrap.sh" "$name:/tmp/bootstrap.sh"
docker cp "$work/dotfiles.bundle" "$name:/tmp/dotfiles.bundle"
docker exec "$name" chmod a+r /tmp/bootstrap.sh /tmp/dotfiles.bundle

# --- 1. bootstrap: real clone from the bundle, then task setup ---
step "bootstrap (clone + task setup)"
run 'DOTFILES_REPO=/tmp/dotfiles.bundle DOTFILES_REF=test bash /tmp/bootstrap.sh' ||
  fail "bootstrap.sh"
[ "$(out 'git -C ~/dotfiles rev-parse --abbrev-ref HEAD')" = test ] ||
  fail "~/dotfiles is not a clone of branch test"

# --- 2. nothing left to do ---
step "second run: every step up to date"
pending=$(out 'cd ~/dotfiles && "$(~/.local/bin/mise which task)" --dry setup 2>&1' | grep '^task: \[' || true)
[ -z "$pending" ] || { echo "$pending" >>"$log"; fail "steps not up to date:
$pending"; }

# --- 3. tools from the config files ---
step "tools installed"
missing=$(out '~/.local/bin/mise ls --missing --no-header 2>/dev/null')
[ -z "$missing" ] || fail "mise tools missing:
$missing"
distro=$(out '. /etc/os-release && echo "$ID"')
missing=$(out "cd ~/dotfiles && for p in \$(grep -v '^\\s*\\(#\\|\$\\)' packages/$distro.txt); do
  dpkg-query -W -f='\${Status}' \"\$p\" 2>/dev/null | grep -q 'ok installed' || echo \"\$p\"; done")
[ -z "$missing" ] || fail "OS packages missing: $missing"
for t in claude docker zsh; do
  out "zsh -ic 'command -v $t' >/dev/null 2>&1" || fail "$t not on PATH in zsh"
done
[ "$(out 'getent passwd dev | cut -d: -f7')" = "$(out 'command -v zsh')" ] || fail "login shell is not zsh"

# --- 4. zsh starts clean ---
step "interactive zsh starts without errors"
zsh_err=$(docker exec "${env_args[@]}" -u dev -w /home/dev "$name" zsh -ic exit 2>&1 >/dev/null || true)
[ -z "$zsh_err" ] || fail "zsh -ic printed to stderr:
$zsh_err"

echo "PASS: $image (log: $log)"
