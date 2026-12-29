# aliases.bash : safe aliases with tool-availability fallbacks (Desktop + Termux)

# --- Core / shell ---
alias c='clear'
alias x='exit'
alias vi='nvim'
alias vim='nvim'
alias h='history | grep '
alias p='ps aux | grep '
alias ff='fastfetch'
alias da='date "+%Y-%m-%d %A %T %Z"'
alias grep='grep --color=auto'
alias less='less -R'

# --- File operations ---
if [[ -n ${PREFIX:-} && $PREFIX == *com.termux* ]]; then
    alias cp='cp -iv'
else
    alias cp='cp -iv --reflink=auto'
fi
alias mv='mv -iv'
alias mkdir='mkdir -p -v'
if command -v trash >/dev/null 2>&1; then
    alias rm='trash -v'
else
    alias rm='rm -iv'
fi

if command -v eza >/dev/null 2>&1; then
    alias ls='eza --color=auto --icons'
    alias ll='eza -alh --icons'
    alias tree='eza --tree --icons'
else
    alias ls='ls -aFh --color=auto'
    alias ll='ls -alhF'
    command -v tree >/dev/null 2>&1 && alias tree='tree -CAhF --dirsfirst'
fi

if command -v bat >/dev/null 2>&1; then
    alias cat='bat'
elif command -v batcat >/dev/null 2>&1; then
    alias cat='batcat'
fi

if command -v colordiff >/dev/null 2>&1; then
    alias diff='colordiff -Nuar'
else
    alias diff='diff -Nuar'
fi

# --- Navigation ---
alias home='cd "$HOME"'
alias cd..='cd ..'
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias .....='cd ../../../..'

# --- Archives ---
alias mktar='tar -cvf'
alias mkbz2='tar -cvjf'
alias mkgz='tar -cvzf'
alias untar='tar -xvf'
alias unbz2='tar -xvjf'
alias ungz='tar -xvzf'

# --- Clipboard ---
if command -v termux-clipboard-set >/dev/null 2>&1; then
    alias pbcopy='termux-clipboard-set'
    alias pbpaste='termux-clipboard-get'
elif command -v xclip >/dev/null 2>&1; then
    alias pbcopy='xclip -selection clipboard'
    alias pbpaste='xclip -selection clipboard -o'
fi

# --- Disk & system ---
alias diskspace='du -S | sort -n -r | more'
alias folders='du -h --max-depth=1'
alias mountedinfo='df -hT'
alias whatismyip='whatsmyip'
alias web='[[ -d /var/www/html ]] && cd /var/www/html || echo "Error: /var/www/html not found."'
