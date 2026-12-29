# mdbooks.zsh - browse and read books from cdn.muslimdawah.org/static/books/
#
# Requires: curl, fzf, python3
# Optional: mupdf, okular, pdftotext, pdfinfo, antiword, catdoc, nvim, tmux, bat
# Install:  source ~/.config/zsh/mdbooks.zsh
#
# Usage:
#   mdbooks                       interactive fzf browser (auto-syncs cache)
#   mdbooks <query>               fzf browser pre-filtered with <query>
#   mdbooks sync                  crawl CDN and rebuild local catalog cache
#   mdbooks cat [name]            pick category (or filter directly)
#   mdbooks saved                 browse permanently saved books in MDBOOKS_DIR
#   mdbooks save                  save the last-read temp book permanently
#   mdbooks clean                 clear temporary cached books (keeps saved)
#   mdbooks stats                 show catalog counts by category and extension
#   mdbooks cache                 show cache/library paths and disk usage
#   mdbooks -h | --help           show this help
#
# fzf keys:
#   enter   hybrid open (GUI mupdf/okular for PDF, nvim -R for text/doc)
#   ctrl-n  read as text in nvim -R (tmux popup/split if inside tmux)
#   ctrl-g  open in GUI viewer (mupdf, fallback okular/xdg-open)
#   ctrl-s  save permanently to MDBOOKS_DIR (~/Documents/Books/Islamic)
#   ctrl-y  copy direct CDN URL to clipboard
#   ctrl-r  re-sync catalog from CDN
#
# Env:
#   MDBOOKS_BASE_URL   CDN root (default: https://cdn.muslimdawah.org/static/books/)
#   MDBOOKS_DIR        permanent book library (default: ~/Documents/Books/Islamic)
#   MDBOOKS_CACHE      catalog & temp book cache (default: ~/.cache/mdbooks)
#   MDBOOKS_CACHE_TTL  seconds before auto-refresh (default: 604800 = 7 days)
#   MDBOOKS_READER     auto | mupdf | okular | nvim | bat (default: auto)
#   MDBOOKS_TMUX_MODE  popup | split | current (default: popup when inside tmux)

# -- Configuration ----------------------------------------------------------
: ${MDBOOKS_BASE_URL:=https://cdn.muslimdawah.org/static/books/}
: ${MDBOOKS_DIR:=${HOME}/Documents/Books/Islamic}
: ${MDBOOKS_CACHE:=${XDG_CACHE_HOME:-${HOME}/.cache}/mdbooks}
: ${MDBOOKS_CACHE_TTL:=604800}
: ${MDBOOKS_READER:=auto}
: ${MDBOOKS_TMUX_MODE:=popup}

_MDB_FILE="${${(%):-%x}:A}"
[[ -f $_MDB_FILE ]] || _MDB_FILE="${0:A}"
[[ -f $_MDB_FILE ]] || _MDB_FILE="$HOME/.config/zsh/mdbooks.zsh"

# -- Dependencies -----------------------------------------------------------
_mdb_deps() {
  local c
  for c in curl fzf python3; do
    (( $+commands[$c] )) || { print -u2 "mdbooks: missing $c"; return 1; }
  done
}

# -- Utilities --------------------------------------------------------------
_mdb_copy() {
  if   (( $+commands[wl-copy] )); then wl-copy
  elif (( $+commands[xclip] ));   then xclip -selection clipboard
  elif (( $+commands[xsel] ));    then xsel --clipboard --input
  elif (( $+commands[pbcopy] ));  then pbcopy
  else cat >/dev/null; return 1; fi
}

_mdb_url_encode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe="/"))' "$1"
}

# -- Catalog sync (concurrent python3 crawl of nginx autoindex) -------------
_mdb_index_file() {
  print -r -- "$MDBOOKS_CACHE/index.tsv"
}

_mdb_sync() {
  local idx=$(_mdb_index_file)
  mkdir -p "$MDBOOKS_CACHE"
  print -u2 "mdbooks: syncing catalog from $MDBOOKS_BASE_URL …"
  local tmp="${idx}.tmp.$$"
  python3 - "$MDBOOKS_BASE_URL" "$tmp" <<'PY'
import concurrent.futures
import re
import sys
import time
import urllib.request
from urllib.parse import unquote, urljoin

base = sys.argv[1].rstrip("/") + "/"
out_path = sys.argv[2]

link_re = re.compile(
    r'<a href="([^"]+)">[^<]+</a>\s+(\d{2}-[A-Za-z]{3}-\d{4}\s+\d{2}:\d{2})\s+(\S+)'
)

visited = set()
files = []

def fetch_dir(url):
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (zsh-mdbooks)"})
            with urllib.request.urlopen(req, timeout=15) as resp:
                return url, resp.read().decode("utf-8", "replace")
        except Exception:
            if attempt == 2:
                raise
            time.sleep(0.3 * (attempt + 1))

pending = [base]
with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
    while pending:
        batch = []
        for u in pending:
            if u not in visited:
                visited.add(u)
                batch.append(ex.submit(fetch_dir, u))
        pending = []
        for fut in concurrent.futures.as_completed(batch):
            try:
                u, body = fut.result()
            except Exception as e:
                print(f"mdbooks: warn: {e}", file=sys.stderr)
                continue
            for href, dt, sz in link_re.findall(body):
                if href == "../":
                    continue
                full = urljoin(u, href)
                if href.endswith("/"):
                    if full not in visited:
                        pending.append(full)
                else:
                    rel = unquote(full[len(base):]) if full.startswith(base) else unquote(full)
                    try:
                        size_int = int(sz)
                    except ValueError:
                        size_int = 0
                    files.append((size_int, dt, rel))

files.sort(key=lambda x: x[2].lower())
with open(out_path, "w", encoding="utf-8") as f:
    for size_int, dt, rel in files:
        f.write(f"{size_int}\t{dt}\t{rel}\n")
print(f"mdbooks: indexed {len(files)} files across {len(visited)} directories", file=sys.stderr)
PY
  local rc=$?
  if (( rc == 0 )) && [[ -s $tmp ]]; then
    mv -f "$tmp" "$idx"
  else
    rm -f "$tmp"
    print -u2 "mdbooks: sync failed"
    return 1
  fi
}

_mdb_ensure_index() {
  local idx=$(_mdb_index_file)
  if [[ ! -s $idx ]]; then
    _mdb_sync || return 1
    return 0
  fi
  local now mtime age
  now=$(date +%s)
  mtime=$(stat -c %Y "$idx" 2>/dev/null || stat -f %m "$idx" 2>/dev/null || print 0)
  age=$(( now - mtime ))
  if (( age > MDBOOKS_CACHE_TTL )); then
    _mdb_sync || print -u2 "mdbooks: using stale cache"
  fi
}

# -- Download & permanent save helpers (resumable) --------------------------
# _mdb_fetch <rel> [perm]
#   Default: returns permanent copy if present, else downloads to temp cache.
#   perm=1:  downloads or moves from temp cache into permanent MDBOOKS_DIR.
_mdb_fetch() {
  local rel=$1 perm=${2:-0}
  local perm_file="$MDBOOKS_DIR/$rel"
  local tmp_file="$MDBOOKS_CACHE/books/$rel"

  if (( perm )); then
    if [[ -s $perm_file ]]; then
      print -r -- "$perm_file"
      return 0
    fi
    if [[ -s $tmp_file ]]; then
      mkdir -p "${perm_file:h}"
      mv -f "$tmp_file" "$perm_file"
      print -r -- "$perm_file"
      return 0
    fi
    local dest=$perm_file
  else
    [[ -s $perm_file ]] && { print -r -- "$perm_file"; return 0; }
    [[ -s $tmp_file ]]  && { print -r -- "$tmp_file"; return 0; }
    local dest=$tmp_file
  fi

  mkdir -p "${dest:h}"
  local enc=$(_mdb_url_encode "$rel")
  local url="${MDBOOKS_BASE_URL%/}/$enc"
  print -u2 "mdbooks: downloading $rel …"
  if curl -fL -C - --progress-bar -A 'Mozilla/5.0 (zsh-mdbooks)' -o "${dest}.part" "$url"; then
    mv -f "${dest}.part" "$dest"
    print -r -- "$dest"
  else
    print -u2 "mdbooks: download failed: $url"
    return 1
  fi
}

# -- Readers (Alacritty / tmux / nvim / mupdf / okular) ---------------------
_mdb_open_gui() {
  local file=$1
  if (( $+commands[mupdf] )); then
    setsid -f mupdf "$file" >/dev/null 2>&1
  elif (( $+commands[okular] )); then
    setsid -f okular "$file" >/dev/null 2>&1
  elif (( $+commands[xdg-open] )); then
    setsid -f xdg-open "$file" >/dev/null 2>&1
  else
    print -u2 "mdbooks: no GUI PDF viewer found (install mupdf or okular)"
    return 1
  fi
}

_mdb_open_nvim_text() {
  local file=$1 rel=${2:-}
  local ext=${${file:e}:l}
  local txt_tmp=""
  local rtl_cmd=""

  # Detect Arabic/Urdu script in filename to enable RTL in nvim
  if [[ $file == *[ا-ي]* ]]; then
    rtl_cmd='set rightleft'
  fi

  case $ext in
    txt|md|csv)
      txt_tmp=$file
      ;;
    doc)
      txt_tmp=$(mktemp /tmp/mdbooks-XXXXXX.txt)
      if (( $+commands[antiword] )); then
        antiword "$file" > "$txt_tmp" 2>/dev/null
      elif (( $+commands[catdoc] )); then
        catdoc "$file" > "$txt_tmp" 2>/dev/null
      else
        rm -f "$txt_tmp"
        print -u2 "mdbooks: need antiword or catdoc to read .doc in terminal"
        return 1
      fi
      ;;
    pdf)
      if ! (( $+commands[pdftotext] )); then
        print -u2 "mdbooks: pdftotext not found; opening GUI instead"
        _mdb_open_gui "$file"
        return $?
      fi
      txt_tmp=$(mktemp /tmp/mdbooks-XXXXXX.txt)
      pdftotext -layout "$file" "$txt_tmp" 2>/dev/null
      local chars=$(wc -m < "$txt_tmp" 2>/dev/null || print 0)
      if (( chars < 120 )); then
        rm -f "$txt_tmp"
        print -u2 "mdbooks: scanned/image PDF (only $chars chars extracted) — opening in GUI viewer"
        _mdb_open_gui "$file"
        return $?
      fi
      ;;
    *)
      _mdb_open_gui "$file"
      return $?
      ;;
  esac

  local save_cmd=""
  if [[ -n $rel ]]; then
    local perm_dest="$MDBOOKS_DIR/$rel"
    save_cmd="command! -nargs=0 SaveBook silent execute '!mkdir -p ' . shellescape('${perm_dest:h}') . ' && cp -f ' . shellescape('${file}') . ' ' . shellescape('${perm_dest}') | echomsg 'Saved permanently -> ${perm_dest}'"
  fi

  local -a nvim_args=(
    -R
    -c "setlocal wrap linebreak nolist scrolloff=4"
    ${rtl_cmd:+-c "$rtl_cmd"}
    ${save_cmd:+-c "$save_cmd"}
    "$txt_tmp"
  )

  if [[ -n $TMUX && $MDBOOKS_TMUX_MODE != current ]]; then
    if [[ $MDBOOKS_TMUX_MODE == split ]]; then
      tmux split-window -h -p 65 "nvim ${(q)nvim_args}"
    else
      tmux display-popup -E -w 88% -h 88% "nvim ${(q)nvim_args}"
    fi
  elif (( $+commands[nvim] )); then
    nvim "${nvim_args[@]}"
  elif (( $+commands[bat] )); then
    bat --paging=always "$txt_tmp"
  else
    less "$txt_tmp"
  fi

  if [[ $txt_tmp != $file && $MDBOOKS_TMUX_MODE != split ]]; then
    rm -f "$txt_tmp"
  fi
}

_mdb_open_file() {
  local file=$1 mode=${2:-$MDBOOKS_READER} rel=${3:-}
  local ext=${${file:e}:l}

  case $mode in
    nvim)
      _mdb_open_nvim_text "$file" "$rel"
      ;;
    bat)
      if [[ $ext == txt ]]; then bat --paging=always "$file"
      elif [[ $ext == pdf ]] && (( $+commands[pdftotext] )); then
        pdftotext -layout "$file" - | bat --paging=always -l txt
      else _mdb_open_gui "$file"
      fi ;;
    mupdf)
      setsid -f mupdf "$file" >/dev/null 2>&1
      ;;
    okular)
      setsid -f okular "$file" >/dev/null 2>&1
      ;;
    auto|*)
      case $ext in
        txt|doc)
          _mdb_open_nvim_text "$file" "$rel"
          ;;
        pdf)
          if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
            _mdb_open_gui "$file"
          else
            _mdb_open_nvim_text "$file" "$rel"
          fi
          ;;
        *)
          _mdb_open_gui "$file"
          ;;
      esac
      ;;
  esac
}

_mdb_read() {
  local rel=$1 mode=${2:-$MDBOOKS_READER}
  local file
  file=$(_mdb_fetch "$rel" 0) || return 1
  mkdir -p "$MDBOOKS_CACHE"
  print -r -- "$rel" > "$MDBOOKS_CACHE/last"
  if [[ $file == "$MDBOOKS_CACHE/books/"* ]]; then
    print -u2 "mdbooks: reading temp copy (run 'mdb save' or ':SaveBook' in nvim to save permanently)"
  fi
  _mdb_open_file "$file" "$mode" "$rel"
}

_mdb_save_last() {
  local rel=${1:-}
  if [[ -z $rel ]]; then
    [[ -s "$MDBOOKS_CACHE/last" ]] || { print -u2 "mdbooks: no recent book to save"; return 1; }
    rel=$(<"$MDBOOKS_CACHE/last")
  fi
  local saved
  saved=$(_mdb_fetch "$rel" 1) && print -u2 "mdbooks: saved permanently → $saved"
}

# -- fzf browser & preview --------------------------------------------------
_mdb_browse() {
  local query=${1:-} cat_filter=${2:-}
  _mdb_ensure_index || return 1
  local idx=$(_mdb_index_file)

  local preview_cmd='
    rel={4..}
    sz={2}
    dt={3}
    perm_file="'"$MDBOOKS_DIR"'/$rel"
    tmp_file="'"$MDBOOKS_CACHE"'/books/$rel"
    url="'"${MDBOOKS_BASE_URL%/}"'/$rel"
    printf "\033[1;36m%s\033[0m\n" "$rel"
    printf "Size: %s   Date: %s\n" "$sz" "$dt"
    local_file=""
    if [[ -s "$perm_file" ]]; then
      printf "\033[1;32m[SAVED]\033[0m %s\n" "$perm_file"
      local_file="$perm_file"
    elif [[ -s "$tmp_file" ]]; then
      printf "\033[1;34m[CACHED]\033[0m %s (Ctrl-S to save permanently)\n" "$tmp_file"
      local_file="$tmp_file"
    else
      printf "\033[0;33m[REMOTE]\033[0m Enter to read (temp), Ctrl-S to save\n"
      printf "URL: %s\n" "$url"
    fi
    if [[ -n "$local_file" ]]; then
      ext="${local_file##*.}"
      ext="${ext,,}"
      if [[ "$ext" == "pdf" ]] && command -v pdfinfo >/dev/null 2>&1; then
        echo "---"
        pdfinfo "$local_file" 2>/dev/null | grep -E "^(Title|Author|Pages|Page size):"
        if command -v pdftotext >/dev/null 2>&1; then
          echo "--- Text sample ---"
          pdftotext -f 1 -l 2 "$local_file" - 2>/dev/null | head -n 20
        fi
      elif [[ "$ext" == "doc" ]] && command -v antiword >/dev/null 2>&1; then
        echo "---"
        antiword "$local_file" 2>/dev/null | head -n 25
      elif [[ "$ext" == "txt" ]]; then
        echo "---"
        head -n 25 "$local_file"
      fi
    fi
  '

  local out key line rel
  out=$(
    awk -F'\t' -v cf="$cat_filter" '
      BEGIN { OFS="\t" }
      cf != "" && index(tolower($3), tolower(cf)) != 1 { next }
      {
        sz = $1
        if      (sz >= 1073741824) h = sprintf("%.1fG", sz/1073741824)
        else if (sz >= 1048576)    h = sprintf("%.1fM", sz/1048576)
        else if (sz >= 1024)       h = sprintf("%.0fK", sz/1024)
        else                       h = sprintf("%dB", sz)
        print sprintf("%-6s  %s", h, $3), h, $2, $3
      }
    ' "$idx" | fzf \
      --delimiter=$'\t' \
      --with-nth=1 \
      --query="$query" \
      --ansi \
      --expect=enter,ctrl-n,ctrl-g,ctrl-s,ctrl-y,ctrl-r \
      --header='enter:open  ^N:nvim-text  ^G:gui  ^S:save-perm  ^Y:copy-url  ^R:sync' \
      --preview="$preview_cmd" \
      --preview-window='right:45%:wrap'
  ) || return 0

  key=${out%%$'\n'*}
  line=${out#*$'\n'}
  [[ -z $line || $line == $key ]] && {
    [[ $key == ctrl-r ]] && { _mdb_sync && _mdb_browse "$query" "$cat_filter"; }
    return 0
  }
  rel=${line##*$'\t'}

  case $key in
    ctrl-r) _mdb_sync && _mdb_browse "$query" "$cat_filter" ;;
    ctrl-y)
      local enc=$(_mdb_url_encode "$rel")
      print -rn -- "${MDBOOKS_BASE_URL%/}/$enc" | _mdb_copy
      print -u2 "mdbooks: copied URL for $rel"
      ;;
    ctrl-s)
      local saved
      saved=$(_mdb_fetch "$rel" 1) && print -u2 "mdbooks: saved permanently → $saved"
      ;;
    ctrl-n)
      _mdb_read "$rel" nvim
      ;;
    ctrl-g)
      local f=$(_mdb_fetch "$rel" 0) && _mdb_open_gui "$f"
      ;;
    enter|*)
      _mdb_read "$rel" "$MDBOOKS_READER"
      ;;
  esac
}

# -- Saved library browser --------------------------------------------------
_mdb_saved() {
  if [[ ! -d $MDBOOKS_DIR ]]; then
    print -u2 "mdbooks: no saved books yet ($MDBOOKS_DIR)"
    return 0
  fi
  local out key file
  out=$(
    find "$MDBOOKS_DIR" -type f ! -name '*.part' | sort | sed "s|^$MDBOOKS_DIR/||" \
      | fzf --expect=enter,ctrl-n,ctrl-g \
            --header='[SAVED LIBRARY] enter:open  ^N:nvim-text  ^G:gui'
  ) || return 0
  key=${out%%$'\n'*}
  file=${out#*$'\n'}
  [[ -z $file || $file == $key ]] && return 0
  local full="$MDBOOKS_DIR/$file"
  case $key in
    ctrl-n) _mdb_open_file "$full" nvim ;;
    ctrl-g) _mdb_open_gui "$full" ;;
    *)      _mdb_open_file "$full" "$MDBOOKS_READER" ;;
  esac
}

# -- Category picker & stats ------------------------------------------------
_mdb_cat() {
  _mdb_ensure_index || return 1
  local idx=$(_mdb_index_file)
  local cat=${1:-}
  if [[ -z $cat ]]; then
    cat=$(awk -F'\t' '{ split($3, a, "/"); print a[1] }' "$idx" | sort | uniq -c | sort -rn \
      | fzf --header='Select category' | awk '{print $2}')
  fi
  [[ -n $cat ]] && _mdb_browse "" "${cat}/"
}

_mdb_stats() {
  _mdb_ensure_index || return 1
  local idx=$(_mdb_index_file)
  print "Catalog: $idx"
  print "Total files: $(wc -l < "$idx")"
  print "\nBy category:"
  awk -F'\t' '{ split($3, a, "/"); c[a[1]]++; s[a[1]]+=$1 }
    END { for (k in c) printf "  %-34s %5d files  (%6.2f GB)\n", k, c[k], s[k]/1073741824 }' "$idx" | sort -k2 -rn
  print "\nBy extension:"
  awk -F'\t' '{ n=split($3, a, "."); e=(n>1 ? tolower(a[n]) : "(none)"); c[e]++ }
    END { for (k in c) printf "  %-10s %5d\n", k, c[k] }' "$idx" | sort -k2 -rn
}

# -- Main dispatcher --------------------------------------------------------
mdbooks() {
  _mdb_deps || return 1
  local cmd=${1:-}
  case $cmd in
    "")     _mdb_browse ;;
    sync)   _mdb_sync ;;
    cat)    shift; _mdb_cat "$@" ;;
    saved)  _mdb_saved ;;
    save)   shift; _mdb_save_last "$@" ;;
    clean)
      rm -rf "$MDBOOKS_CACHE/books"
      print -u2 "mdbooks: cleared temp book cache (saved books in $MDBOOKS_DIR untouched)"
      ;;
    stats)  _mdb_stats ;;
    cache)
      print "Index:   $(_mdb_index_file)"
      print "Temp:    $MDBOOKS_CACHE/books"
      print "Saved:   $MDBOOKS_DIR"
      du -sh "$MDBOOKS_DIR" "$MDBOOKS_CACHE" 2>/dev/null || true
      ;;
    -h|--help|help)
      awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$_MDB_FILE" ;;
    *)      _mdb_browse "$*" ;;
  esac
}

alias mdb='mdbooks'
