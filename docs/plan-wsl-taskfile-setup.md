# Plan: maintainable dotfiles with Taskfile, WSL agent host, ghostty

## Goal

One command sets up a machine, safe to re-run.

- New Windows laptop: admin PowerShell one-liner -> WSL + `.wslconfig` + Ubuntu-26.04 + full toolchain inside it.
- New Ubuntu (or WSL distro): `curl .../bootstrap.sh | bash` -> full toolchain.
- Agents (Claude Code, codex) run inside WSL with docker, go, node; network to Windows/LAN/VPN works without manual steps.

## Decisions (agreed)

| Topic | Decision |
|---|---|
| Engine | Taskfile. No dotbot, no accel. |
| Tool versions | mise (one list in `mise/config.toml`). Replaces asdf, fnm. |
| Bootstrap chain | `bootstrap.sh` installs git/curl + mise; mise installs task; `task setup` does the rest. |
| Windows side | PowerShell script, no task/mise on Windows. |
| macOS | Dropped for now. Extension point later: `taskfiles/darwin.yml`. |
| WSL network | Mirrored mode, DNS tunneling, auto proxy, host loopback, Hyper-V firewall inbound = Allow on Private/Domain profiles, Block on Public. |
| Docker | docker-ce engine inside the distro (systemd), not Docker Desktop. |
| Terminal | Windows Terminal on the laptop now. Ghostty config stored for Linux hosts; WSLg ghostty in backlog. |
| `.zshrc` | Edited in this PR (mise, guards, WSL block). User keeps local copy in sync. |
| Windows Terminal | In this PR: FiraCode Nerd Font on Windows + WT fragment for the Ubuntu profile. |
| Agent identity | WSL generates a new key for account `k8sboi-hq` (replaces earlier `k8sboi-claude` idea); no existing key is reused or copied. Key signs commits too. No personal key in WSL; user reviews and merges in GitHub UI. |

## Repo layout (target)

```
bootstrap.sh              Linux entry: git/curl, clone, mise, task setup
Taskfile.yml              DISTRO + IS_WSL detection, setup, links, tools, agents, fonts
taskfiles/ubuntu.yml      packages, docker-ce
taskfiles/fedora.yml      packages, docker-ce
taskfiles/wsl.yml         /etc/wsl.conf, wslu (no-op outside WSL)
taskfiles/link.yml        link module (one symlink per call, own status)
mise/config.toml          runtimes, editor/terminal tools, agent dev tools (see file)
wsl/wsl.conf              distro settings template
windows/setup-wsl.ps1     Windows entry
windows/.wslconfig        WSL VM + network settings
ghostty/config            shared terminal config (+ optional config.local per host)
test/container.sh         harness: clean container, setup twice, assert tools
.github/workflows/setup.yml  CI: harness matrix + PowerShell lint
```

## Execution order

Build inside the real WSL distro as early as possible. Container tests stay for CI, real WSL is the main proof.

- **Phase 0 (Fedora host, done).** Subtraction (incl. dotbot) + minimal `bootstrap.sh` (git, curl, mise, task, clone). Branch pushed so WSL can fetch it.
- **Phase 1 (user, on laptop, manual).**
  1. Admin PowerShell: `wsl --install -d Ubuntu-26.04`, create Linux user.
  2. In WSL: `curl -fsSL https://raw.githubusercontent.com/khoahuynhdev/dotfiles/feature/wsl-taskfile-setup/bootstrap.sh | DOTFILES_REF=feature/wsl-taskfile-setup bash`
  3. In WSL: `curl -fsSL https://claude.ai/install.sh | bash`, then `cd ~/dotfiles && claude`.
- **Phase 2 (agent, inside WSL).** Items below. Windows-side tests run through interop (`/mnt/c/Windows/System32/wsl.exe`, `powershell.exe`) on throwaway distros (`--install --name` / `--import`, then `--unregister`). Never `wsl --shutdown` from inside; `.wslconfig` restarts are done by the user.

## Work items by priority

Each item ends with a check. Next item starts only after the check is green.

### P0: laptop can run agents in WSL

1. **Subtraction + bootstrap.** Done in phase 0.
   Check: bootstrap run twice on bare `ubuntu:26.04` as sudo user: run 1 installs git/curl/mise/task 3.55.0, run 2 no-op, new shell has `task` on PATH.
2. **Harness first.** `test/container.sh <image>`: bundle the worktree, clean container, sudo user, run `bootstrap.sh`, run `task setup` again, assert `go node docker claude codex nvim tmux zsh starship task` from `zsh -ic`.
   Check: run on `ubuntu:26.04` before item 3 -> fails (baseline red).
3. **Ubuntu engine.** `bootstrap.sh`, `Taskfile.yml`, `taskfiles/ubuntu.yml`, `links` task (calls `taskfiles/link.yml` per link (skip correct link, back up real file), `mise/config.toml`, `tools`, `agents` (claude native installer, codex via mise; agent files linked by the `links` task), `shell` (oh-my-zsh, chsh), `.zshrc` (mise activate, `~/.local/bin` on PATH, guard kubectl, drop asdf).
   Check: harness green on `ubuntu:26.04`; second run executes no install commands.
3b. **Agent config migration** (parallel, separate session).
   - Scope: move agent config from the old host into `agents/`. Claude Code: `settings.json`, commands, skills, agents, hooks, statusline script, MCP server list, `enabledPlugins` + marketplaces (not the plugin cache). Codex: `config.toml`, prompts.
   - Never in the repo: `.credentials.json`, auth tokens, API keys, history, sessions, projects/memory, caches. Secrets go in env vars or untracked `*.local.*` files (`~/.claude/settings.local.json`).
   - Linking: add calls to the `# agents` block of the `links` task in `Taskfile.yml` only (format below). No other edits to `Taskfile.yml`, `taskfiles/`, `scripts/`.
   - Ownership: other session owns `agents/**` and the `# agents` block of the `links` task. This session owns everything else.
   - Link format: `- {task: link, vars: {SRC: <repo path>, DST: ~/<path>}}`. A directory SRC links the whole directory. (Replaced `links.txt` + `scripts/links.sh`, PR #17 review.)
   Check: `task links` twice: links correct, second run changes nothing; `claude` starts with migrated settings and commands; repo secret scan clean.
   - **Skills (decided 2026-12-05):** skills from the homelab go to a **separate private repo** (not this public repo), cloned and linked by a task. Owner: the other session.
   - Open (user checks): how WSL reaches the homelab (SSH over Tailscale with a key the homelab trusts, git repo, or manual copy).

3c. **Developer tools for agents.** Added to `mise/config.toml`: fd, yq, ast-grep, shellcheck, shfmt, actionlint, hadolint, ruff, uv, gopls + dlv (`go:` backend), golangci-lint, pnpm, kubectl, helm, kind, k9s, tflint. Added to apt (`PKGS` in `taskfiles/ubuntu.yml`): tree, sqlite3, postgresql-client, bind9-dnsutils (`dnsutils` is a virtual package in 26.04; the status check cannot see it).
   Check: `task setup` second run no-op; every tool found by `command -v` in an agent shell.
4. **WSL distro side.** `taskfiles/wsl.yml`: render `wsl/wsl.conf` (systemd=true, appendWindowsPath=false, `[user] default=$USER`, automount metadata) to `/etc/wsl.conf`; install `wslu`. `.zshrc` WSL block: `BROWSER=wslview` (agent OAuth login opens Windows browser), add System32 back to PATH for `clip.exe`/`explorer.exe`.
   Check: harness with `IS_WSL=true` writes expected `/etc/wsl.conf`; second run no-op.
5. **Windows side.** `windows/.wslconfig`, `windows/setup-wsl.ps1`: admin check, install/update WSL (exit with reboot note on first enable), write `.wslconfig` (backup if different, UTF-8 no BOM), Hyper-V firewall inbound Allow on Private/Domain and Block on Public (if per-profile defaults are unsupported: stop and ask user), install Ubuntu-26.04 if missing (interactive user create), set sparse VHD, run `bootstrap.sh` inside, `wsl --shutdown`.
   Check: PSScriptAnalyzer clean; script run via interop against a throwaway distro name, then `--unregister`. `.wslconfig` effect checked after user restarts WSL.
6. **SSH keys + git identity.**
   - Private keys never in the repo, never copied between machines. One key per machine: `~/.ssh/id_ed25519_github`, used for GitHub auth and commit signing.
   - Key type ed25519: OpenSSH 10.2 and GitHub have no post-quantum signature keys. Key exchange to github.com is pinned to PQ hybrids `mlkem768x25519-sha256,sntrup761x25519-sha512` (both tested).
   - Agent host: account `k8sboi-hq` (verified email `k8sboi+github@proton.me`), write access to `khoahuynhdev/dotfiles`. No passphrase (single-user machine). Personal key never in WSL.
   - Repo holds `ssh/config` (`Include ~/.ssh/config.local` first, github.com block). Private hosts stay in `config.local`.
   - Tasks: `ssh` (create key, print pubkey, write `~/.ssh/allowed_signers`), `git-identity NAME= EMAIL=` (writes local `~/.gitconfig`). Key upload is manual in GitHub web UI, twice: Authentication Key + Signing Key.
   - `.gitconfig`: dropped `http.sslVerify = false`, Mac `hooksPath`, hard-coded identity; `gpg.format = ssh`, commit + tag signing; linked to `~/.config/git/config` so `~/.gitconfig` stays a local file (identity, tool-written settings like `gh auth setup-git`), never written into the repo; `diff-so-fancy` via mise `npm:diff-so-fancy`.
   Check: `ssh -T git@github.com` answers as `k8sboi-hq`; `git log --show-signature` good locally and "Verified" on GitHub; second `task ssh` no-op.

### P1: maintainable and portable

7. **Ghostty.** `ghostty/config` from wezterm settings (FiraCode Nerd Font 15, Catppuccin Mocha, padding, 124x42, dim unfocused split, ctrl+0 fullscreen, `shell-integration-features = ssh-terminfo,ssh-env`, `config-file = ?config.local`). Link `~/.config/ghostty/config`. `fonts` task installs FiraCode Nerd Font on Linux.
   Check: `ghostty +validate-config` on this Fedora host; `config.local` override loads.
8. **Fedora parity.** `taskfiles/fedora.yml` (dnf `PKGS` list inline, same rule: only what mise cannot install).
   Check: harness green on `fedora:42`.
9. **CI.** `.github/workflows/setup.yml`: shellcheck, Taskfile parse + `task --dry setup`, JSON parse, PSScriptAnalyzer. Harness job (`ubuntu:26.04` + `fedora:42`) added after the harness rework.
   Check: workflow green on the PR.
10. **Windows Terminal.** `setup-wsl.ps1` (step 5b, `-SkipTerminal` to skip) installs FiraCode Nerd Font per user; fragment `windows/terminal/dotfiles.json` -> `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\dotfiles\` updates the distro profile (GUID read from WSL's own fragment by distro name): FiraCode Nerd Font 12, Catppuccin Mocha, padding.
   Check: WT opens Ubuntu-26.04 with Nerd Font glyphs (starship, nvim icons) rendered.
11. **README.** Rewrite to org standard: overview, prerequisites, install (Windows / Ubuntu), usage (`task --list`, re-run, update tools), configuration (`config.local`, `mise/config.toml`), layout.
   Check: follow README steps in a clean container, they work as written.

### P2: backlog (not in this PR)

12. Ghostty via WSLg.
12b. Browser -> WSL in mirrored mode (see Risks). Ideas: NAT mode test, `netsh interface portproxy`, WSL GitHub issues for mirrored + Chromium.
13. Switch clone remote to SSH after keys exist; archive `~/working/accel`; clean `TODO.md`.
14. macOS `taskfiles/darwin.yml` when needed.

## Delivery

One branch `feature/wsl-taskfile-setup`, one PR, commits in item order (subtraction, harness, engine, agent config, WSL, Windows, ghostty, Fedora, CI, README). Item 3b commits come from the other session; pull/rebase before push.

## Risks / unverified

- **Not testable here:** real WSL and Windows behaviour. Items 4 and 5 are verified by container + lint only; final proof is a run on the laptop.
- **LAN inbound on Private/Domain:** services bound to `0.0.0.0` in WSL (docker `-p`, dev servers) are reachable from trusted LANs. Public networks blocked. Unverified: Hyper-V firewall per-profile default; check on laptop first.
- **Hyper-V firewall per profile:** each mirrored interface gets its own profile. Wi-Fi/Tailscale = Private; VMware/VirtualBox adapters and the Windows Loopback Pseudo-Interface = Public. Loopback being Public blocked Windows -> WSL localhost; fixed by rule `dotfiles-wsl-loopback-in` (source 127.0.0.1 only; Hyper-V rules reject `::1`). LAN-device inbound still to verify (Windows -> 192.168.1.30 works).
- **Open: browsers cannot reach WSL in mirrored mode.** Windows `curl.exe`/PowerShell -> WSL `127.0.0.1` and LAN IP work; Chrome and Edge time out (`ERR_CONNECTION_TIMED_OUT`), also with the network sandbox off and with Public inbound = Allow, so not the Hyper-V firewall. `localhost`/`::1` also fails (Hyper-V rules reject `::1`). Not solved; see backlog.
- **Distro name** `Ubuntu-26.04` in `wsl --list --online` not yet confirmed; script takes `-Distro` parameter.
- **mise `latest`** means two laptops can get different versions. Pin majors in `mise/config.toml` if that matters.
- **Self-referencing git config:** `~/.config/git/config` links into this repo, so a rebase or checkout of old commits loads the old `.gitconfig` (GPG signing, personal email) and signing fails. Rebase with overrides: `git -c gpg.format=ssh -c user.signingkey=~/.ssh/id_ed25519_github.pub -c user.email=<email> rebase ...`.
- **`.zshrc` conflict:** local uncommitted edits touch the same lines; user resolves on pull.

## Review questions

All answered:

- LAN inbound: Private/Domain only, Public blocked.
- Windows Terminal font + profile: in this PR.
- Agent account: `k8sboi-hq` (was `k8sboi-claude`). Key: ed25519, no passphrase, PQ key exchange.
- No personal push from WSL. No existing SSH key is reused; WSL generates new keys.
