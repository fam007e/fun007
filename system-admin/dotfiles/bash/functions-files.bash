# functions-files.bash : archive extraction and directory helpers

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
                *.zip)     unzip "$archive"    ;;
                *.7z)      7z x "$archive"     ;;
                *)         echo "Error: '$archive' format not supported." ;;
            esac
        else
            echo "'$archive' is not a valid file."
        fi
    done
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
