# Termux Post-Install Automaton

`Termux_PostInstall_automaton.sh` turns a fresh Termux install into the fun007 environment. It is idempotent: re-running skips completed work, and every file it replaces is first saved as `<file>.bak.<timestamp>`.

## Usage

```bash
bash Termux_PostInstall_automaton.sh [options]
# or one-liner
bash <(curl -fsSL https://raw.githubusercontent.com/fam007e/fun007/main/system-admin/termux-setup/Termux_PostInstall_automaton.sh)
```

| Option | Effect |
| :-- | :-- |
| `--yes`, `-y` | Accept defaults for every prompt (unattended). Skips GitHub key verification and clones over HTTPS. |
| `--no-fonts` | Skip the Nerd Font download. Fonts bundled in the repo are still installed. |
| `--no-java` | Skip OpenJDK. |
| `--no-ssh` | Skip SSH key setup; the repo is cloned over HTTPS. |
| `-h`, `--help` | Show help. |

## Phases

1. **System**: non-interactive `pkg` update and upgrade (keeps existing config files), core tools, optional utilities including `mandoc`, `termux-api`, `fontconfig`, and extra repos (`root-repo`, `x11-repo`, `tur-repo`).
2. **Identity**: sets the git name and email, creates an Ed25519 key (optional passphrase) and adds a `github.com` block to `~/.ssh/config`. The public key is copied to the clipboard when Termux:API works, and always printed. Access is verified with `ssh -T git@github.com`.
3. **Repository**: clones fun007 to `~/dev/fun007`, over SSH if verified, otherwise HTTPS (switched to SSH later when it works).
4. **Tools**: bat, eza, fastfetch, starship, fzf, neovim, tmux, fd, ripgrep, zoxide, Python (requests, beautifulsoup4, cython), OpenJDK 25 (falls back to 21), `android-tools` (adb/fastboot). A failed optional package is reported at the end instead of aborting.
5. **Configs**: modular Bash (`~/.bashrc`, `~/.config/bash/*.bash`, plus `local.bash` template with `chmod 600`), `starship.toml` (matching `illusi0n_mod`), `tmux.conf` (`~/.config/tmux/tmux.conf`), `fastfetch`, `.nanorc` (paths rewritten for Termux), and `kickstart.nvim` (only if `~/.config/nvim` is absent).
6. **Fonts**: Nerd Fonts from the latest release (short fallback list if GitHub is unreachable), plus fonts bundled in `dotfiles/patched-fonts/`. You choose which font becomes the Termux font; bundled fonts are the default.
7. **Theme**: pick a colour scheme from `colors/` (`0` = fun007 default, `k` = keep current).

## Requirements

- Termux from F-Droid or GitHub (not the Play Store build).
- Optional: the **Termux:API** app, installed from the same source as Termux, for clipboard access. Without it the script prints the key instead of copying it.

## Troubleshooting

- `unix_listener ... agent/...: No such file or directory`: OpenSSH 10.1+ keeps agent sockets in `~/.ssh/agent/`. The script creates that directory. To fix by hand: `mkdir -p ~/.ssh/agent && chmod 700 ~/.ssh/agent`.
- `Can't open display` from `xclip`: Termux has no X display. Use `termux-clipboard-set` / `termux-clipboard-get`.
- Package install failures: run `termux-change-repo`, then re-run the script.

See `../dotfiles/git_conf_auto.sh` for the standalone git/SSH setup used on Arch and other systems.

## License

Provided as-is, without warranty. See [LICENSE](../../LICENSE).
