# fun007 Dotfiles

Central source of truth for shell, terminal, prompt, and desktop configurations across Arch Linux and Termux.

## Quick Deploy

```bash
cd ~/Github/fun007/system-admin/dotfiles
./deploy_dotfiles.sh --dry-run   # preview changes without touching anything
./deploy_dotfiles.sh             # symlink configs into $HOME and ~/.config
```

`deploy_dotfiles.sh` is idempotent:
- Correct symlinks are left alone.
- Real (non-symlink) files/directories are backed up to `<target>.bak.<timestamp>` before being replaced.
- Secrets files (`~/.config/zsh/local.zsh` and `~/.config/bash/local.bash`) are seeded from their `.example` templates with `chmod 600` on first run and never overwritten.
- `dwm` / `quickshell` live in `fam007e/DWM` and `nvim` lives in `fam007e/kickstart.nvim`; missing clones are fetched and seeded cleanly.

### Full Arch Bootstrap

```bash
bash ~/Github/fun007/system-admin/dotfiles/zsh/zshrc_pkg_prep.sh
```

Installs core repo packages (`zsh`, `curl`, `jq`, `fzf`, `zoxide`, `bat`, `eza`, `tmux`, `gnupg`, `poppler`, `alacritty`, `kitty`, `ghostty`, `starship`, etc.), AUR packages (`oh-my-posh`, `rate-mirrors`, `khal`, `multitail`), SDKMAN, Zinit, builds `fastfetch`, runs `deploy_dotfiles.sh`, and sets `zsh` as the default shell.

## Modular Shell Architecture

Both Zsh and Bash use the same thin-loader pattern: a top-level loop sources ordered modules from `$ZSH_MOD_DIR` (`~/.config/zsh`) or `$BASH_MOD_DIR` (`~/.config/bash`), avoiding function-local variable scoping traps.

### Zsh (`zsh/`)

| File | Purpose |
| :--- | :--- |
| `zshrc` | Thin loader placed at `~/.zshrc` |
| `.zprofile` | Login env (`~/.local/bin` in `PATH`, `XDG_SESSION_TYPE=x11` + `startx` on TTY1) |
| `env.zsh` | `PATH`, `EDITOR`/`VISUAL`, SDK vars, `FUN007_DIR`, `ISO_DIR`, `LIBGEN_*` |
| `local.zsh.example` | Template for untracked `local.zsh` (`chmod 600`, gitignored) |
| `plugins.zsh` | Zinit bootstrap, `zsh-syntax-highlighting`, `zsh-completions`, `zsh-autosuggestions`, `fzf-tab`, OMZ snippets (incl. `OMZP::git`) |
| `options.zsh` | History, completion styling, `fzf --zsh`, `zoxide init --cmd cd zsh`, keybindings |
| `aliases.zsh` | File, archive, Arch, clipboard, network, disk, and terminal aliases |
| `functions-files.zsh` | `extract`, `mkcryptgz`, `ungpgextract`, `ftext`, `cpp`, `cpg`, `mvg`, `mkdirg`, `up`, `pwdtail`, `trim` |
| `functions-system.zsh` | `ff-upd`, `httpsmirrors`, `install_date`, `whatsmyip`, `distribution`, `ver`, `apachelog`/`apacheconfig`, `phpconfig`, `mysqlconfig`, `cloudflare_dns`, `quad9_dns` |
| `iso-verify.zsh` | Interactive SHA-256 / BLAKE2 / pinned-key GPG verification for Arch and Tails ISOs |
| `functions-dev.zsh` | `gcom`, `lazyg`, `passwdGEN`, `dwn_iso`, `flashiso` |
| `anime.zsh` | `anime`: fzf anime torrent browser |
| `pawchive.zsh` | `pawchive`: API client + fzf browser (optional `PAWCHIVE_COOKIE` in `local.zsh`) |
| `libgen.zsh` | `lg`: fzf browser for `libgen.li` (`curl`, `jq`, `fzf`) |
| `mdbooks.zsh` | `mdbooks` / `mdb`: fzf browser & reader for `cdn.muslimdawah.org` (`curl`, `fzf`, `python3`; optional `poppler` for PDF info/text) |
| `prompt.zsh` | `fastfetch`, `oh-my-posh` (`illusi0n_mod.omp.json`) + custom `line-finish` transient prompt hook, `conda` |
| `zshrc_pkg_prep.sh` | Arch Linux package and shell bootstrapper |

### Bash (`bash/`)

Mirrors Zsh for Desktop and Termux using the same thin-loader pattern:

| File | Purpose |
| :--- | :--- |
| `bashrc` | Thin loader placed at `~/.bashrc` |
| `env.bash` | `PATH`, `EDITOR`/`VISUAL`, `FUN007_DIR`, `ISO_DIR`, `LIBGEN_*` |
| `local.bash.example` | Template for untracked `local.bash` (`chmod 600`, gitignored) |
| `options.bash` | System bashrc, `bash-completion`, history, `shopt`, readline `bind`, `fzf --bash`, `zoxide init --cmd cd bash` |
| `aliases.bash` | Safe aliases with `command -v` fallbacks (`trash`/`rm -iv`, `eza`/`ls`, `bat`/`cat`, `colordiff`/`diff`, Termux/X11 clipboard) |
| `functions-files.bash` | Bash port of `functions-files.zsh` |
| `functions-system.bash` | Bash port of `functions-system.zsh` (Termux-aware `$PREFIX/etc/os-release`) |
| `iso-verify.bash` | Bash 5.x port of `iso-verify.zsh` with guarded `readonly` fingerprints |
| `functions-dev.bash` | `gcom`, `lazyg`, `passwdGEN`, `dwn_iso`, `flashiso` |
| `zsh-tools.bash` | Thin wrappers for `anime`, `pawchive`, `lg`/`libgen`, `mdbooks`/`mdb` delegating to the single Zsh source of truth when `zsh` is installed |
| `prompt.bash` | `fastfetch`, `starship init bash` (fallback: `oh-my-posh`), `conda` |

Legacy standalone monoliths (`bash/bashrc_SAFE` and `termux/bashrc_SAFE_TMX`) are kept for reference with the `trash`, `zoxide --cmd cd`, and `eza` fixes applied.

## Terminal & Prompt Configs

| Path | Details |
| :--- | :--- |
| `tmux.conf` | Deployed to `~/.config/tmux/tmux.conf`. Prefix `C-a`, vi copy mode, `extended-keys on`, `repeat-time 1000`, repeatable prefix+arrow pane resize, Nord status bar, TPM plugins. |
| `alacritty/` | `alacritty.toml` (`IosevkaTerm Nerd Font DWM`, size `9.0`, `TERM=xterm-256color`), `active-theme.toml`, `keybinds.toml`, `nordic.toml`. |
| `ghostty/` | `config.ghostty` (`theme = dwm-dynamic`), `keybinds.ghostty`, `nordic.ghostty`, `themes/dwm-dynamic`. |
| `kitty/` | Kitty config, themes, and assets. |
| `illusi0n_mod.omp.json` | Oh My Posh v3 theme (OS icon, user, full path with `~/Github` icon, Python venv, git status/stash, `\n❯ `). Transient prompt is handled in Zsh by the `line-finish` `_my_transient` hook in `zsh/prompt.zsh` rather than oh-my-posh's `recursive-edit` wrapper. |
| `starship.toml` | Starship theme mirroring `illusi0n_mod.omp.json` (used by Bash and Termux; includes `Android`, `Arch`, and other `[os.symbols]`). |

## Git Shortcuts Quick Reference

- **Both Zsh and Bash (`functions-dev.*`):** `gcom "msg"` (`git add . && git commit -m "msg"`), `lazyg "msg"` (`gcom` + `git push`).
- **Zsh (`OMZP::git`):** `gcl` (clone `--recurse-submodules`), `ga` / `gaa` (add), `gc` / `gca` / `gcam` / `gcmsg` (commit), `gp` (push), `gl` (pull), `gst` / `gss` (status), `gd` / `gds` (diff), `glg` / `glog` (log), `gb` / `gba` (branch), `gco` / `gcb` (checkout), `gsw` (switch), `gm` (merge), `grb` (rebase), `grh` (reset), `gstp` (stash pop).

## Secrets Hygiene

Never commit secrets into this repo. Root `.gitignore` and module `.gitignore` files exclude:
- `system-admin/dotfiles/zsh/local.zsh`
- `system-admin/dotfiles/bash/local.bash`
- `system-admin/arch-install/config.json`
- `*.bak`, `*.tmp`, `.env`, `.env.local`
