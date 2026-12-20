# dotfiles

Machine setup for Ubuntu and WSL with one command. Safe to re-run: every step checks its state first and skips work that is already done.

- **Engine:** [Taskfile](https://taskfile.dev) (`Taskfile.yml`, `taskfiles/`).
- **Tool versions:** [mise](https://mise.jdx.dev) (`mise/config.toml`): runtimes (go, node, uv), editor and terminal tools, and dev tools for agents (fd, yq, ast-grep, linters, gopls, kubectl, helm, ...).
- **Configs:** linked into `$HOME` by the `links` task (one `link` call per file, `taskfiles/link.yml`).
- **Windows:** one PowerShell script sets up WSL, the network, the firewall, Windows Terminal and the distro.

## Prerequisites

| Host | Needs |
|---|---|
| Ubuntu (26.04 tested) or a WSL Ubuntu distro | a user with `sudo`, internet access |
| Windows 11 | an admin PowerShell |

Fedora and macOS are not supported yet.

## Install

### Windows (new laptop)

In an **admin** PowerShell:

```powershell
irm https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/windows/setup-wsl.ps1 | iex
```

The script:

1. Installs or updates WSL. On the first enable it stops: reboot, then run it again.
2. Writes `%USERPROFILE%\.wslconfig`: mirrored networking, DNS tunneling, sparse disk.
3. Sets the WSL Hyper-V firewall: inbound allowed on Private and Domain networks, blocked on Public, Windows localhost allowed.
4. Installs `Ubuntu-26.04`. On first boot, create your Linux user, then type `exit`.
5. Installs FiraCode Nerd Font and a Windows Terminal profile (Catppuccin Mocha).
6. Runs the Ubuntu install below inside the distro, then `task wsl`.
7. Restarts WSL.

Options: `-Distro <name>`, `-Ref <branch>`, `-SkipWslConfig`, `-SkipFirewall`, `-SkipTerminal`, `-SkipBootstrap`, `-NoRestart`. To pass options, use this form instead:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/windows/setup-wsl.ps1))) -Ref my-branch
```

### Ubuntu (or an existing WSL distro)

```bash
curl -fsSL https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/bootstrap.sh | bash
```

This installs git, curl, mise and task, clones the repo to `~/dotfiles`, then runs `task setup`. It asks for your `sudo` password. When it is done, open a new login shell (zsh, docker group).

Environment variables: `DOTFILES_DIR` (default `~/dotfiles`), `DOTFILES_REF` (default `main`), `BOOTSTRAP_SKIP_SETUP=1` (stop after task is installed).

### After install: git identity and SSH key

Each machine gets its own key; keys are never copied between machines.

```bash
cd ~/dotfiles
task git-identity NAME="Your Name" EMAIL="you@example.com"
```

This writes `~/.gitconfig` and creates `~/.ssh/id_ed25519_github` if it is missing. Add the printed public key **twice** in GitHub > Settings > SSH and GPG keys: once as an *Authentication Key* and once as a *Signing Key*. Commits are signed with this key. The email must be a verified email on that GitHub account, or GitHub shows the commits as unverified.

Check:

```bash
ssh -T git@github.com
git log --show-signature -1
task signing-check   # test-signs a commit in a temp repo, changes nothing
```

Signing broken (key missing, wrong key, no `allowed_signers`)? Repair, or make a new key:

```bash
task signing               # create key if missing + allowed_signers + test
task signing ROTATE=true   # new key; old key backed up as <key>.bak.<epoch>
```

Then add the new public key in GitHub (Authentication + Signing) and remove the old one. The key has no passphrase, so agents can sign without `ssh-agent`.

Run these as the user that makes the commits: an agent that runs as its own user has its own `~/.gitconfig` and `~/.ssh`.

![Setup flow: git-identity and signing](docs/img/signing-setup.svg)

![signing-check: checks in order](docs/img/signing-check.svg)

## Usage

```bash
cd ~/dotfiles
task --list          # all steps
task setup           # everything; re-run any time
task links           # only re-link configs
task wsl             # WSL only: /etc/wsl.conf, Windows tools on PATH
```

| Task | Does |
|---|---|
| `packages` | apt packages mise cannot install (list in `taskfiles/ubuntu.yml`) |
| `docker` | docker-ce engine, docker group, systemd service |
| `links` | one checked step per link. Correct links are skipped, real files are backed up as `<file>.bak.<epoch>` |
| `ssh` | GitHub key + `~/.ssh/allowed_signers` |
| `signing` | repair commit signing; `ROTATE=true` makes a new key. `signing-check` only tests |
| `fonts` | FiraCode Nerd Font (Linux GUI; skipped in WSL) |
| `tools` | `mise install` |
| `agents` | Claude Code (native installer); codex comes from mise |
| `shell` | oh-my-zsh, zsh as login shell |
| `wsl` | not part of `setup`. `/etc/wsl.conf` + `~/.config/zsh/wsl.zsh`. Apply with `wsl --terminate <distro>` from Windows |

Update tools:

```bash
mise upgrade         # tools pinned to "latest" / "lts"
git pull && task setup
```

## Configuration

| What | Where |
|---|---|
| Tool versions | `mise/config.toml`. `latest` floats; pin a version (e.g. `go = "1.27"`) if machines must match |
| CLI tools | `mise/config.toml` (default place for any tool with a GitHub release) |
| apt packages | `PKGS` in `taskfiles/ubuntu.yml`: only system libs, toolchain, login shell, bootstrap needs |
| Linked files | `links` task in `Taskfile.yml`: add `- {task: link, vars: {SRC: <repo path>, DST: ~/<path>}}` |
| Git, shared | `git/.gitconfig` → `~/.config/git/config` |
| Git, per machine | `~/.gitconfig` (identity, and what tools write, e.g. `gh auth setup-git`). Wins over the shared file |
| SSH, private hosts | `~/.ssh/config.local` (included first, so it wins) |
| Ghostty, per machine | `~/.config/ghostty/config.local` |
| WSL distro | `wsl/wsl.conf` (`task wsl`) |
| WSL VM, network | `windows/.wslconfig` (Windows script) |

Nothing secret is in the repo: no keys, tokens or private host names.

## Layout

```
bootstrap.sh              Linux entry: git/curl, clone, mise, task setup
Taskfile.yml              setup steps; detects DISTRO and IS_WSL
taskfiles/ubuntu.yml      apt packages, docker-ce
taskfiles/link.yml        link module: one symlink per call
scripts/                  wsl-conf.sh, wsl-env.sh
mise/config.toml          tool versions
zsh/ git/ ssh/ tmux/ nvim/ vim/ starship/ ghostty/   configs
agents/                   Claude Code and codex instructions
wsl/wsl.conf              /etc/wsl.conf template
windows/                  setup-wsl.ps1, .wslconfig, Windows Terminal fragment
test/container.sh         clean-container test (run setup twice)
docs/                     plans and decisions
```

## Known issues

- **Browsers cannot reach WSL services in mirrored mode.** `curl.exe` and PowerShell on Windows reach WSL on `127.0.0.1` and the LAN IP. Chrome and Edge time out. Not caused by the Hyper-V firewall. See `docs/plan-wsl-taskfile-setup.md`.
- **`localhost` from Windows to WSL** may try IPv6 `::1` first, which the Hyper-V firewall rule cannot allow. Use `127.0.0.1`.
- **Rebasing old commits of this repo:** `~/.config/git/config` links into the repo, so old commits load the old git config. Pass signing settings with `git -c ...` (see the plan).
