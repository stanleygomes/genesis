# 🌎 Genesis

This repository contains the **Ansible** configuration to automate the setup and maintenance of my personal computer, vps and more. The goal is to turn my machine configuration into "Infrastructure as Code" (IaC), allowing me to rebuild or sync my environment quickly and consistently.

![screenshot](https://github.com/stanleygomes/genesis/raw/HEAD/assets/screenshot.png)

## Compatibility

This project relies on `apt`, GNOME-specific tooling, and distro-specific package repositories, so it only supports:

| OS       | Minimum version           |
| :------- | :------------------------- |
| Ubuntu   | 22.04 LTS (Jammy) or newer |
| Debian   | 12 (Bookworm) or newer     |

Any other OS/distro (Fedora, Arch, macOS, WSL without a supported base, etc.) is **not supported**. `bootstrap.sh` validates the OS before making any changes and aborts with an error if it's incompatible.

## Quick Start (One-Liner)

To set up a fresh machine, just run:

```bash
# Interactive mode (opens checklist menu)
curl -sSL https://raw.githubusercontent.com/stanleygomes/genesis/refs/heads/master/bootstrap.sh | bash

# Non-interactive mode (specify playbooks to run)
curl -sSL https://raw.githubusercontent.com/stanleygomes/genesis/refs/heads/master/bootstrap.sh | bash -s -- minimal desktop
```

This command will install `git`, `ansible`, clone this repository, and run the setup.

---

## Manual Getting Started

### What does this project do?

- Manages system packages (Apt, Flatpak, Snap etc).
- Configures development environments (Node.js with pnpm, Java, Python, Go, Rust, Zig, PHP).
- Installs and configures AI tools (Antigravity CLI, Claude CLI, AI Memory etc).
- Setups CLI/TUI tools with desktop shortcuts (LazyDocker, etc).
- Customizes the shell and terminal (Zsh with Oh My Zsh, Bash, aliases, GNOME Terminal settings).

### Requisites

Before running the playbooks, you need to have **Ansible** installed on your machine. If you use `bootstrap.sh`, you don't need to install Ansible manually.

> [!NOTE]
> How to install: https://docs.ansible.com/projects/ansible/latest/installation_guide/intro_installation.html

## Usage

### 1. Bootstrap Script & Shell Command

The easiest way to set up or update the environment is running `bootstrap.sh`. It installs the system requirements, clones/pulls this repository, and runs the selected playbooks.

After the first run, the `zsh` role installs a `genesis` shell function in your `.zshrc`, allowing you to run it directly from any terminal.

#### Interactive Mode (Whiptail Menu)

Run without arguments to select playbooks interactively:

```bash
genesis update
```

#### Non-Interactive Mode (Direct Execution)

Pass one or more playbooks as arguments (or `all` to run everything):

```bash
# Run specific playbooks
genesis update minimal desktop
```

Run `diluvio` in a terminal to clean disposable system files and empty your local trash after confirmation. System cleanup requires sudo.

### 2. Manual Execution (via Makefile)

To run a specific configuration or multiple configurations:

```bash
make run CONFIG="minimal desktop"
```

### 3. Run in dry-run mode:

```bash
make check CONFIG="desktop"
```

### 4. Isle (official)

`gnome_desktop` installs the official [Isle](https://github.com/zickrian/isle) `.deb` (`isled` + GNOME Shell extension) and enables it. Settings (`dconf` `/org/gnome/shell/extensions/isle/`) and data (`~/.local/share/isle`) are never touched.

The Patmos fork is no longer installed. If the home folder still holds the fork's copy (extension `url` pointing at `stanleygomes/patmos`), the role replaces it in place with the official release tarball (no sudo) and deletes `~/.local/state/genesis/patmos.fingerprint`. The copy stays in `~/.local` because the Claude Code/Codex hooks call `~/.local/bin/isled` by absolute path.

```bash
make run CONFIG=desktop                                                       # .deb (sudo) + fork migration
cd ansible && ansible-playbook -i inventory playbooks/desktop.yml --tags isle --check  # dry-run
```

On Wayland, log out and back in to load the replaced extension.

**Rollback:** `git revert` the commit that restored the official Isle (it re-adds the `patmos` role, which needs the `~/projects/patmos` checkout). To reinstall the official home-folder copy by hand (settings are kept): `curl -fsSL https://raw.githubusercontent.com/zickrian/isle/main/get.sh | bash`.

### 5. Vicinae on the Super key

The `vicinae` tasks (inside `gnome_desktop`) install [Vicinae](https://docs.vicinae.com) in `~/.local` (no sudo), enable `vicinae.service` (the server) and point the Super Key extension at `~/.local/bin/vicinae toggle`, so tapping Super opens/closes Vicinae instead of the Overview. Super shortcuts (Super+Tab, Super+arrows) keep working. `~/.config/vicinae` is never written.

```bash
cd ansible && ansible-playbook -i inventory playbooks/desktop.yml --tags vicinae
```

Log out and back in when the run reports newly installed GNOME extensions. Snippet expansion/paste need `sudo setcap cap_dac_override=ep ~/.local/lib/vicinae/usr/libexec/vicinae/vicinae-input-server` (optional, not done by genesis).

## Project Structure

```text
⚙️ ansible/            # Ansible configuration and deployment files
  ├── configs/         # Specific tool configurations (VS Code, agy, etc.)
  ├── group_vars/      # Global configuration variables (all.yml)
  ├── playbooks/       # Setup playbooks (minimal.yml, desktop.yml, agents.yml, labs.yml, arkflix.yml, solomon.yml)
  ├── roles/           # Modular Ansible roles (zsh, docker, etc.)
  ├── ansible.cfg      # Ansible configuration settings
  └── inventory        # Ansible host definition (localhost)
🛠️ Makefile            # Helper tasks to run, check, list playbooks
🐚 bootstrap.sh        # One-liner script to bootstrap environment (playbook selection via whiptail)
```

---

## 🧩 Available Roles

Here is a list of all roles available in this repository:

| Role              | Description                                                                                                                                                   |
| :---------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `agents`          | Syncs this repo's `.agents` (Skills, rules) into `~/.agents` and `~/.claude`. |
| `ai-jail`         | Installs `ai-jail` (`.deb` + `bubblewrap` + `/etc/apparmor.d/bwrap`) to run AI coding agents in a filesystem sandbox. |
| `ai-memory`       | Installs `ai-memory` (akitaonrails/ai-memory) persistent cross-agent memory engine, systemd user service, and wires agent hooks/MCP. |
| `ai_memory_server` | Shared ai-memory for every machine, on a VPS: pinned binary, own user, loopback only, hardened systemd unit, daily backup and optional restore. |
| `ai_memory_tunnel` | Connects a workstation to the shared ai-memory through a permanent SSH tunnel and turns the local server off. |
| `ai_user` | User `ia` for the AI agents on the VPS: no sudo, cannot read the secrets, GitHub tokens for one repository at a time. |
| `antigravity-cli` | Installs the Antigravity CLI client tool (`agy`) and configures custom statusLine settings. |
| `anydesk`         | Installs AnyDesk (remote desktop) from the official APT repo, with the signing key pinned by fingerprint.                                                     |
| `app_deploy` | Deploy of an app that runs from its git checkout: updates the code, installs its services and timers, and goes back if they do not stay up. |
| `app_user` | User that runs the services of an app: no password, no docker, no sudo beyond its own services. Optional Todoist CLI and Chromium libraries. |
| `arkflix_cli`    | Runs the arkflix one-line installer with `--cli` (send media to an arkflix server); the install logic lives in the arkflix repo. |
| `arkflix_server` | Runs the arkflix installer with `--server`: arkflix-server (Docker) and the CLI on this machine; extra options in `arkflix_server_args`. |
| `artcraft`       | Installs ArtCraft (AI crafting engine for artists) from the latest GitHub release `.deb`. |
| `atuin`           | Installs and configures Atuin shell history search.                                                                                                           |
| `autoremove`      | Aggregates uninstallation and removal actions (APT, Flatpak, Snap, and global NPM packages, systemd user services, GNOME Shell extensions, desktop shortcuts, and custom/user paths). |
| `bruno`           | Installs Bruno API client (open-source, Git-friendly alternative to Postman/Insomnia).                                                                        |
| `claude-cli`      | Installs Anthropic's Claude Code CLI (`claude`) via the official native installer and configures a custom statusLine. |
| `cli-tools`       | Installs everyday command-line packages from APT (`ffmpeg`, `rsync`; list in `defaults/main.yml`). |
| `dbeaver`         | Installs DBeaver Community Edition (SQL database explorer/client).                                                                                            |
| `diluvio`        | Installs a terminal command for confirmed cleanup of journal, APT cache, temporary files, and the local trash. |
| `docker`          | Installs Docker Engine, Docker Compose, and sets permissions/user groups.                                                                                     |
| `dust`           | Installs dust (a modern, intuitive version of du written in Rust).                                                                                            |
| `emulation`       | Installs RetroArch, PPSSPP and PCSX2 (Flatpak), and the ES-DE game library frontend (AppImage) with RetroArch cores and per-console emulators preset. |
| `evangelist`      | Displays a random biblical verse on terminal session launch using local genesis files.                                       |
| `exodus`          | Installs Exodus (Linux desktop client for Rex) from the latest GitHub release via its one-line installer into `~/.local`, and updates it when `exodus --version` differs from that release; skips while no release is published. |
| `eza`            | Installs and configures eza (a modern, feature-rich replacement for ls).                                                                                      |
| `flameshot`       | Installs Flameshot screenshot tool and binds the Print Screen shortcut to it.                                                 |
| `gcloud-cli`      | Installs Google Cloud CLI (`gcloud`) from Google's official APT repository.                                                                                   |
| `ghostty`         | Installs Ghostty terminal emulator.                                                                                                                           |
| `git`             | Installs Git, configures user credentials, and generates/sets GitHub SSH keys.                                                                                |
| `github-cli`      | Installs GitHub CLI (`gh`) from GitHub's official APT repository.                                                                                              |
| `gnome_desktop`   | Consolidates GNOME desktop visual/UX setup: Isle Dynamic Island (`.deb` + `isled`; replaces a leftover Patmos fork copy in `~/.local` with the official release), Vicinae launcher in `~/.local` on the Super key (`vicinae.service`, `super-key@tommimon.github.com` and `vicinae@dagimg-dot` GNOME extensions), Inter font (`fonts-inter`), WhiteSur icon theme, macOS cursor theme (`ful1e5/apple_cursor` + `~/.icons/default/index.theme` fallback), native `org.gnome.desktop.interface` settings (`accent-color`, fonts, icons, cursor, `enable-hot-corners`), and optional `Just Perfection` preferences (`startup-status`, `animation` when installed). |
| `go`              | Installs Go language runtime and `golangci-lint` to `~/.local/go`.                                                                                            |
| `google-chrome`   | Installs Google Chrome web browser.                                                                                                                           |
| `gwscli` | Official Google Workspace CLI (Gmail, Calendar, Tasks) with its skill, for any AI agent. Login by hand. |
| `java`            | Installs SDKMAN and configures Java development dependencies.                                                                                                 |
| `backrest` | Encrypted daily backups of a VPS to a Google Drive folder, with a dashboard to follow and restore (Backrest + restic + rclone). |
| `beszel` | Beszel dashboard and agent on a VPS: CPU, memory, disk, containers and services over time. Pinned, loopback only. |
| `github_app` | Uses GitHub as a GitHub App (`name[bot]`) in `gh` and `git`, with 1-hour tokens, through a single script in `~/.local/bin`. |
| `mongodb-compass` | Installs MongoDB Compass GUI client.                                                                                                                          |
| `mongosh`         | Installs MongoDB Shell (`mongosh`) and configures `mongo-connect` credential management script.                                                               |
| `neovim`          | Installs latest Neovim editor via its official AppImage (including `libfuse2`), configuring it with `lazy.nvim` and plugins (Gruvbox, Telescope, Treesitter). |
| `node`            | Installs NVM, Node.js runtime, and the `pnpm` package manager.                                                                                                |
| `openspec`        | Installs OpenSpec CLI (`@fission-ai/openspec`) globally via NPM.                                                                                              |
| `orca-cli`        | Installs the Orca CLI / headless runtime binary (`/usr/local/bin/orca` AppImage + `libfuse2`).                                                               |
| `orca`            | Installs Orca via AppImage and clones or updates plugins in `~/.config/orca-plugins`, discarding tracked local changes. |
| `oxker`           | Installs oxker TUI binary for Docker container monitoring and aliases `docker ps`.                                                                            |
| `php`             | Installs PHP runtime, extensions, and Composer package manager.                                                                                               |
| `playwright`      | Installs Playwright's Chromium (browser + headless shell) for the user and its system libraries (`install-deps`). |
| `python`          | Installs Python runtime dependencies, Astral `uv` tool, and Python 3.14.                                                                                      |
| `rex`             | Installs Rex terminal multiplexer (`rex`) from the official Superlogical APT repository and enables the personal `rex.socket` server (`rex server install`). |
| `rust`            | Installs Rust via `rustup` (stable) in `~/.cargo` plus the native libraries GUI crates link against (clang, xkbcommon, Wayland, Vulkan). |
| `solomon_settings` | Loads the private settings of the server (`/etc/genesis/solomon.yml`) and ends the play on any other machine. |
| `system`          | Installs GNOME Tweaks, Extension Manager and exiftool CR3 thumbnails for Nautilus.                                                                   |
| `starship`        | Installs and configures Starship prompt for Bash and Zsh.                                                                                                     |
| `tailscale`       | Installs Tailscale from its official APT repository and enables `tailscaled` (login stays manual: `sudo tailscale up`).                                      |
| `terraform`       | Installs Terraform CLI tool from HashiCorp releases.                                                                                                          |
| `todoist-cli`     | Installs the official Todoist CLI (`td`, `@doist/todoist-cli`) globally via NPM (depends on `node`).                                                           |
| `tuicr`           | Installs tuicr (Terminal UI for Code Reviews).                                                                                                               |
| `vlc`             | Installs VLC media player (local media and network streams such as RTSP cameras).                                                                             |
| `vps_audit` | Weekly report of a VPS: Lynis security audit, pending updates, reboot, disk, memory, failed services and containers. |
| `vps_base` | Timezone, IPv4 first, swap and fail2ban for SSH on a VPS. |
| `vscode`          | Installs VS Code, syncs user settings/keybindings, and installs extensions.                                                                                   |
| `zellij`          | Installs Zellij terminal multiplexer binary and configures shell integration.                                                                                 |
| `zig`             | Installs the Zig compiler to `~/.local/zig` (pinned to the version Ghostty/libghostty requires). |
| `zsh`             | Installs Zsh and Oh My Zsh, sets Zsh as default shell, and configures core aliases/functions.                                                                 |

---

## 📜 Playbooks & Mapped Roles

This project organises roles into the following playbooks:

### 1. Minimal Configuration (`minimal.yml`)

> Target: Lean workstation baseline — Git, GitHub CLI, Tailscale, Docker, Terraform, Google Cloud CLI, ffmpeg/rsync, Playwright Chromium, Zsh/Oh My Zsh, CLI tools, Neovim, Zellij, Rex (`rex server install`), Orca CLI (`orca serve`), the `diluvio` disk cleanup command, the `evangelist` biblical verse display, and the arkflix CLI.

### 2. Desktop Configuration (`desktop.yml`)

> Target: User interfaces, consolidated GNOME desktop UX (`gnome_desktop`: Isle, Vicinae on the Super key, Inter font, blue accent color, WhiteSur icon theme, macOS cursor theme, hot-corners disabled, and optional Just Perfection presets), web browsers, IDEs, ArtCraft, the VLC media player, game emulators (RetroArch, PPSSPP, PCSX2, ES-DE), desktop entries, language toolchains (Node.js, Java, Python, PHP, Go, Rust, Zig), and database tools, and the Exodus Rex client.

### 3. Labs Setup (`labs.yml`)

> Target: Custom bundle containing browsers, Bruno, databases, and the Exodus Rex client.

### 4. Arkflix Server (`arkflix.yml`)

> Target: a VPS running arkflix-server (Docker) and the arkflix CLI, both installed by the arkflix one-liner. Needs passwordless sudo. Add HTTPS later with `arkflix server up --domain media.example.com`.

### 5. Agents (`agents.yml`)

> Target: any computer where you talk to the AI agents. Git, GitHub CLI, Claude CLI, Antigravity CLI, the skills and rules of this repo, the Todoist CLI with its official skill, and the shared memory. No database, no chat bot, no backup: those live on the server.

```bash
genesis update agents                          # without the shared memory
MEMORY_HOST=my-vps genesis update agents       # once, with it (SSH host of the server); later runs remember
```

`my-vps` must enter as the user of the AI (role `ai_user`), which reads the memory and none of the secrets. For a new computer, add its public key only to that user: `~/.ssh/authorized_keys` on the server.

Then log in once: [POST_INSTALL.md](POST_INSTALL.md), shown at the end of every run, has the steps for Claude, Todoist, GitHub, and Gmail and Calendar (`gwscli`).

### 6. Solomon server (`solomon.yml`)

> Target: the VPS, and only it. Needs passwordless sudo. On any other machine it does nothing.

`genesis update solomon` runs: solomon_settings, vps_base, vps_audit, beszel, ai_memory_server, cli-tools, app_user, github_app, app_deploy, ai_user, backrest.

- **Solomon server:** users, folders and services stay out of this public repository, in `/etc/genesis/solomon.yml` on the VPS (owner `root`, mode `0640`, in the backup). It sets the variables of the roles above; each `defaults/main.yml` explains its own. Without the file the playbook stops.
- **Deploy:** `genesis update solomon` on the VPS. A version that does not stay up is undone.
- **Restore a backup** (replaces the data), from `ansible/`: `ansible-playbook playbooks/solomon.yml --tags ai-memory -e ai_memory_server_restore=/path/backup.tar.gz`.
- **Dashboard:** `ssh -N -L 8090:127.0.0.1:8090 my-vps`, then open `http://127.0.0.1:8090`. First login: `sudo cat /etc/beszel/hub.env` on the VPS.
- **Backup:** authorize Google Drive once, from a workstation: `ssh -t -L 53682:127.0.0.1:53682 my-vps sudo -u backrest rclone --config /var/lib/backrest/rclone.conf config reconnect gdrive:`. Answer `n` to Shared Drive, then `sudo systemctl restart backrest`. Dashboard: `ssh -N -L 9898:127.0.0.1:9898 my-vps`, user `admin`, password in `/etc/backrest/admin-password`. **Keep a copy of `/etc/backrest/repo-password` outside the VPS:** without it there is no restore.
- **Audit report:** weekly, through `vps_audit_notify_script`, only when something is pending. Right now: `sudo vps-audit`; Lynis details in `/var/log/lynis.log`.

### Security & Validation

- `make check`: runs `gitleaks` (`make secrets`) and Ansible dry-run (`--check`).
- `make secrets`: scans the git history with `gitleaks` (rules in `.gitleaks.toml`).
- `make hooks`: points git at `.githooks` (pre-commit + pre-push, fail closed: no
  `gitleaks`, no commit). `make run`/`check` turn it on; CI rescans every push.
  Besides secrets, it blocks IPs, emails, phone numbers and `*.ts.net` hosts.

