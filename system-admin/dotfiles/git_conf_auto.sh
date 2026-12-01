#!/usr/bin/env bash
# ==============================================================================
# git_conf_auto.sh — Git identity + GitHub SSH key setup (hardened)
#
# Works on: Arch Linux (and derivatives), Termux, Debian/Ubuntu, Fedora,
#           openSUSE, macOS. Safe to re-run.
#
# What it does:
#   1. Installs missing dependencies (git, openssh, clipboard tool)
#   2. Sets git user.name / user.email / init.defaultBranch
#   3. Creates (or reuses) an SSH key — Ed25519 default, RSA-4096 optional
#   4. Adds a managed github.com block to ~/.ssh/config so custom key names work
#   5. Starts ssh-agent and loads the key when it has a passphrase
#      (handles the OpenSSH >= 10.1 ~/.ssh/agent socket directory)
#   6. Optionally enables SSH commit signing
#   7. Copies the public key to the clipboard and verifies GitHub access
#
# Usage: ./git_conf_auto.sh [-h|--help]
# ==============================================================================

set -Eeuo pipefail

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'
BLUE=$'\033[0;34m'; NC=$'\033[0m'

log()   { printf '%s[INFO]%s %s\n' "$GREEN" "$NC" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$YELLOW" "$NC" "$*" >&2; }
error() { printf '%s[ERROR]%s %s\n' "$RED" "$NC" "$*" >&2; exit 1; }

trap 'printf "%s[ERROR]%s Failed at line %s: %s\n" "$RED" "$NC" "$LINENO" "$BASH_COMMAND" >&2' ERR

usage() {
    cat <<'EOF'
Usage: git_conf_auto.sh

Interactive setup of git identity and a GitHub SSH key.
Re-running is safe: existing keys are reused or backed up, never silently
overwritten, and the ~/.ssh/config block is managed idempotently.
EOF
    exit 0
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && usage
[[ $EUID -ne 0 ]] || error "Run as your normal user, not root (keys would land in /root/.ssh)."
{ : </dev/tty; } 2>/dev/null || error "An interactive terminal is required."

TS="$(date +%Y%m%d_%H%M%S)"
SSH_DIR="$HOME/.ssh"
SSH_CFG="$SSH_DIR/config"
CFG_BEGIN="# >>> git_conf_auto github >>>"
CFG_END="# <<< git_conf_auto github <<<"
AGENT_STARTED=false

# Kill an agent we started ourselves: its env vars die with this script anyway,
# and AddKeysToAgent reloads the key into your session agent on first use.
cleanup() {
    if $AGENT_STARTED && [[ -n "${SSH_AGENT_PID:-}" ]]; then
        ssh-agent -k >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

# --- Prompt helpers -----------------------------------------------------------
ask() {   # ask <var> <prompt> [default]
    local __var=$1 __prompt=$2 __default=${3:-} __reply=""
    if [[ -n "$__default" ]]; then
        read -rp "$__prompt [$__default]: " __reply </dev/tty || true
    else
        read -rp "$__prompt: " __reply </dev/tty || true
    fi
    [[ -z "$__reply" ]] && __reply=$__default
    printf -v "$__var" '%s' "$__reply"
}

confirm() {   # confirm <prompt> [default y|n]
    local reply
    while :; do
        ask reply "$1 (y/n)" "${2:-n}"
        case "$reply" in
            [Yy]*) return 0 ;;
            [Nn]*) return 1 ;;
            *) warn "Please answer y or n." ;;
        esac
    done
}

# --- Platform detection -------------------------------------------------------
detect_platform() {
    if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *com.termux* ]]; then
        PLATFORM=termux
    elif [[ "$(uname -s)" == Darwin ]]; then
        PLATFORM=macos
    elif [[ -r /etc/os-release ]]; then
        local id="" id_like=""
        # shellcheck disable=SC1091
        id=$(. /etc/os-release; echo "${ID:-}")
        # shellcheck disable=SC1091
        id_like=$(. /etc/os-release; echo "${ID_LIKE:-}")
        case " $id $id_like " in
            *" arch "*)                    PLATFORM=arch ;;
            *" debian "*|*" ubuntu "*)     PLATFORM=debian ;;
            *" fedora "*|*" rhel "*)       PLATFORM=fedora ;;
            *" suse "*|*" opensuse "*)     PLATFORM=suse ;;
            *)                             PLATFORM=linux ;;
        esac
    else
        PLATFORM=linux
    fi
    log "Platform: $PLATFORM"
}

SUDO=""
need_sudo() {
    [[ $PLATFORM == termux || $PLATFORM == macos ]] && return 0
    command -v sudo >/dev/null 2>&1 || error "sudo not found; install the missing packages manually."
    SUDO=sudo
}

# install_pkgs <pkg...>: platform package manager, with confirmation
install_pkgs() {
    (($#)) || return 0
    confirm "Install missing packages: $*?" y || return 1
    need_sudo
    case $PLATFORM in
        termux) pkg install -y "$@" ;;
        arch)   $SUDO pacman -S --needed --noconfirm "$@" ;;
        debian) $SUDO apt-get update && $SUDO apt-get install -y "$@" ;;
        fedora) $SUDO dnf install -y "$@" ;;
        suse)   $SUDO zypper --non-interactive install "$@" ;;
        macos)
            command -v brew >/dev/null 2>&1 || { warn "Homebrew not found."; return 1; }
            brew install "$@" ;;
        *) warn "Unknown package manager. Install manually: $*"; return 1 ;;
    esac
}

# --- 1. Dependencies ----------------------------------------------------------
ensure_dependencies() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=(git)
    if ! command -v ssh-keygen >/dev/null 2>&1 || ! command -v ssh >/dev/null 2>&1; then
        case $PLATFORM in
            debian) missing+=(openssh-client) ;;
            fedora) missing+=(openssh-clients) ;;
            macos)  ;;  # ships with macOS
            *)      missing+=(openssh) ;;
        esac
    fi
    if ((${#missing[@]})); then
        install_pkgs "${missing[@]}" || error "Required tools missing: ${missing[*]}"
    fi
    # shellcheck disable=SC2015
    command -v git >/dev/null 2>&1 && command -v ssh-keygen >/dev/null 2>&1 \
        || error "git/ssh-keygen still unavailable."
}

# Clipboard: returns the command to use via CLIP_CMD (array), optional
CLIP_CMD=()
detect_clipboard() {
    CLIP_CMD=()
    case $PLATFORM in
        termux)
            command -v termux-clipboard-set >/dev/null 2>&1 && CLIP_CMD=(timeout 5 termux-clipboard-set) ;;
        macos)
            CLIP_CMD=(pbcopy) ;;
        *)
            if [[ -n "${WAYLAND_DISPLAY:-}" ]] && command -v wl-copy >/dev/null 2>&1; then
                CLIP_CMD=(wl-copy)
            elif [[ -n "${DISPLAY:-}" ]] && command -v xclip >/dev/null 2>&1; then
                CLIP_CMD=(xclip -selection clipboard)
            elif [[ -n "${DISPLAY:-}" ]] && command -v xsel >/dev/null 2>&1; then
                CLIP_CMD=(xsel --clipboard --input)
            fi ;;
    esac
}

ensure_clipboard() {
    detect_clipboard
    ((${#CLIP_CMD[@]})) && return 0
    local pkg=""
    case $PLATFORM in
        termux) pkg=termux-api ;;
        arch|debian|fedora|suse)
            if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then pkg=wl-clipboard
            elif [[ -n "${DISPLAY:-}" ]]; then pkg=xclip
            fi ;;
    esac
    if [[ -n "$pkg" ]]; then
        install_pkgs "$pkg" || true
        detect_clipboard
    fi
    ((${#CLIP_CMD[@]})) || log "No clipboard tool available (e.g. TTY/SSH session); the key will be printed instead."
}

# --- 2. Git identity ----------------------------------------------------------
setup_git_identity() {
    local name email
    name=$(git config --global user.name 2>/dev/null || true)
    email=$(git config --global user.email 2>/dev/null || true)

    while :; do
        ask name "Git user name (shown on commits)" "$name"
        [[ -n "$name" ]] && break
        warn "Name cannot be empty."
    done
    while :; do
        ask email "GitHub email address" "$email"
        [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] && break
        warn "Enter a valid email address."
    done

    git config --global user.name "$name"
    git config --global user.email "$email"
    git config --global init.defaultBranch main
    GIT_EMAIL=$email
    log "Git identity: $name <$email>"
}

# --- 3. SSH key ---------------------------------------------------------------
KEY_PATH=""
KEY_HAS_PASS=false

setup_ssh_key() {
    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"

    local key_type key_algo key_name
    echo "SSH key type:"
    echo "  1. Ed25519 (recommended)"
    echo "  2. RSA 4096 (legacy systems only)"
    while :; do
        ask key_type "Choice" "1"
        case "$key_type" in
            1) key_algo=ed25519; break ;;
            2) key_algo=rsa; break ;;
            *) warn "Enter 1 or 2." ;;
        esac
    done

    while :; do
        ask key_name "Key file name in ~/.ssh" "id_${key_algo}"
        if [[ "$key_name" == */* || "$key_name" == .* || -z "$key_name" ]]; then
            warn "Use a plain file name (no slashes, not starting with a dot)."
            continue
        fi
        KEY_PATH="$SSH_DIR/$key_name"
        [[ "$KEY_PATH" == *.pub ]] && { warn "Do not include .pub"; continue; }

        if [[ -f "$KEY_PATH" ]]; then
            echo "Key $KEY_PATH already exists:"
            echo "  1. Reuse it"
            echo "  2. Back it up and create a new one"
            echo "  3. Choose a different name"
            local c
            ask c "Choice" "1"
            case "$c" in
                1)
                    [[ -f "$KEY_PATH.pub" ]] || ssh-keygen -y -f "$KEY_PATH" >"$KEY_PATH.pub"
                    ssh-keygen -y -P "" -f "$KEY_PATH" >/dev/null 2>&1 || KEY_HAS_PASS=true
                    log "Reusing $KEY_PATH"
                    return 0 ;;
                2)
                    mv -- "$KEY_PATH" "$KEY_PATH.bak.$TS"
                    [[ -f "$KEY_PATH.pub" ]] && mv -- "$KEY_PATH.pub" "$KEY_PATH.pub.bak.$TS"
                    log "Backed up old key to $KEY_PATH.bak.$TS"
                    break ;;
                *) continue ;;
            esac
        else
            break
        fi
    done

    local args=(-t "$key_algo" -C "$GIT_EMAIL" -f "$KEY_PATH")
    [[ $key_algo == rsa ]] && args+=(-b 4096)
    [[ $key_algo == ed25519 ]] && args+=(-a 100)

    # Decide on the passphrase BEFORE generating (ssh-keygen prompts for it).
    if confirm "Protect the key with a passphrase? (recommended on shared/desktop machines)" y; then
        KEY_HAS_PASS=true
        ssh-keygen "${args[@]}" </dev/tty
    else
        ssh-keygen "${args[@]}" -N "" -q
    fi
    chmod 600 "$KEY_PATH"
    chmod 644 "$KEY_PATH.pub"
    log "Created $KEY_PATH"
}

# --- 4. ~/.ssh/config ---------------------------------------------------------
setup_ssh_config() {
    touch "$SSH_CFG"
    chmod 600 "$SSH_CFG"

    # Remove our previous managed block (idempotent re-runs / key changes).
    if grep -qF "$CFG_BEGIN" "$SSH_CFG"; then
        local tmp
        tmp=$(mktemp)
        awk -v b="$CFG_BEGIN" -v e="$CFG_END" '
            $0 == b {skip=1; next}
            $0 == e {skip=0; eatblank=1; next}
            eatblank && /^[[:space:]]*$/ {eatblank=0; next}
            {eatblank=0}
            !skip' "$SSH_CFG" >"$tmp"
        cat "$tmp" >"$SSH_CFG"
        rm -f -- "$tmp"
    fi

    if grep -qiE '^[[:space:]]*Host[[:space:]]+([^#]*[[:space:]])?github\.com([[:space:]]|$)' "$SSH_CFG"; then
        warn "$SSH_CFG already has its own 'Host github.com' entry; not adding another."
        warn "Make sure it contains: IdentityFile $KEY_PATH"
        return 0
    fi

    local tmp
    tmp=$(mktemp)
    # Prepend so it wins over any later 'Host *' defaults (first match wins in ssh).
    {
        echo "$CFG_BEGIN"
        echo "Host github.com"
        echo "    HostName github.com"
        echo "    User git"
        echo "    IdentityFile $KEY_PATH"
        echo "    IdentitiesOnly yes"
        echo "    AddKeysToAgent yes"
        if [[ $PLATFORM == macos ]]; then
            echo "    IgnoreUnknown UseKeychain"
            echo "    UseKeychain yes"
        fi
        echo "$CFG_END"
        echo
        cat "$SSH_CFG"
    } >"$tmp"
    cat "$tmp" >"$SSH_CFG"
    rm -f -- "$tmp"
    log "Updated ~/.ssh/config (github.com -> $(basename "$KEY_PATH"))"
}

# --- 5. ssh-agent -------------------------------------------------------------
agent_running() {
    [[ -n "${SSH_AUTH_SOCK:-}" ]] || return 1
    local rc=0
    ssh-add -l >/dev/null 2>&1 || rc=$?
    ((rc != 2))     # 0 = has keys, 1 = no keys, 2 = cannot connect
}

start_agent() {
    agent_running && return 0
    # OpenSSH >= 10.1 creates sockets under ~/.ssh/agent/ and fails if it is missing.
    mkdir -p "$SSH_DIR/agent"
    chmod 700 "$SSH_DIR/agent"
    if eval "$(ssh-agent -s)" >/dev/null 2>&1 && agent_running; then
        AGENT_STARTED=true; return 0
    fi
    local sock="${TMPDIR:-/tmp}/ssh-agent-${UID}-$$.sock"
    if eval "$(ssh-agent -s -a "$sock")" >/dev/null 2>&1 && agent_running; then
        AGENT_STARTED=true; return 0
    fi
    return 1
}

setup_agent() {
    $KEY_HAS_PASS || { log "Key has no passphrase; ssh-agent not needed."; return 0; }

    if start_agent; then
        if [[ $PLATFORM == macos ]]; then
            ssh-add --apple-use-keychain "$KEY_PATH" </dev/tty || ssh-add "$KEY_PATH" </dev/tty || warn "ssh-add failed."
        else
            ssh-add "$KEY_PATH" </dev/tty || warn "ssh-add failed."
        fi
    else
        warn "Could not start ssh-agent; you will be asked for the passphrase on each use."
    fi

    # Persistent agent advice (env vars from this script die when it exits).
    case $PLATFORM in
        arch|fedora|debian|suse|linux)
            if command -v systemctl >/dev/null 2>&1 \
               && systemctl --user cat ssh-agent.service >/dev/null 2>&1; then
                if confirm "Enable the systemd user ssh-agent service for future sessions?" y; then
                    systemctl --user enable --now ssh-agent.service || warn "Could not enable ssh-agent.service."
                    local envd="$HOME/.config/environment.d"
                    # shellcheck disable=SC2016
                    local envline='SSH_AUTH_SOCK=${XDG_RUNTIME_DIR}/ssh-agent.socket'
                    if [[ -L "$envd" ]]; then
                        # Symlinked into a dotfiles repo: don't write untracked files there.
                        warn "$envd is a symlink (dotfiles repo). Add this line to a .conf file in it:"
                        warn "  $envline"
                    else
                        mkdir -p "$envd"
                        local envf="$envd/ssh_auth_socket.conf"
                        grep -qs SSH_AUTH_SOCK "$envf" || echo "$envline" >"$envf"
                        log "SSH_AUTH_SOCK set in $envf (applies after re-login)."
                    fi
                    log "ssh-agent.service enabled."
                fi
            else
                log "Tip: start an agent from your shell rc, e.g.  eval \"\$(ssh-agent -s)\" >/dev/null"
                log "     (AddKeysToAgent yes in ~/.ssh/config will load the key on first use)."
            fi ;;
        termux)
            log "Tip: add to ~/.bashrc for a persistent agent:  . \"\$PREFIX/libexec/source-ssh-agent.sh\"" ;;
    esac
}

# --- 6. Optional commit signing -----------------------------------------------
setup_signing() {
    local cur_fmt cur_key
    cur_fmt=$(git config --global gpg.format 2>/dev/null || true)
    cur_key=$(git config --global user.signingkey 2>/dev/null || true)
    if [[ "$cur_fmt" == ssh && -n "$cur_key" && "$cur_key" != "$KEY_PATH.pub" ]]; then
        warn "Commits are currently signed with $cur_key (not the key just set up)."
    fi
    confirm "Sign git commits with this SSH key? (requires git >= 2.34)" n || return 0
    local signers="$HOME/.config/git/allowed_signers"
    mkdir -p "$(dirname "$signers")"
    local line
    line="$GIT_EMAIL $(cut -d' ' -f1,2 "$KEY_PATH.pub")"
    touch "$signers"
    grep -qxF "$line" "$signers" || echo "$line" >>"$signers"
    git config --global gpg.format ssh
    git config --global user.signingkey "$KEY_PATH.pub"
    git config --global gpg.ssh.allowedSignersFile "$signers"
    git config --global commit.gpgsign true
    git config --global tag.gpgsign true
    log "Commit signing enabled. Also add the key on GitHub as a *Signing Key*."
}

# --- 7. Clipboard + GitHub verification ---------------------------------------
test_github() {
    local out
    out=$(ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
              -T git@github.com </dev/tty 2>&1 || true)
    if [[ "$out" == *"successfully authenticated"* ]]; then
        log "$(grep -o 'Hi [^!]*!' <<<"$out" || echo 'Authenticated') GitHub SSH works."
        return 0
    fi
    warn "GitHub said: ${out:-no response}"
    return 1
}

copy_and_verify() {
    echo
    printf '%s============================================%s\n' "$BLUE" "$NC"
    echo "Add this key at: https://github.com/settings/ssh/new"
    printf '%s============================================%s\n' "$BLUE" "$NC"
    cat "$KEY_PATH.pub"
    echo
    if ((${#CLIP_CMD[@]})) && "${CLIP_CMD[@]}" <"$KEY_PATH.pub" 2>/dev/null; then
        log "Public key copied to clipboard."
    else
        log "Copy the key above manually."
    fi

    if test_github 2>/dev/null; then
        return 0
    fi

    while :; do
        read -rp "Press Enter after adding the key to GitHub (or type 'skip'): " r </dev/tty || r=skip
        [[ "$r" == skip ]] && { warn "Skipped verification. Test later with: ssh -T git@github.com"; return 0; }
        test_github && return 0
        warn "Not authenticated yet. Check the key was saved as an *Authentication Key*."
    done
}

# --- Main ---------------------------------------------------------------------
main() {
    detect_platform
    ensure_dependencies
    ensure_clipboard
    setup_git_identity
    setup_ssh_key
    setup_ssh_config
    setup_agent
    setup_signing
    copy_and_verify
    log "Done. Git + SSH setup complete."
}

main "$@"
