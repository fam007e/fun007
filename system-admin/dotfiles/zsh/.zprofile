export PATH="$HOME/.local/bin:$PATH"

# Start X only on physical TTY1 login
if [[ -z $DISPLAY && $XDG_VTNR -eq 1 ]]; then
  export XDG_SESSION_TYPE=x11
  startx
fi

