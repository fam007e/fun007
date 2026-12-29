# functions-dev.bash : git helpers, password generator, ISO download/flash

gcom() { git add . && git commit -m "$1"; }
lazyg() { git add . && git commit -m "$1" && git push; }

passwdGEN() {
    local script="${FUN007_DIR:-$HOME/Github/fun007}/security/password-gen/passwd_gen.py"
    if [[ ! -f $script ]]; then
        printf 'Error: Password generator script not found at %s\n' "$script" >&2
        return 1
    fi
    python3 "$script" "$@" | awk '/^Generated Password:/ { print $3 }'
    echo
}

# dwn_iso : download latest Arch and Tails ISOs, verify them, prune old versions.
# Needs iso_verify (iso-verify.bash).
dwn_iso() {
    local iso_dir="${ISO_DIR:-$HOME/Downloads/ISO}"
    local rc=0 cmd

    for cmd in curl gpg grep sort; do
        command -v "$cmd" >/dev/null 2>&1 || { printf 'Missing required command: %s\n' "$cmd" >&2; return 1; }
    done
    declare -F iso_verify >/dev/null || { printf 'iso_verify not loaded: source iso-verify.bash first.\n' >&2; return 1; }
    mkdir -p "$iso_dir" || return 1

    local -a arch_mirrors=(
        "https://mirror.rackspace.com/archlinux/iso/latest/"
        "https://geo.mirror.pkgbuild.com/iso/latest/"
    )
    local tails_url_base="https://mirrors.edge.kernel.org/tails/stable/"

    _dl() {
        local url=$1 dest=$2 quiet=${3:-}
        local -a opts=(-fL --retry 3 --retry-delay 2)
        if [[ -n $quiet ]]; then opts+=(-sS); else opts+=(--progress-bar); fi
        if curl "${opts[@]}" -o "$dest.part" "$url"; then
            command mv -f -- "$dest.part" "$dest"
        else
            command rm -f -- "$dest.part"
            return 1
        fi
    }

    _prune_old() {
        local pattern=$1 keep=$2 f b
        local prev_nullglob
        prev_nullglob=$(shopt -p nullglob)
        shopt -s nullglob
        # shellcheck disable=SC2086
        for f in "$iso_dir"/$pattern; do
            b=$(basename -- "$f")
            [[ $b == "$keep" ]] && continue
            printf 'Removing old ISO: %s\n' "$b"
            command rm -f -- "$f" "$f.sig" "$f.unverified"
        done
        eval "$prev_nullglob"
    }

    _on_verify_fail() {
        local f=$1 b
        b=$(basename -- "$f")
        if (( ${_ISOV_NOKEY:-0} )); then
            printf 'Signing key not found in keyring. NOT verified.\n'
            printf 'Kept as %s.unverified. Check the key against the project'\''s site before using it.\n' "$b"
            command mv -f -- "$f" "$f.unverified"
        else
            printf 'Verification failed, removing %s\n' "$b"
            command rm -f -- "$f" "$f.sig"
        fi
    }

    _download_arch_iso() {
        local ver="" base src="" iso_filename
        for base in "${arch_mirrors[@]}"; do
            ver=$(curl -fsL --retry 2 "$base" \
                | grep -oP 'archlinux-\K[0-9]{4}\.[0-9]{2}\.[0-9]{2}(?=-x86_64\.iso)' \
                | sort -Vu | tail -n 1)
            [[ -n $ver ]] && break
        done
        [[ -z $ver ]] && { printf 'Could not detect Arch ISO version.\n' >&2; return 1; }

        iso_filename="archlinux-${ver}-x86_64.iso"
        if [[ -f "$iso_dir/$iso_filename" ]]; then
            printf 'Arch ISO is already the latest version: %s\n' "$iso_filename"
            return 0
        fi

        printf 'Downloading latest Arch Linux ISO: %s\n' "$iso_filename"
        command rm -f -- "$iso_dir/$iso_filename.unverified"

        for base in "${arch_mirrors[@]}"; do
            if _dl "${base}${iso_filename}" "$iso_dir/$iso_filename"; then
                src=$base
                break
            fi
            printf 'Mirror failed: %s\n' "$base"
        done
        [[ -z $src ]] && { printf 'Download failed on all mirrors.\n' >&2; return 1; }

        _dl "${src}sha256sums.txt"      "$iso_dir/sha256sums.txt"      quiet || printf 'Warning: sha256sums.txt not downloaded\n'
        _dl "${src}b2sums.txt"          "$iso_dir/b2sums.txt"          quiet || printf 'Warning: b2sums.txt not downloaded\n'
        _dl "${src}${iso_filename}.sig" "$iso_dir/${iso_filename}.sig" quiet || printf 'Warning: signature not downloaded\n'

        gpg --quiet --auto-key-locate clear,wkd --locate-external-key pierre@archlinux.org &>/dev/null \
            || printf 'Warning: could not refresh Arch signing key; using keyring copy.\n'

        iso_verify "$iso_dir/$iso_filename" || {
            _on_verify_fail "$iso_dir/$iso_filename"
            return 1
        }
        _prune_old 'archlinux-*-x86_64.iso' "$iso_filename"
    }

    _download_tails_iso() {
        printf 'Fetching latest Tails version...\n'
        local ver iso_filename version_dir
        ver=$(curl -fsL --retry 2 "$tails_url_base" \
            | grep -oP 'tails-amd64-\K[0-9]+\.[0-9]+(\.[0-9]+)?(?=/)' | sort -Vu | tail -n 1)
        [[ -z $ver ]] && { printf 'Could not detect Tails version.\n' >&2; return 1; }

        iso_filename="tails-amd64-${ver}.iso"
        version_dir="${tails_url_base}tails-amd64-${ver}/"
        printf 'Latest Tails version detected: %s\n' "$ver"

        if [[ -f "$iso_dir/$iso_filename" ]]; then
            printf 'Tails ISO is already the latest version: %s\n' "$iso_filename"
            return 0
        fi

        printf 'Downloading Tails ISO: %s\n' "$iso_filename"
        command rm -f -- "$iso_dir/$iso_filename.unverified"

        _dl "${version_dir}${iso_filename}" "$iso_dir/$iso_filename" || { printf 'ISO download failed.\n' >&2; return 1; }
        _dl "${version_dir}${iso_filename}.sig" "$iso_dir/${iso_filename}.sig" quiet || {
            printf 'Signature download failed.\n' >&2
            command rm -f -- "$iso_dir/$iso_filename"
            return 1
        }

        printf 'Refreshing Tails signing key...\n'
        if _dl "https://tails.net/tails-signing.key" "$iso_dir/tails-signing.key" quiet; then
            gpg --quiet --import "$iso_dir/tails-signing.key" || printf 'Warning: key import reported an error.\n'
        else
            printf 'Warning: could not download tails-signing.key; using keyring copy.\n'
        fi

        iso_verify "$iso_dir/$iso_filename" || {
            _on_verify_fail "$iso_dir/$iso_filename"
            return 1
        }
        _prune_old 'tails-amd64-*.iso' "$iso_filename"
    }

    printf 'Checking for new Arch and Tails ISO versions...\n'
    _download_arch_iso  || rc=1
    _download_tails_iso || rc=1
    return "$rc"
}

flashiso() {
    if [[ $# -ne 2 ]]; then
        printf 'Usage: flashiso <image.iso> <device>\n'
        printf 'Example: flashiso archlinux.iso /dev/sdb\n'
        return 1
    fi

    local iso=$1 dev=$2 confirm
    [[ ! -f $iso ]] && { printf 'Error: ISO not found: %s\n' "$iso" >&2; return 1; }
    [[ ! -b $dev ]] && { printf 'Error: Not a block device: %s\n' "$dev" >&2; return 1; }

    printf 'ISO: %s\nDevice: %s\n' "$iso" "$dev"
    lsblk "$dev"
    printf '\nThis will DESTROY all data on %s. Continue? [y/N] ' "$dev"
    read -r confirm
    [[ $confirm != y && $confirm != Y ]] && { printf 'Aborted.\n'; return 1; }

    sudo dd if="$iso" of="$dev" bs=4M status=progress oflag=sync && sync
}
