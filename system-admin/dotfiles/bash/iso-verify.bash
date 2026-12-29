# iso-verify.bash : interactive ISO integrity check (SHA-256 / BLAKE2 / GPG signature)
# Bash port of iso-verify.zsh. Usage: iso_verify <iso-file> (also called by dwn_iso).

# Pinned primary-key fingerprints (guarded so re-sourcing ~/.bashrc is safe).
[[ -n ${_ISOV_ARCH_FPR+x} ]]  || readonly _ISOV_ARCH_FPR=3E80CA1A8B89F69CBA57D98A76A5EF9054449A5C
[[ -n ${_ISOV_TAILS_FPR+x} ]] || readonly _ISOV_TAILS_FPR=A490D0F4D311A4153E2BB7CADBB802B258ACD84F

_isov_path() {
    if [[ $2 != /* && $2 != ./* ]]; then
        printf '%s/%s\n' "$1" "$2"
    else
        printf '%s\n' "$2"
    fi
}

_isov_need_file() {
    [[ -f $1 ]] || { printf 'File %s does not exist.\n' "$1" >&2; return 1; }
}

_isov_checksum() {
    local tool=$1 label=$2 default=$3 iso=$4
    local dir input file
    dir=$(dirname -- "$iso")
    command -v "$tool" >/dev/null 2>&1 || { printf '%s not found in PATH.\n' "$tool" >&2; return 1; }
    read -r -p "Enter the $label checksum file [default: $default]: " input
    [[ -z $input ]] && input=$default
    file=$(_isov_path "$dir" "$input")
    _isov_need_file "$file" || return 1
    file=$(realpath -- "$file")
    ( builtin cd "$dir" && "$tool" -c "$file" --ignore-missing )
}

_isov_signature() {
    local iso=$1 dir base input sig expected="" status_out gpg_rc
    local ln good=0 pinned=0
    local -a fields
    dir=$(dirname -- "$iso")
    base=$(basename -- "$iso")

    command -v gpg >/dev/null 2>&1 || { printf 'gpg not found in PATH.\n' >&2; return 1; }

    read -r -p "Enter the signature file [default: ${base}.sig]: " input
    [[ -z $input ]] && input="${base}.sig"
    sig=$(_isov_path "$dir" "$input")
    _isov_need_file "$sig" || return 1

    if [[ $base == *tails* ]]; then
        expected=$_ISOV_TAILS_FPR
        if ! gpg --list-keys "$expected" &>/dev/null; then
            printf 'Tails signing key not in keyring - importing...\n'
            [[ -f $dir/tails-signing.key ]] && gpg --import "$dir/tails-signing.key"
        fi
    elif [[ $base == *archlinux* ]]; then
        expected=$_ISOV_ARCH_FPR
    fi

    printf 'Verifying GPG signature...\n'
    status_out=$(gpg --batch --status-fd 1 --verify "$sig" "$iso")
    gpg_rc=$?

    if (( gpg_rc )); then
        if [[ $status_out == *NO_PUBKEY* ]]; then
            _ISOV_NOKEY=1
            printf 'Signing key is not in the keyring. Import the project'\''s current key and retry.\n' >&2
        fi
        printf 'gpg --verify failed (exit %d).\n' "$gpg_rc" >&2
        return 1
    fi

    while IFS= read -r ln; do
        case "$ln" in
            "[GNUPG:] GOODSIG "*) good=1 ;;
            "[GNUPG:] VALIDSIG "*)
                read -r -a fields <<< "$ln"
                [[ -n $expected && ${fields[-1]} == "$expected" ]] && pinned=1
                ;;
        esac
    done <<< "$status_out"

    (( good )) || { printf 'gpg did not report a good signature.\n' >&2; return 1; }

    if [[ -z $expected ]]; then
        printf 'Note: no pinned fingerprint for this ISO; only the signature itself was checked.\n'
    elif (( pinned )); then
        printf 'Signature is good AND made by pinned key %s.\n' "$expected"
    else
        printf 'Signature is valid but NOT from the expected key %s.\n' "$expected" >&2
        return 1
    fi
}

iso_verify() {
    if (( $# != 1 )); then
        printf 'Usage: iso_verify <iso-file>\n' >&2
        return 1
    fi

    local iso=$1 base choice line rc=0 default=4
    local -a choices
    base=$(basename -- "$iso")
    _ISOV_NOKEY=0
    _isov_need_file "$iso" || return 1

    if [[ $base == *archlinux* ]]; then
        printf 'Detected Arch Linux ISO -> Recommended: 4\n'
    elif [[ $base == *tails* ]]; then
        default=3
        printf 'Detected Tails ISO -> Recommended: 3 (GPG only)\n'
    fi

    printf '1. SHA-256   2. BLAKE2   3. GPG Signature   4. All\n'

    # Discard buffered keystrokes/newlines if interactive
    if [[ -t 0 ]]; then
        while read -r -t 0 -n 1 -s 2>/dev/null; do :; done
    fi

    read -r -p "Enter choices (space-separated) [default: $default]: " line
    line=${line//[^0-9 ]/}
    read -r -a choices <<< "$line"
    (( ${#choices[@]} )) || choices=("$default")

    for choice in "${choices[@]}"; do
        case "$choice" in
            1|2)
                if [[ $base == *tails* ]]; then
                    printf 'Tails publishes no checksum files; skipping option %s.\n' "$choice"
                elif [[ $choice == 1 ]]; then
                    _isov_checksum sha256sum SHA-256 sha256sums.txt "$iso" || rc=1
                else
                    _isov_checksum b2sum BLAKE2 b2sums.txt "$iso" || rc=1
                fi
                ;;
            3) _isov_signature "$iso" || rc=1 ;;
            4)
                if [[ $base == *tails* ]]; then
                    _isov_signature "$iso" || rc=1
                else
                    _isov_checksum sha256sum SHA-256 sha256sums.txt "$iso" || rc=1
                    _isov_checksum b2sum BLAKE2 b2sums.txt "$iso" || rc=1
                    _isov_signature "$iso" || rc=1
                fi
                break
                ;;
            *) printf "Invalid choice: '%s'\n" "$choice" >&2; rc=1 ;;
        esac
    done

    if (( rc )); then
        printf 'Verification finished WITH ERRORS.\n' >&2
    else
        printf 'Verification completed!\n'
    fi
    return "$rc"
}
