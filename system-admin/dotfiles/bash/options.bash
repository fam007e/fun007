# options.bash : system bashrc, completion, history, readline, fzf, zoxide

# System defaults (Arch / Debian / Termux)
if [[ -f /etc/bashrc ]]; then
    # shellcheck source=/dev/null
    . /etc/bashrc
elif [[ -n ${PREFIX:-} && -f "$PREFIX/etc/bashrc" ]]; then
    # shellcheck source=/dev/null
    . "$PREFIX/etc/bashrc"
fi

# Bash completion
if [[ -f /usr/share/bash-completion/bash_completion ]]; then
    # shellcheck source=/dev/null
    . /usr/share/bash-completion/bash_completion
elif [[ -f /etc/bash_completion ]]; then
    # shellcheck source=/dev/null
    . /etc/bash_completion
elif [[ -n ${PREFIX:-} && -f "$PREFIX/share/bash-completion/bash_completion" ]]; then
    # shellcheck source=/dev/null
    . "$PREFIX/share/bash-completion/bash_completion"
elif [[ -n ${PREFIX:-} && -f "$PREFIX/etc/bash_completion" ]]; then
    # shellcheck source=/dev/null
    . "$PREFIX/etc/bash_completion"
fi

# Readline behavior
bind "set bell-style visible" 2>/dev/null
bind "set completion-ignore-case on" 2>/dev/null
bind "set show-all-if-ambiguous on" 2>/dev/null

# History & shell options
export HISTFILESIZE=10000
export HISTSIZE=5000
export HISTCONTROL=erasedups:ignoredups:ignorespace
shopt -s histappend checkwinsize
PROMPT_COMMAND="history -a${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
stty -ixon 2>/dev/null || true

# Shell integrations
if command -v fzf >/dev/null 2>&1; then
    eval "$(fzf --bash 2>/dev/null)" || { [[ -f ~/.fzf.bash ]] && . ~/.fzf.bash; }
elif [[ -f ~/.fzf.bash ]]; then
    # shellcheck source=/dev/null
    . ~/.fzf.bash
fi

if command -v zoxide >/dev/null 2>&1; then
    eval "$(zoxide init --cmd cd bash)"
fi
