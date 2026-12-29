# env.bash : PATH, exports, EDITOR, overridable locations (Desktop + Termux)

: "${FUN007_DIR:=$HOME/Github/fun007}"
: "${ISO_DIR:=$HOME/Downloads/ISO}"

export FUN007_DIR ISO_DIR
export EDITOR=nvim
export VISUAL=nvim
export CLICOLOR=1

# Libgen defaults (shared convention with env.zsh)
export LIBGEN_HOST="${LIBGEN_HOST:-https://libgen.li}"
export LIBGEN_FMT="${LIBGEN_FMT:-pdf}"

# Add user binary dirs to PATH without duplicating entries
for _d in "$HOME/.local/bin" "$HOME/.cargo/bin"; do
    [[ -d $_d && ":$PATH:" != *":$_d:"* ]] && PATH="$_d:$PATH"
done
unset _d
export PATH
