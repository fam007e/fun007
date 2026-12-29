# prompt.bash : startup banner, prompt, conda. Load LAST.

if command -v fastfetch >/dev/null 2>&1; then
    fastfetch
fi

if command -v starship >/dev/null 2>&1; then
    eval "$(starship init bash)"
elif command -v oh-my-posh >/dev/null 2>&1; then
    _omp_cfg="${OMP_CONFIG:-${FUN007_DIR:-$HOME/Github/fun007}/system-admin/dotfiles/illusi0n_mod.omp.json}"
    if [[ -r $_omp_cfg ]]; then
        eval "$(oh-my-posh init bash --config "$_omp_cfg")"
    else
        eval "$(oh-my-posh init bash)"
    fi
    unset _omp_cfg
fi

# Conda (if installed)
if [[ -f /opt/miniconda3/etc/profile.d/conda.sh ]]; then
    # shellcheck source=/dev/null
    source /opt/miniconda3/etc/profile.d/conda.sh
fi
