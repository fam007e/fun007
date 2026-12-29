# aliases.bash : safe aliases with tool-availability fallbacks (Desktop + Termux)

# --- Core / shell ---
alias reboot='sudo reboot +0'
alias shutdown='sudo shutdown +0'
alias c='clear'
alias x='exit'
alias vi='nvim'
alias vim='nvim'
alias svi='sudoedit'
alias vis='nvim "+set si"'
alias h='history | grep '
alias p='ps aux | grep '
alias ff='fastfetch'
alias da='date "+%Y-%m-%d %A %T %Z"'
alias checkcommand='type -t'
alias grep='grep --color=auto'
alias less='less -R'
alias ezrc='nano "$HOME/.bashrc"'
command -v khal >/dev/null 2>&1 && alias kc='khal calendar'
command -v openssl >/dev/null 2>&1 && alias sha1='openssl sha1'
command -v multitail >/dev/null 2>&1 && alias multitail='multitail --no-repeat -c'

# --- Arch / package management ---
if command -v pacman >/dev/null 2>&1; then
    alias clear-pacman-cache='sudo pacman -Sc'
    alias genSRCINFO='makepkg --printsrcinfo > .SRCINFO'
fi
if command -v yay >/dev/null 2>&1 && command -v fzf >/dev/null 2>&1; then
    alias yayf="yay -Slq | fzf --multi --preview 'yay -Sii {1}' --preview-window=down:75% | xargs -ro yay -S"
fi
command -v freshclam >/dev/null 2>&1 && alias freshclam='sudo freshclam'

# --- Terminals ---
command -v ghostty >/dev/null 2>&1 && alias gtc='ghostty +new-window --working-directory="$PWD" || ghostty --working-directory="$PWD"'
command -v ghostty >/dev/null 2>&1 && alias gtt='ghostty +new-window || ghostty'
command -v alacritty >/dev/null 2>&1 && alias ala='alacritty msg create-window || alacritty'

# --- File operations ---
if [[ -n ${PREFIX:-} && $PREFIX == *com.termux* ]]; then
    alias cp='cp -iv'
else
    alias cp='cp -iv --reflink=auto'
fi
alias rcp='rsync -v --progress'
alias rmv='rsync -v --progress --remove-source-files'
alias mv='mv -iv'
alias ln='ln -v'
alias chmod='chmod -c'
alias chown='chown -c'
alias mkdir='mkdir -p -v'
alias rmd='command rm -rf'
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
command -v tree >/dev/null 2>&1 && alias treed='tree -CAFd'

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

# --- chmod shortcuts ---
alias mx='chmod a+x'
alias 000='chmod -R 000'
alias 644='chmod -R 644'
alias 666='chmod -R 666'
alias 755='chmod -R 755'
alias 777='chmod -R 777'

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
alias mk7z='7z a -t7z'
alias mkzip='zip -r'

# --- Clipboard ---
if command -v termux-clipboard-set >/dev/null 2>&1; then
    alias pbcopy='termux-clipboard-set'
    alias pbpaste='termux-clipboard-get'
elif command -v xclip >/dev/null 2>&1; then
    alias pbcopy='xclip -selection clipboard'
    alias pbpaste='xclip -selection clipboard -o'
fi

# --- Network, processes, disk ---
alias ping='ping -c 10'
command -v netstat >/dev/null 2>&1 && alias openports='netstat -nape --inet'
alias topcpu="/bin/ps -eo pcpu,pid,user,args | sort -k 1 -r | head -10"
alias f='find . | grep '
alias diskspace='du -S | sort -n -r | more'
alias folders='du -h --max-depth=1'
alias folderssort='find . -maxdepth 1 -type d -print0 | xargs -0 du -sk | sort -rn'
alias mountedinfo='df -hT'
alias whatismyip='whatsmyip'
alias web='[[ -d /var/www/html ]] && cd /var/www/html || echo "Error: /var/www/html not found."'
