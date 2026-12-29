# functions-dev.zsh : git helpers, password generator, ISO download/flash

# GitHub Additions
gcom() {
    git add .
    git commit -m "$1"
}

lazyg() {
    git pull --rebase
    git add .
    git commit -m "$1"
    git push
}

# Passwd Generator
passwdGEN() {
    local length=${1:-19}  # Default length: 19
    local case_variance=""
    local numbers=""
    local special=""

    # Only shift if there are arguments beyond the first one
    if [ $# -gt 1 ]; then
        shift  # Remove length argument
    elif [ $# -eq 1 ]; then
        # If only one argument (length), clear the argument list
        set --
    fi

    # Parse additional arguments for character set flags
    while [ $# -gt 0 ]; do
        case "$1" in
            -c|--case-variance) case_variance="-c" ;;
            -n|--numbers) numbers="-n" ;;
            -s|--special) special="-s" ;;
            *) echo "Error: Invalid option $1. Use -c, -n, or -s." ; return 1 ;;
        esac
        shift
    done

    # Validate length
    if ! [[ "$length" =~ ^[0-9]+$ ]] || [ "$length" -lt 12 ]; then
        echo "Error: Length must be a number >= 12"
        return 1
    fi

    # Check if at least one character set is enabled (script requires at least lowercase)
    if [ -z "$case_variance" ] && [ -z "$numbers" ] && [ -z "$special" ]; then
        echo "Warning: No character sets specified. Defaulting to lowercase + uppercase + numbers + special."
        case_variance="-c"
        numbers="-n"
        special="-s"
    fi

    # Locate the generator (FUN007_DIR is set in env.zsh / local.zsh)
    local script="${FUN007_DIR:-$HOME/Github/fun007}/security/password-gen/passwd_gen.py"
    if [[ ! -r $script ]]; then
        print -u2 "passwdGEN: generator not found: $script (set FUN007_DIR in local.zsh)"
        return 1
    fi

    # Run the password generator and extract the password
    python3 "$script" $case_variance $numbers $special "$length" | grep "Generated Password:" | awk '{for(i=3;i<=NF;i++)printf "%s", $i}' | tee >(pbcopy)
    echo  # Add newline after password
}

# dwn_iso : download latest Arch and Tails ISOs, verify them, prune old versions.
# Needs iso_verify (iso-verify.zsh). Returns non-zero if either distro failed.
dwn_iso() {
    local iso_dir="${ISO_DIR:-$HOME/Downloads/ISO}"
    local rc=0 cmd

    for cmd in curl gpg grep sort; do
        (( $+commands[$cmd] )) || { echo "Missing required command: $cmd"; return 1 }
    done
    (( $+functions[iso_verify] )) || { echo "iso_verify not loaded: source iso-verify.zsh first."; return 1 }
    mkdir -p "$iso_dir" || return 1

    local -a arch_mirrors=(
        "https://mirror.rackspace.com/archlinux/iso/latest/"
        "https://geo.mirror.pkgbuild.com/iso/latest/"
    )
    local tails_url_base="https://mirrors.edge.kernel.org/tails/stable/"

    # `command` bypasses aliases such as mv -v / rm -v (the cause of the "renamed ..." noise)

    # _dl <url> <dest> [quiet] : fail on HTTP errors; write to .part first so a failed
    # download never leaves a file that looks complete
    _dl() {
        local url=$1 dest=$2 quiet=$3
        local -a opts=(-fL --retry 3 --retry-delay 2)
        if [[ -n $quiet ]]; then opts+=(-sS); else opts+=(--progress-bar); fi
        if curl "${opts[@]}" -o "$dest.part" "$url"; then
            command mv -f -- "$dest.part" "$dest"
        else
            command rm -f -- "$dest.part"
            return 1
        fi
    }

    # _prune_old <glob> <keep-filename> : remove older ISOs of one distro with their
    # .sig / .unverified companions. Only called after the new ISO is downloaded AND verified.
    _prune_old() {
        setopt local_options null_glob
        local pattern=$1 keep=$2 f
        for f in "$iso_dir"/${~pattern}; do
            [[ ${f:t} == $keep ]] && continue
            echo "Removing old ISO: ${f:t}"
            command rm -f -- "$f" "$f.sig" "$f.unverified"
        done
    }

    # _on_verify_fail <iso> : a missing key is not proof of a bad file, so keep the ISO
    # (renamed, so it is never mistaken for a verified one); a real failure deletes it.
    _on_verify_fail() {
        local f=$1
        if (( ${_ISOV_NOKEY:-0} )); then
            echo "Signing key not found in keyring. NOT verified."
            echo "Kept as ${f:t}.unverified. Check the key against the project's site before using it."
            command mv -f -- "$f" "$f.unverified"
        else
            echo "Verification failed, removing ${f:t}"
            command rm -f -- "$f" "$f.sig"
        fi
    }

    # ==================== ARCH LINUX ====================
    download_arch_iso() {
        local ver="" base src=""
        for base in "${arch_mirrors[@]}"; do
            ver=$(curl -fsL --retry 2 "$base" \
                | grep -oP 'archlinux-\K[0-9]{4}\.[0-9]{2}\.[0-9]{2}(?=-x86_64\.iso)' \
                | sort -Vu | tail -n 1)
            [[ -n $ver ]] && break
        done
        if [[ -z $ver ]]; then
            echo "Could not detect Arch ISO version."
            return 1
        fi

        local iso_filename="archlinux-${ver}-x86_64.iso"

        if [[ -f "$iso_dir/$iso_filename" ]]; then
            echo "Arch ISO is already the latest version: $iso_filename"
            return 0
        fi

        echo "Downloading latest Arch Linux ISO: $iso_filename"
        command rm -f -- "$iso_dir/$iso_filename.unverified"

        for base in "${arch_mirrors[@]}"; do
            if _dl "${base}${iso_filename}" "$iso_dir/$iso_filename"; then
                src=$base
                break
            fi
            echo "Mirror failed: $base"
        done
        if [[ -z $src ]]; then
            echo "Download failed on all mirrors."
            return 1
        fi

        # checksums and signature come from the SAME mirror as the ISO, so they match it
        _dl "${src}sha256sums.txt"          "$iso_dir/sha256sums.txt"      quiet || echo "Warning: sha256sums.txt not downloaded"
        _dl "${src}b2sums.txt"              "$iso_dir/b2sums.txt"          quiet || echo "Warning: b2sums.txt not downloaded"
        _dl "${src}${iso_filename}.sig"     "$iso_dir/${iso_filename}.sig" quiet || echo "Warning: signature not downloaded"

        # always refresh the key (picks up rotated subkeys and revocations);
        # iso_verify pins the primary fingerprint, so the source of the key file is not trusted blindly
        gpg --quiet --auto-key-locate clear,wkd --locate-external-key pierre@archlinux.org &>/dev/null \
            || echo "Warning: could not refresh Arch signing key; using keyring copy."

        iso_verify "$iso_dir/$iso_filename" || {
            _on_verify_fail "$iso_dir/$iso_filename"
            return 1
        }

        _prune_old 'archlinux-*-x86_64.iso' "$iso_filename"
    }

    # ==================== TAILS ====================
    download_tails_iso() {
        echo "Fetching latest Tails version..."

        local ver
        ver=$(curl -fsL --retry 2 "${tails_url_base}" \
            | grep -oP 'tails-amd64-\K[0-9]+\.[0-9]+(\.[0-9]+)?(?=/)' | sort -Vu | tail -n 1)

        if [[ -z $ver ]]; then
            echo "Could not detect Tails version."
            return 1
        fi

        local iso_filename="tails-amd64-${ver}.iso"
        local version_dir="${tails_url_base}tails-amd64-${ver}/"

        echo "Latest Tails version detected: ${ver}"

        if [[ -f "$iso_dir/$iso_filename" ]]; then
            echo "Tails ISO is already the latest version: $iso_filename"
            return 0
        fi

        echo "Downloading Tails ISO: $iso_filename"
        command rm -f -- "$iso_dir/$iso_filename.unverified"

        _dl "${version_dir}${iso_filename}" "$iso_dir/$iso_filename" || { echo "ISO download failed."; return 1 }
        _dl "${version_dir}${iso_filename}.sig" "$iso_dir/$iso_filename.sig" quiet || {
            echo "Signature download failed."
            command rm -f -- "$iso_dir/$iso_filename"
            return 1
        }

        # ALWAYS re-import the key file, not only when the key is missing: Tails signing
        # subkeys rotate and get revoked, and a stale keyring copy gives "No public key".
        # Trust comes from the primary-fingerprint pin in iso_verify, not from this download.
        echo "Refreshing Tails signing key..."
        if _dl "https://tails.net/tails-signing.key" "$iso_dir/tails-signing.key" quiet; then
            gpg --quiet --import "$iso_dir/tails-signing.key" \
                || echo "Warning: key import reported an error."
        else
            echo "Warning: could not download tails-signing.key; using keyring copy."
        fi

        iso_verify "$iso_dir/$iso_filename" || {
            _on_verify_fail "$iso_dir/$iso_filename"
            return 1
        }

        _prune_old 'tails-amd64-*.iso' "$iso_filename"
    }

    echo "Checking for new Arch and Tails ISO versions..."
    download_arch_iso  || rc=1
    download_tails_iso || rc=1
    return $rc
}

# Flash ISO to drive
flashiso() {
    if [[ $# -ne 2 ]]; then
        echo "Usage: flashiso <image.iso> <device>"
        echo "Example: flashiso archlinux.iso /dev/sdb"
        return 1
    fi

    local iso="$1"
    local dev="$2"

    [[ ! -f "$iso" ]] && echo "Error: ISO not found: $iso" && return 1
    [[ ! -b "$dev" ]] && echo "Error: Not a block device: $dev" && return 1

    echo "ISO: $iso"
    echo "Device: $dev"
    lsblk "$dev"
    echo "\nThis will DESTROY all data on $dev. Continue? [y/N]"
    read -r confirm
    [[ "$confirm" != "y" && "$confirm" != "Y" ]] && echo "Aborted." && return 1

    sudo dd if="$iso" of="$dev" bs=4M status=progress oflag=sync && sync
}
