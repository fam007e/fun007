# functions-system.bash : OS info, IP lookup, web server config helper

distribution() {
    local dtype="unknown" release="/etc/os-release"
    [[ -n ${PREFIX:-} && -r "$PREFIX/etc/os-release" ]] && release="$PREFIX/etc/os-release"
    if [[ -r $release ]]; then
        # shellcheck source=/dev/null
        dtype=$(source "$release" && printf '%s' "${ID:-unknown}")
    fi
    printf '%s\n' "$dtype"
}

ver() {
    local dtype release="/etc/os-release"
    [[ -n ${PREFIX:-} && -r "$PREFIX/etc/os-release" ]] && release="$PREFIX/etc/os-release"
    dtype=$(distribution)
    case "$dtype" in
        arch|debian|ubuntu|fedora) cat "$release" ;;
        *) [[ -s /etc/issue ]] && cat /etc/issue || uname -a ;;
    esac
}

whatsmyip() {
    if command -v ip >/dev/null 2>&1; then
        printf "Internal IP: "
        ip addr show | awk '/inet / && !/127\.0\.0\.1/ { sub(/\/.*/, "", $2); print $2 }' | paste -sd ', ' -
    fi
    printf "External IP: "
    curl -s https://api.ipify.org && echo
}

apacheconfig() {
    local p
    for p in /etc/httpd/conf/httpd.conf /etc/apache2/apache2.conf; do
        [[ -f $p ]] && { "${EDITOR:-nvim}" "$p"; return; }
    done
    echo "Error: Apache config not found."
}
