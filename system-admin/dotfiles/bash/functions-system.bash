# functions-system.bash : distro info, service configs, network, DNS, mirrors, fastfetch

ff-upd() {
    local src="${FASTFETCH_SRC:-$HOME/fastfetch}" output
    (
        cd "$src" || return 1
        output=$(git pull --rebase) || return 1
        if [[ $output == *"Already up to date."* ]]; then
            printf "Fastfetch is already up to date. No need to rebuild.\n"
        else
            cd "$src/build" || return 1
            command rm -rf -- ./*
            cmake .. && cmake --build . --target package && sudo cmake --install . --prefix /usr/
        fi
    )
}

httpsmirrors() {
    local temp_mirrorlist
    temp_mirrorlist=$(mktemp) || return 1
    rate-mirrors --allow-root --protocol https arch | awk '/^# FINISHED AT:/ { p=1 } p' > "$temp_mirrorlist"
    if [[ -s $temp_mirrorlist ]]; then
        if sudo tee /etc/pacman.d/mirrorlist < "$temp_mirrorlist" > /dev/null; then
            printf "Mirrorlist updated successfully.\n"
        else
            printf "Failed to update mirrorlist due to sudo error.\n" >&2
        fi
    else
        printf "Failed to generate new mirrorlist. Retaining the previous list.\n" >&2
    fi
    command rm -f -- "$temp_mirrorlist"
}

install_date() {
    local dt
    dt=$(sudo btrfs subvolume show / | grep "Creation time" | awk -F": " '{ print $2 }' | xargs)
    printf "Your Arch Linux OS was installed on %s.\n" "$dt"
}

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

apachelog() {
    if [[ -f /etc/httpd/conf/httpd.conf ]]; then
        (cd /var/log/httpd && ls -xAh && multitail --no-repeat -c -s 2 /var/log/httpd/*_log)
    else
        (cd /var/log/apache2 && ls -xAh && multitail --no-repeat -c -s 2 /var/log/apache2/*.log)
    fi
}

apacheconfig() {
    local p
    for p in /etc/httpd/conf/httpd.conf /etc/apache2/apache2.conf; do
        [[ -f $p ]] && { "${EDITOR:-nvim}" "$p"; return; }
    done
    printf "Error: Apache config file could not be found.\n" >&2
    return 1
}

phpconfig() {
    local p
    for p in /etc/php.ini /etc/php/php.ini /etc/php5/php.ini /usr/bin/php5/bin/php.ini /etc/php5/apache2/php.ini; do
        [[ -f $p ]] && { "${EDITOR:-nvim}" "$p"; return; }
    done
    printf "Error: php.ini file could not be found.\n" >&2
    return 1
}

mysqlconfig() {
    local p
    for p in /etc/my.cnf /etc/mysql/my.cnf /usr/local/etc/my.cnf /usr/bin/mysql/my.cnf "$HOME/my.cnf" "$HOME/.my.cnf"; do
        [[ -f $p ]] && { "${EDITOR:-nvim}" "$p"; return; }
    done
    printf "Error: my.cnf file could not be found.\n" >&2
    return 1
}

cloudflare_dns() {
    printf "nameserver 1.1.1.2\nnameserver 1.0.0.2\n" | sudo tee /etc/resolv.conf > /dev/null
    printf "Switched to Cloudflare DNS\n"
}

quad9_dns() {
    printf "nameserver 2620:fe::fe\nnameserver 2620:fe::9\nnameserver 9.9.9.9\nnameserver 149.112.112.112\n" | sudo tee /etc/resolv.conf > /dev/null
    printf "Switched to Quad9 DNS\n"
}
