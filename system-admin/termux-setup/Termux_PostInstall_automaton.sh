#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# Termux Post-Installation Automaton (hardened)
# Purpose: Bootstraps a fresh Termux environment with fun007 dotfiles & tools.
#
# Phases:
#   1. System update & essential tools
#   2. Git identity + SSH key (optional GitHub verification)
#   3. fun007 repo clone/update (SSH if verified, HTTPS otherwise)
#   4. Packages & tools (fzf, adb/fastboot, python, java, ...)
#   5. Config deployment (bash, starship, fastfetch, nano, nvim) with backups
#   6. Nerd Fonts (GitHub release assets, offline fallback)
#   7. Theme + finalisation
#
# Usage:
#   bash Termux_PostInstall_automaton.sh [options]
#   bash <(curl -fsSL https://raw.githubusercontent.com/fam007e/fun007/main/system-admin/termux-setup/Termux_PostInstall_automaton.sh)
#   Options: --no-fonts --no-java --no-ssh --yes --help  (see --help)
#
# Safe to re-run: every phase is idempotent and existing files are backed up
# to <file>.bak.<timestamp> before being replaced.
# ==============================================================================

set -Eeuo pipefail

# --- Configuration ------------------------------------------------------------
REPO_SSH="git@github.com:fam007e/fun007.git"
REPO_HTTPS="https://github.com/fam007e/fun007.git"
LOCAL_REPO="$HOME/dev/fun007"
DOT_DIR="$LOCAL_REPO/system-admin/dotfiles"
THEME_DIR="$LOCAL_REPO/system-admin/termux-setup/colors"
SSH_KEY="$HOME/.ssh/id_ed25519"
FONT_DIR="$HOME/.local/share/fonts"
DEFAULT_FONT="JetBrainsMono"
TS="$(date +%Y%m%d_%H%M%S)"

OPT_FONTS=true
OPT_JAVA=true
OPT_SSH=true
OPT_YES=false

SSH_VERIFIED=false
AGENT_STARTED=false
WARNINGS=()

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'
BLUE=$'\033[0;34m'; NC=$'\033[0m'

# --- Logging & error handling -------------------------------------------------
log()   { printf '%s[INFO]%s %s\n' "$GREEN" "$NC" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$YELLOW" "$NC" "$*" >&2; WARNINGS+=("$*"); }
error() { printf '%s[ERROR]%s %s\n' "$RED" "$NC" "$*" >&2; exit 1; }
banner(){ printf '\n%s==== %s ====%s\n' "$BLUE" "$*" "$NC"; }

on_err() {
    local code=$? line=$1
    printf '%s[ERROR]%s Command failed (exit %s) at line %s: %s\n' \
        "$RED" "$NC" "$code" "$line" "$BASH_COMMAND" >&2
    printf 'Fix the problem and re-run the script; completed steps are skipped.\n' >&2
}
trap 'on_err $LINENO' ERR

cleanup() {
    if $AGENT_STARTED && [[ -n "${SSH_AGENT_PID:-}" ]]; then
        ssh-agent -k >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF_USAGE'
Usage: bash Termux_PostInstall_automaton.sh [options]

  --no-fonts   Skip Nerd Font download (fonts bundled in the repo are still installed)
  --no-java    Skip OpenJDK
  --no-ssh     Skip SSH key setup (repo is cloned over HTTPS)
  --yes, -y    Accept defaults for every prompt (unattended)
  -h, --help   Show this help
EOF_USAGE
    exit 0
}

# --- Prompt helpers (always read from the terminal, even under curl | bash) ---
HAVE_TTY=false
{ : </dev/tty; } 2>/dev/null && HAVE_TTY=true

# ask <var> <prompt> [default]
ask() {
    local __var=$1 __prompt=$2 __default=${3:-} __reply=""
    if $OPT_YES || ! $HAVE_TTY; then
        __reply=$__default
    else
        if [[ -n "$__default" ]]; then
            read -rp "$__prompt [$__default]: " __reply </dev/tty || true
        else
            read -rp "$__prompt: " __reply </dev/tty || true
        fi
        [[ -z "$__reply" ]] && __reply=$__default
    fi
    printf -v "$__var" '%s' "$__reply"
}

# confirm <prompt> <default y|n>  -> returns 0 for yes
confirm() {
    local reply def=${2:-n}
    ask reply "$1 (y/n)" "$def"
    [[ "$reply" =~ ^[Yy] ]]
}

pause() {
    $OPT_YES && return 0
    $HAVE_TTY || return 0
    read -rp "$1" _ </dev/tty || true
}

# --- File helpers -------------------------------------------------------------
backup() {
    local f=$1
    if [[ -e "$f" || -L "$f" ]]; then
        mv -- "$f" "${f}.bak.${TS}"
        log "Backed up $f -> ${f}.bak.${TS}"
    fi
}

# install_file <src> <dst>: copy only when different, backing up the old file
install_file() {
    local src=$1 dst=$2
    if [[ ! -f "$src" ]]; then
        warn "Source missing, skipped: $src"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$dst")"
    if [[ -f "$dst" ]] && cmp -s -- "$src" "$dst"; then
        log "Up to date: $dst"
        return 0
    fi
    backup "$dst"
    cp -- "$src" "$dst"
    log "Installed: $dst"
}

# --- Package helpers ----------------------------------------------------------
APT_OPTS=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
export DEBIAN_FRONTEND=noninteractive

pkg_installed() { dpkg -s "$1" >/dev/null 2>&1; }

apt_update() {
    # pkg handles mirror selection; fall back to apt-get if pkg itself fails.
    pkg update -y >/dev/null 2>&1 || apt-get update || return 1
}

# install_required pkg...  : abort if any fails
install_required() {
    local missing=() p
    for p in "$@"; do pkg_installed "$p" || missing+=("$p"); done
    ((${#missing[@]})) || return 0
    log "Installing: ${missing[*]}"
    apt-get "${APT_OPTS[@]}" install "${missing[@]}" \
        || error "Failed to install required packages: ${missing[*]} (try 'termux-change-repo' to pick another mirror)"
}

# install_optional pkg...  : try as a batch, then one by one, warn on failures
install_optional() {
    local missing=() failed=() p
    for p in "$@"; do pkg_installed "$p" || missing+=("$p"); done
    ((${#missing[@]})) || return 0
    log "Installing: ${missing[*]}"
    if apt-get "${APT_OPTS[@]}" install "${missing[@]}"; then
        return 0
    fi
    warn "Batch install failed; retrying packages individually..."
    for p in "${missing[@]}"; do
        apt-get "${APT_OPTS[@]}" install "$p" || failed+=("$p")
    done
    if ((${#failed[@]})); then warn "Packages that could not be installed: ${failed[*]}"; fi
    return 0
}

# --- Clipboard (Termux:API app may be absent; termux-clipboard-set then hangs)
copy_to_clipboard() {
    command -v termux-clipboard-set >/dev/null 2>&1 || return 1
    timeout 5 termux-clipboard-set <"$1" 2>/dev/null
}

# --- Phase 0: Preflight -------------------------------------------------------
phase0_preflight() {
    [[ -n "${PREFIX:-}" && "$PREFIX" == *com.termux* ]] \
        || error "This script must be run inside Termux."
    [[ $EUID -ne 0 ]] || error "Do not run this script as root (tsu/sudo)."
    command -v apt-get >/dev/null 2>&1 || error "apt-get not found; Termux installation looks broken."
    if ! $HAVE_TTY && ! $OPT_YES; then
        warn "No terminal detected; continuing with defaults (as if --yes)."
        OPT_YES=true
    fi
}

# --- Phase 1: System Bootstrap ------------------------------------------------
phase1_bootstrap() {
    banner "Phase 1: System update & essential tools"
    touch "$HOME/.hushlogin"
    mkdir -p "$HOME/.termux" "$FONT_DIR" "$HOME/tmp" "$HOME/.config" "$HOME/dev"
    mkdir -p "$HOME/.ssh/agent"
    chmod 700 "$HOME/.ssh" "$HOME/.ssh/agent"

    log "Updating package lists..."
    apt_update || error "Package list update failed. Run 'termux-change-repo' and retry."

    log "Upgrading installed packages (keeping your existing config files)..."
    apt-get "${APT_OPTS[@]}" full-upgrade \
        || error "System upgrade failed. Run 'termux-change-repo' and retry."

    install_required git openssh curl wget ca-certificates termux-tools \
        unzip jq less ncurses-utils coreutils findutils grep sed gawk diffutils

    # termux-api (CLI) is useful even if the Termux:API app is missing.
    install_optional termux-api fontconfig fontconfig-utils mandoc

    log "Enabling extra repositories (root, x11, tur)..."
    install_optional root-repo x11-repo tur-repo
    apt_update || warn "Package list refresh after adding repos failed."
}

# --- Phase 2: Identity Setup --------------------------------------------------
setup_git_identity() {
    local name email cur_name cur_email
    cur_name=$(git config --global user.name 2>/dev/null || true)
    cur_email=$(git config --global user.email 2>/dev/null || true)

    if [[ -n "$cur_name" && -n "$cur_email" ]]; then
        log "Git identity already set: $cur_name <$cur_email>"
        GIT_EMAIL=$cur_email
    else
        while :; do
            ask name "GitHub username / display name" "$cur_name"
            [[ -n "$name" ]] && break
            $OPT_YES && { warn "No git user.name provided; skipping git identity."; break; }
            warn "Name cannot be empty."
        done
        while :; do
            ask email "GitHub email" "$cur_email"
            [[ "$email" == *@*.* ]] && break
            $OPT_YES && { warn "No valid git user.email provided; skipping."; email=""; break; }
            warn "Enter a valid email address."
        done
        [[ -n "$name"  ]] && git config --global user.name "$name"
        [[ -n "$email" ]] && git config --global user.email "$email"
        GIT_EMAIL=$email
    fi
    git config --global init.defaultBranch main
}

ensure_ssh_config() {
    local cfg="$HOME/.ssh/config" begin="# >>> fun007 github >>>" end="# <<< fun007 github <<<"
    touch "$cfg"; chmod 600 "$cfg"
    if grep -qF "$begin" "$cfg"; then
        return 0
    fi
    if grep -qiE '^[[:space:]]*Host[[:space:]].*github\.com' "$cfg"; then
        log "Existing 'Host github.com' entry found in ~/.ssh/config; leaving it untouched."
        return 0
    fi
    cat >>"$cfg" <<EOF

$begin
Host github.com
    HostName github.com
    User git
    IdentityFile $SSH_KEY
    IdentitiesOnly yes
    AddKeysToAgent yes
    StrictHostKeyChecking accept-new
$end
EOF
    log "Added github.com entry to ~/.ssh/config"
}

# OpenSSH >= 10.1 puts agent sockets in ~/.ssh/agent/ and fails if it is missing.
start_agent() {
    if [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
        local rc=0; ssh-add -l >/dev/null 2>&1 || rc=$?
        ((rc != 2)) && return 0          # 0 = has keys, 1 = running but empty
    fi
    mkdir -p "$HOME/.ssh/agent"; chmod 700 "$HOME/.ssh" "$HOME/.ssh/agent"
    if eval "$(ssh-agent -s)" >/dev/null 2>&1; then
        AGENT_STARTED=true; return 0
    fi
    local sock="${TMPDIR:-$PREFIX/tmp}/ssh-agent.$$.sock"
    if eval "$(ssh-agent -s -a "$sock")" >/dev/null 2>&1; then
        AGENT_STARTED=true; return 0
    fi
    return 1
}

test_github_ssh() {
    local out
    out=$(ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
        -T git@github.com 2>&1 || true)
    [[ "$out" == *"successfully authenticated"* ]]
}

phase2_git_ssh() {
    banner "Phase 2: Git & SSH identity"
    GIT_EMAIL=""
    setup_git_identity

    if ! $OPT_SSH; then
        log "--no-ssh given: skipping SSH key setup."
        return 0
    fi

    local has_pass=false
    if [[ -f "$SSH_KEY" ]]; then
        log "SSH key already exists: $SSH_KEY (reusing it)"
        [[ -f "$SSH_KEY.pub" ]] || ssh-keygen -y -f "$SSH_KEY" >"$SSH_KEY.pub"
        # A key that needs a passphrase cannot be read with an empty one.
        ssh-keygen -y -P "" -f "$SSH_KEY" >/dev/null 2>&1 || has_pass=true
    else
        local comment=${GIT_EMAIL:-"$(whoami)@termux"}
        if confirm "Protect the SSH key with a passphrase?" n; then
            has_pass=true
            ssh-keygen -t ed25519 -a 100 -C "$comment" -f "$SSH_KEY" </dev/tty
        else
            ssh-keygen -t ed25519 -a 100 -C "$comment" -f "$SSH_KEY" -N "" -q
        fi
        log "Generated $SSH_KEY"
    fi
    chmod 600 "$SSH_KEY"; chmod 644 "$SSH_KEY.pub"

    ensure_ssh_config

    if $has_pass; then
        if start_agent; then
            ssh-add "$SSH_KEY" </dev/tty || warn "Could not add key to agent; you may be asked for the passphrase again."
        else
            warn "Could not start ssh-agent; you will be asked for the passphrase when cloning."
        fi
    fi

    if test_github_ssh; then
        log "GitHub SSH authentication already works."
        SSH_VERIFIED=true
        return 0
    fi

    printf '\n%s============================================%s\n' "$BLUE" "$NC"
    echo "Add this public key to GitHub: https://github.com/settings/keys"
    printf '%s============================================%s\n' "$BLUE" "$NC"
    cat "$SSH_KEY.pub"
    echo
    if copy_to_clipboard "$SSH_KEY.pub"; then
        log "Public key copied to clipboard."
    else
        warn "Clipboard unavailable (install the Termux:API app for clipboard support). Copy the key above manually."
    fi

    if $OPT_YES; then
        log "Unattended mode: skipping GitHub verification; repo will be cloned over HTTPS."
        return 0
    fi

    while :; do
        pause "Press Enter once the key is added to GitHub..."
        if test_github_ssh; then
            log "GitHub SSH authentication verified."
            SSH_VERIFIED=true
            return 0
        fi
        warn "GitHub did not accept the key yet."
        confirm "Try again?" y || { log "Continuing without SSH; cloning over HTTPS."; return 0; }
    done
}

# --- Phase 3: Repository Cloning ----------------------------------------------
phase3_clone_repo() {
    banner "Phase 3: fun007 repository"
    local url=$REPO_HTTPS
    $SSH_VERIFIED && url=$REPO_SSH

    if [[ -d "$LOCAL_REPO/.git" ]]; then
        log "Repository exists at $LOCAL_REPO; updating..."
        if $SSH_VERIFIED; then
            git -C "$LOCAL_REPO" remote set-url origin "$REPO_SSH" || true
        fi
        if ! git -C "$LOCAL_REPO" pull --ff-only; then
            warn "Could not fast-forward $LOCAL_REPO (local changes or diverged). Using the existing checkout."
        fi
    else
        if [[ -e "$LOCAL_REPO" ]]; then
            warn "$LOCAL_REPO exists but is not a git repo."
            backup "$LOCAL_REPO"
        fi
        log "Cloning $url ..."
        if ! git clone "$url" "$LOCAL_REPO"; then
            if [[ "$url" != "$REPO_HTTPS" ]]; then
                warn "SSH clone failed; retrying over HTTPS."
                git clone "$REPO_HTTPS" "$LOCAL_REPO" || error "Failed to clone repository. Check network."
            else
                error "Failed to clone repository. Check network."
            fi
        fi
        # Clone over HTTPS for reliability, but push over SSH when it works.
        $SSH_VERIFIED && git -C "$LOCAL_REPO" remote set-url origin "$REPO_SSH"
    fi
    [[ -d "$DOT_DIR" ]] || error "Dotfiles directory not found in repo: $DOT_DIR"
}

# --- Phase 4: Package & Tool Installation -------------------------------------
phase4_install_tools() {
    banner "Phase 4: Development packages & tools"
    install_optional \
        bash-completion bat eza fastfetch starship fzf \
        neovim nano tmux fd ripgrep zoxide tree htop ncdu \
        python python-pip build-essential binutils clang make cmake pkg-config \
        freetype android-tools

    if $OPT_JAVA && ! pkg_installed openjdk-25 && ! pkg_installed openjdk-21; then
        log "Installing OpenJDK..."
        apt-get "${APT_OPTS[@]}" install openjdk-25 \
            || apt-get "${APT_OPTS[@]}" install openjdk-21 \
            || warn "OpenJDK could not be installed."
    fi

    if command -v python >/dev/null 2>&1 && python -m pip --version >/dev/null 2>&1; then
        log "Installing Python packages..."
        # Never upgrade pip itself on Termux: it breaks the packaged python-pip.
        python -m pip install --disable-pip-version-check requests beautifulsoup4 cython \
            || warn "pip install failed for some Python packages."
    else
        warn "python/pip unavailable; skipped Python packages."
    fi

    # fzf: packaged binary + bash integration. The bashrc sources ~/.fzf.bash.
    if command -v fzf >/dev/null 2>&1; then
        if [[ ! -f "$HOME/.fzf.bash" ]]; then
            cat >"$HOME/.fzf.bash" <<'EOF'
# fzf key bindings & completion (generated by Termux_PostInstall_automaton.sh)
if command -v fzf >/dev/null 2>&1; then
    eval "$(fzf --bash 2>/dev/null)" || {
        [[ -f "$PREFIX/share/fzf/key-bindings.bash" ]] && . "$PREFIX/share/fzf/key-bindings.bash"
        [[ -f "$PREFIX/share/fzf/completion.bash"   ]] && . "$PREFIX/share/fzf/completion.bash"
    }
fi
EOF
            log "Created ~/.fzf.bash"
        fi
    else
        warn "fzf not installed."
    fi

    # adb/fastboot now come from the official android-tools package
    # (replaces the third-party termux-adb-fastboot installer).
    command -v adb >/dev/null 2>&1 || warn "adb not available (android-tools failed to install)."
}

# --- Phase 5: Configuration Deployment ----------------------------------------
phase5_deploy_configs() {
    banner "Phase 5: Deploying configuration files"

    install_file "$DOT_DIR/bash/bashrc" "$HOME/.bashrc"
    mkdir -p "$HOME/.config/bash"
    for f in "$DOT_DIR/bash/"*.bash; do
        [[ -f "$f" ]] || continue
        install_file "$f" "$HOME/.config/bash/$(basename "$f")"
    done
    if [[ ! -e "$HOME/.config/bash/local.bash" && -f "$DOT_DIR/bash/local.bash.example" ]]; then
        cp "$DOT_DIR/bash/local.bash.example" "$HOME/.config/bash/local.bash"
        chmod 600 "$HOME/.config/bash/local.bash"
        log "Created ~/.config/bash/local.bash from template (chmod 600)"
    fi
    install_file "$DOT_DIR/starship.toml" "$HOME/.config/starship.toml"
    install_file "$DOT_DIR/tmux.conf" "$HOME/.config/tmux/tmux.conf"
    install_file "$DOT_DIR/fastfetch/ff_SAFE_config.jsonc" "$HOME/.config/fastfetch/config.jsonc"
    install_file "$DOT_DIR/fastfetch/ascii.txt" "$HOME/.config/fastfetch/ascii.txt"

    if [[ -f "$DOT_DIR/nanorc_SAFE" ]]; then
        local tmp
        tmp=$(mktemp)
        sed "s|/usr/share/nano/|$PREFIX/share/nano/|g" "$DOT_DIR/nanorc_SAFE" >"$tmp"
        install_file "$tmp" "$HOME/.nanorc"
        rm -f -- "$tmp"
    fi

    if [[ ! -d "$HOME/.config/nvim" ]]; then
        log "Cloning kickstart.nvim..."
        git clone --depth 1 https://github.com/nvim-lua/kickstart.nvim.git "$HOME/.config/nvim" \
            || warn "kickstart.nvim clone failed."
    else
        log "$HOME/.config/nvim already exists; leaving it untouched."
    fi
}

# --- Phase 6: Nerd Font Management --------------------------------------------
print_in_columns() {
    local items=("$@") width max=0 i j item
    width=$(tput cols 2>/dev/null || true)
    [[ "$width" =~ ^[0-9]+$ ]] || width=${COLUMNS:-80}
    for item in "${items[@]}"; do
        if ((${#item} > max)); then max=${#item}; fi
    done
    local colw=$((max + 6)) total=${#items[@]}
    local cols=$((width / colw))
    if ((cols < 1)); then cols=1; fi
    local rows=$(((total + cols - 1) / cols))
    for ((i = 0; i < rows; i++)); do
        for ((j = 0; j < cols; j++)); do
            local idx=$((i + j * rows))
            if ((idx < total)); then
                printf "%-${colw}s" "$((idx + 1)). ${items[idx]}"
            fi
        done
        printf '\n'
    done
}

FONT_TAG=""
FONTS=()
fetch_font_list() {
    local json
    json=$(curl -fsSL --connect-timeout 10 --max-time 30 \
        -H "Accept: application/vnd.github+json" \
        "https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest" 2>/dev/null) || return 1
    FONT_TAG=$(jq -r '.tag_name // empty' <<<"$json")
    mapfile -t FONTS < <(jq -r '.assets[].name | select(endswith(".zip")) | sub("\\.zip$"; "")' <<<"$json" | sort -f)
    [[ -n "$FONT_TAG" && ${#FONTS[@]} -gt 0 ]]
}

download_font() {
    local font=$1 url zip dest
    if [[ -n "$FONT_TAG" ]]; then
        url="https://github.com/ryanoasis/nerd-fonts/releases/download/${FONT_TAG}/${font}.zip"
    else
        url="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/${font}.zip"
    fi
    zip="$HOME/tmp/${font}.zip"
    dest="$FONT_DIR/$font"
    log "Downloading $font..."
    if ! curl -fL --progress-bar --retry 3 --connect-timeout 15 -o "$zip" "$url"; then
        rm -f -- "$zip"
        warn "Download failed: $font"
        return 1
    fi
    mkdir -p "$dest"
    if ! unzip -oq "$zip" -d "$dest"; then
        warn "Could not extract $font"
        rm -f -- "$zip"
        return 1
    fi
    rm -f -- "$zip"
    # Keep only font files.
    find "$dest" -type f ! -iname '*.ttf' ! -iname '*.otf' -delete
}

choose_termux_font() {
    local candidates=() choice
    # Your own patched fonts come first so they are the default choice.
    mapfile -t candidates < <(find "$FONT_DIR/patched" -type f -iname '*Regular.ttf' 2>/dev/null | sort)
    mapfile -t -O "${#candidates[@]}" candidates < <(find "$FONT_DIR" -type f -iname '*NerdFontMono-Regular.ttf' -not -path "$FONT_DIR/patched/*" 2>/dev/null | sort)
    ((${#candidates[@]})) || mapfile -t candidates < <(find "$FONT_DIR" -type f -iname '*NerdFont*-Regular.ttf' 2>/dev/null | sort)
    ((${#candidates[@]})) || mapfile -t candidates < <(find "$FONT_DIR" -type f -iname '*.ttf' 2>/dev/null | sort)

    if ((${#candidates[@]} == 0)); then
        warn "No TTF fonts found; Termux font unchanged."
        return 0
    fi

    local pick=${candidates[0]}
    if ((${#candidates[@]} > 1)) && ! $OPT_YES; then
        echo "Choose the Termux terminal font:"
        local names=() c
        for c in "${candidates[@]}"; do names+=("$(basename "$c" .ttf)"); done
        print_in_columns "${names[@]}"
        while :; do
            ask choice "Font number" "1"
            if [[ "$choice" =~ ^[0-9]+$ ]] && ((choice >= 1 && choice <= ${#candidates[@]})); then
                pick=${candidates[choice - 1]}
                break
            fi
            warn "Invalid choice: $choice"
        done
    fi

    if [[ -f "$HOME/.termux/font.ttf" ]] && cmp -s "$pick" "$HOME/.termux/font.ttf"; then
        log "Termux font already set to $(basename "$pick")"
        return 0
    fi
    backup "$HOME/.termux/font.ttf"
    cp -- "$pick" "$HOME/.termux/font.ttf"
    log "Termux font set to $(basename "$pick")"
}

phase6_fonts() {
    banner "Phase 6: Nerd Fonts"
    mkdir -p "$FONT_DIR" "$HOME/tmp"

    # Fonts bundled in the repo (offline-safe): patched-fonts/ and the legacy Meslo file.
    local f
    if [[ -d "$DOT_DIR/patched-fonts" ]]; then
        while IFS= read -r f; do
            install_file "$f" "$FONT_DIR/patched/$(basename "$f")"
        done < <(find "$DOT_DIR/patched-fonts" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.otf' \) | sort)
    fi
    if [[ -f "$DOT_DIR/MesloLGSNerdFontMono-Regular.ttf" ]]; then
        install_file "$DOT_DIR/MesloLGSNerdFontMono-Regular.ttf" "$FONT_DIR/Meslo/MesloLGSNerdFontMono-Regular.ttf"
    fi

    if $OPT_FONTS; then
        local selected=() selection sel
        if fetch_font_list; then
            log "Nerd Fonts $FONT_TAG: ${#FONTS[@]} fonts available."
        else
            warn "Could not query GitHub (offline or API rate-limited). Offering a short list."
            FONTS=(CascadiaCode FiraCode Hack JetBrainsMono Meslo SourceCodePro UbuntuMono)
        fi

        if $OPT_YES; then
            selected=("$DEFAULT_FONT")
        else
            print_in_columns "${FONTS[@]}"
            echo "${BLUE}Enter numbers and/or names separated by spaces, 'all', 'list', or 'none'.${NC}"
            while :; do
                ask selection "Selection" "$DEFAULT_FONT"
                case "$selection" in
                    none) break ;;
                    list) print_in_columns "${FONTS[@]}"; continue ;;
                    all)
                        if confirm "Download ALL ${#FONTS[@]} fonts (several GB)?" n; then
                            selected=("${FONTS[@]}"); break
                        fi
                        continue ;;
                esac
                local valid=true f match
                selected=()
                for sel in $selection; do
                    match=""
                    if [[ "$sel" =~ ^[0-9]+$ ]]; then
                        if ((sel >= 1 && sel <= ${#FONTS[@]})); then match=${FONTS[sel - 1]}; fi
                    else
                        for f in "${FONTS[@]}"; do
                            if [[ "${f,,}" == "${sel,,}" ]]; then match=$f; break; fi
                        done
                    fi
                    if [[ -z "$match" ]]; then
                        warn "Invalid selection: $sel"; valid=false; break
                    fi
                    selected+=("$match")
                done
                if $valid && ((${#selected[@]})); then break; fi
            done
        fi

        local font
        for font in "${selected[@]}"; do
            download_font "$font" || true
        done
    else
        log "--no-fonts given: skipping downloads."
    fi

    if command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f "$FONT_DIR" >/dev/null 2>&1 || warn "fc-cache failed."
    fi

    choose_termux_font
}

# --- Phase 7: Visual Customization & Finalization ----------------------------
phase7_finalize() {
    banner "Phase 7: Theme & finalisation"

    local themes=() default_theme="$DOT_DIR/termux/colors.properties_tmx" choice
    if [[ -d "$THEME_DIR" ]]; then
        mapfile -t themes < <(find "$THEME_DIR" -maxdepth 1 -type f -name '*.properties' | sort)
    fi

    if ((${#themes[@]})) && ! $OPT_YES; then
        echo "Available themes:"
        local names=("fun007 default" ) t
        for t in "${themes[@]}"; do names+=("$(basename "$t" .properties)"); done
        # Display with 0 = fun007 default.
        printf '  0. %s\n' "${names[0]}"
        print_in_columns "${names[@]:1}"
        echo "  k. keep current"
        while :; do
            ask choice "Select theme" "0"
            if [[ "$choice" == k ]]; then
                log "Keeping current theme."; break
            elif [[ "$choice" == 0 ]]; then
                install_file "$default_theme" "$HOME/.termux/colors.properties"; break
            elif [[ "$choice" =~ ^[0-9]+$ ]] && ((choice >= 1 && choice <= ${#themes[@]})); then
                install_file "${themes[choice - 1]}" "$HOME/.termux/colors.properties"; break
            fi
            warn "Invalid choice: $choice"
        done
    else
        install_file "$default_theme" "$HOME/.termux/colors.properties"
    fi

    if command -v termux-reload-settings >/dev/null 2>&1; then termux-reload-settings || true; fi

    banner "Done"
    log "Setup complete. Restart Termux (or run: exec bash) to load the new shell config."
    if ((${#WARNINGS[@]})); then
        printf '%sWarnings during setup:%s\n' "$YELLOW" "$NC"
        printf '  - %s\n' "${WARNINGS[@]}"
    fi
    echo "Tips:"
    echo "  - Run 'termux-setup-storage' to access shared storage."
    echo "  - Clipboard/notifications need the Termux:API app (F-Droid/GitHub build matching Termux)."
    echo "  - For a persistent ssh-agent add to ~/.bashrc: . \"\$PREFIX/libexec/source-ssh-agent.sh\""
}

# --- Main ---------------------------------------------------------------------
main() {
    while (($#)); do
        case "$1" in
            --no-fonts) OPT_FONTS=false ;;
            --no-java)  OPT_JAVA=false ;;
            --no-ssh)   OPT_SSH=false ;;
            --yes|-y)   OPT_YES=true ;;
            -h|--help)  usage ;;
            *) error "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done

    phase0_preflight
    phase1_bootstrap
    phase2_git_ssh
    phase3_clone_repo
    phase4_install_tools
    phase5_deploy_configs
    phase6_fonts
    phase7_finalize
}

main "$@"
