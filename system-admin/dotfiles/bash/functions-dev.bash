# functions-dev.bash : git helpers and password generator

gcom() { git add . && git commit -m "$1"; }
lazyg() { git add . && git commit -m "$1" && git push; }

passwdGEN() {
    local script="${FUN007_DIR:-$HOME/Github/fun007}/security/password-gen/passwd_gen.py"
    if [[ ! -f $script ]]; then
        echo "Error: Password generator script not found at $script"
        return 1
    fi
    python3 "$script" "$@" | awk '/^Generated Password:/ { print $3 }'
    echo
}
