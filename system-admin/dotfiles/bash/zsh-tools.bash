# zsh-tools.bash : thin wrappers delegating large Zsh-only modules to a single source of truth
# Avoids duplicating ~3,200 lines of anime/pawchive/libgen/mdbooks logic.

_run_zsh_tool() {
    local module=$1 func=$2
    shift 2
    local mod_dir="${ZSH_MOD_DIR:-${FUN007_DIR:-$HOME/Github/fun007}/system-admin/dotfiles/zsh}"
    if ! command -v zsh >/dev/null 2>&1; then
        printf '%s requires zsh (not found in PATH).\n' "$func" >&2
        return 1
    fi
    if [[ ! -r "$mod_dir/$module" ]]; then
        printf 'Missing zsh module: %s/%s\n' "$mod_dir" "$module" >&2
        return 1
    fi
    # Load optional local.zsh so secrets/overrides (e.g. PAWCHIVE_COOKIE) are available.
    zsh -c '
        mod="$1"; fn="$2"; mod_dir="$3"; shift 3
        [[ -r "$mod_dir/env.zsh" ]] && source "$mod_dir/env.zsh"
        [[ -r "$HOME/.config/zsh/local.zsh" ]] && source "$HOME/.config/zsh/local.zsh"
        source "$mod_dir/$mod" && "$fn" "$@"
    ' _ "$module" "$func" "$mod_dir" "$@"
}

anime()    { _run_zsh_tool anime.zsh anime "$@"; }
pawchive() { _run_zsh_tool pawchive.zsh pawchive "$@"; }
lg()       { _run_zsh_tool libgen.zsh lg "$@"; }
libgen()   { _run_zsh_tool libgen.zsh lg "$@"; }
mdbooks()  { _run_zsh_tool mdbooks.zsh mdbooks "$@"; }
mdb()      { _run_zsh_tool mdbooks.zsh mdbooks "$@"; }
