# functions-files.bash : file, archive, text and directory helpers

egrep() {
    grep -E --color=auto "$@" 2>/dev/null
}

extract() {
    local archive
    for archive in "$@"; do
        if [[ -f $archive ]]; then
            case "$archive" in
                *.tar.bz2) tar xvjf "$archive" ;;
                *.tar.gz)  tar xvzf "$archive" ;;
                *.tar.xz)  tar xvJf "$archive" ;;
                *.bz2)     bunzip2 "$archive"  ;;
                *.rar)     unrar x "$archive"  ;;
                *.gz)      gunzip "$archive"   ;;
                *.tar)     tar xvf "$archive"  ;;
                *.tbz2)    tar xvjf "$archive" ;;
                *.tgz)     tar xvzf "$archive" ;;
                *.zip|*.cbz) unzip "$archive"  ;;
                *.Z)       uncompress "$archive" ;;
                *.7z)      7z x "$archive"     ;;
                *.xz)      unxz "$archive"     ;;
                *)         printf "don't know how to extract '%s'...\n" "$archive" ;;
            esac
        else
            printf "'%s' is not a valid file!\n" "$archive"
        fi
    done
}

# Automated symmetric GPG encryption/decryption for folders
mkcryptgz() {
    if [[ -d ${1:-} ]]; then
        local tarball="${1}.tar.gz"
        if tar -czf "$tarball" "$1" && gpg --output "${tarball}.gpg" --symmetric "$tarball" && command rm -f -- "$tarball"; then
            printf "Directory '%s' compressed, encrypted, and original archive removed.\n" "$1"
        else
            printf "Error during compression or encryption.\n" >&2
            return 1
        fi
    else
        printf "'%s' is not a valid directory!\n" "${1:-}" >&2
        return 1
    fi
}

ungpgextract() {
    if [[ -f ${1:-} ]]; then
        local output_file="${1%.gpg}"
        if gpg --output "$output_file" --decrypt "$1"; then
            if extract "$output_file"; then
                command rm -f -- "$output_file"
                printf "Decrypted, extracted, and removed: %s\n" "$output_file"
            else
                printf "Extraction failed.\n" >&2
                return 1
            fi
        else
            printf "Decryption failed.\n" >&2
            return 1
        fi
    else
        printf "'%s' is not a valid file!\n" "${1:-}" >&2
        return 1
    fi
}

# Search for text in all files in the current folder
ftext() {
    grep -iIHrn --color=always "$1" . | less -r
}

# Copy file with a progress bar (requires strace)
cpp() {
    strace -q -ewrite cp -- "$1" "$2" 2>&1 |
        awk '{
            count += $NF
            if (count % 10 == 0) {
                percent = count / total_size * 100
                printf "%3d%% [", percent
                for (i = 0; i <= percent; i++) printf "="
                printf ">"
                for (i = percent; i < 100; i++) printf " "
                printf "]\r"
            }
        }
        END { printf "\n" }' total_size="$(stat -c '%s' "$1")" count=0
}

# Go up N directories
up() {
    local d="" i limit="${1:-1}"
    for ((i = 0; i < limit; i++)); do d="../$d"; done
    cd "$d" || return
}

# Copy/move/mkdir and cd into destination
cpg() { cp "$1" "$2" && [[ -d $2 ]] && cd "$2"; }
mvg() { mv "$1" "$2" && [[ -d $2 ]] && cd "$2"; }
mkdirg() { mkdir -p "$1" && cd "$1"; }

# Last 2 fields of the working directory
pwdtail() {
    pwd | awk -F/ '{ nlast = NF - 1; print $nlast "/" $NF }'
}

# Trim leading and trailing whitespace
trim() {
    local var="$*"
    var="${var#"${var%%[![:space:]]*}"}"
    var="${var%"${var##*[![:space:]]}"}"
    printf '%s' "$var"
}
