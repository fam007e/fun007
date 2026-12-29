# libgen.zsh - browse Library Genesis (libgen.li) with fzf
#
# Requires: curl, jq, fzf
# Install:  source ~/.config/zsh/libgen.zsh
#
# Usage:
#   lg                        browse latest added editions
#   lg last [N]               same, N records (default 200)
#   lg search [-f fmt] <q>    search libgen (scrape + batch API, all pages)
#   lg find [-f fmt] <q>      fuzzy search via OpenLibrary → ISBN → libgen
#   lg paper <q>              search papers via CrossRef → DOI → libgen
#   lg isbn <isbn>            look up by ISBN
#   lg doi <doi>              look up by DOI
#   lg md5 <md5>              look up by MD5
#   lg mirror [url]           show or set the active mirror
#   lg <query>                alias for lg search
#
# fzf keys: enter = hybrid read (GUI/nvim), ctrl-n = nvim text (tmux popup/split),
#           ctrl-g = GUI (mupdf/okular), ctrl-s = save permanently to LIBGEN_DIR,
#           ctrl-o = open ads page in browser, ctrl-a = Anna's Archive,
#           ctrl-m = pick mirror, ctrl-y = copy URL, ctrl-j = raw JSON
#
# Commands (extra):
#   lg saved                  browse & read permanently saved books
#   lg save                   save the last-read temp book permanently
#   lg clean                  clear temporary cached downloads (keeps saved)
#
# Format filter:
#   Set LIBGEN_FMT=pdf to show only PDFs (also pdf,djvu for multiple).
#   Or use -f flag: lg search -f pdf <query>
#
# Env:
#   LIBGEN_HOST      mirror URL (auto-detected from pool if empty)
#   LIBGEN_MIRRORS   space-separated mirror pool to probe
#   LIBGEN_FMT       default format filter (e.g. "pdf" or "pdf,djvu")
#   LIBGEN_OPEN      URL opener command (default: open / xdg-open)
#   LIBGEN_MAX_DAYS  max days to search back for lg last (default: 14)
#   LIBGEN_DIR       permanent book library (default: ~/Documents/Books/LibGen)
#   LIBGEN_CACHE     temp book cache (default: ~/.cache/libgen)
#   LIBGEN_READER    auto | mupdf | okular | nvim | bat (default: auto)
#   LIBGEN_TMUX_MODE popup | split | current (default: popup when inside tmux)

# -- Configuration ----------------------------------------------------------
: ${LIBGEN_HOST:=}
: ${LIBGEN_FMT:=}
: ${LIBGEN_MAX_DAYS:=14}
: ${LIBGEN_DIR:=${HOME}/Documents/Books/LibGen}
: ${LIBGEN_CACHE:=${XDG_CACHE_HOME:-${HOME}/.cache}/libgen}
: ${LIBGEN_READER:=auto}
: ${LIBGEN_TMUX_MODE:=popup}
_LG_MIRRORS=(${=LIBGEN_MIRRORS:-https://libgen.li https://libgen.la https://libgen.vg https://libgen.bz https://libgen.gl})
_LG_FILE="${${(%):-%x}:A}"
[[ -f $_LG_FILE ]] || _LG_FILE="${0:A}"
[[ -f $_LG_FILE ]] || _LG_FILE="$HOME/.config/zsh/libgen.zsh"

# -- Dependencies -----------------------------------------------------------
_lg_deps() {
  local c
  for c in curl jq fzf; do
    (( $+commands[$c] )) || { print -u2 "libgen: missing $c"; return 1; }
  done
}

# -- Mirror selection -------------------------------------------------------
_lg_host() {
  [[ -n $LIBGEN_HOST ]] && { print -r -- "$LIBGEN_HOST"; return; }
  local h
  for h in $_LG_MIRRORS; do
    if curl -fsSo /dev/null --max-time 5 -A 'Mozilla/5.0 (zsh-libgen)' \
         "$h/json.php?object=e&ids=1" 2>/dev/null; then
      LIBGEN_HOST=$h
      print -r -- "$h"
      return
    fi
  done
  print -u2 "libgen: all mirrors unreachable"
  return 1
}

# -- Utilities --------------------------------------------------------------
_lg_open() {
  local opener=${LIBGEN_OPEN:-}
  [[ -z $opener ]] && { (( $+commands[open] )) && opener=open || opener=xdg-open; }
  "$opener" "$1" >/dev/null 2>&1 &
}

_lg_copy() {
  if   (( $+commands[pbcopy] ));  then pbcopy
  elif (( $+commands[wl-copy] )); then wl-copy
  elif (( $+commands[xclip] ));   then xclip -selection clipboard
  else cat >/dev/null; return 1; fi
}

_lg_date() {               # offset in days: -1=tomorrow, 0=today, N=N days ago
  local d=$1
  if   (( d == -1 )); then date -d tomorrow      +%F 2>/dev/null || date -v+1d    +%F 2>/dev/null
  elif (( d ==  0 )); then date +%F
  else                      date -d "$d days ago" +%F 2>/dev/null || date -v-${d}d +%F 2>/dev/null
  fi
}

# -- API wrapper (with auto-retry on mirror failure) -------------------------
_lg_api() {
  local host
  host=$(_lg_host) || return 1
  local -a args=(); local kv
  for kv in "$@"; do args+=(--data-urlencode "$kv"); done
  local r
  r=$(curl -fsSG --max-time 30 -A 'Mozilla/5.0 (zsh-libgen)' \
       "$host/json.php" "${args[@]}" 2>/dev/null)
  if [[ -z $r ]]; then
    LIBGEN_HOST=; host=$(_lg_host) || return 1
    r=$(curl -fsSG --max-time 30 -A 'Mozilla/5.0 (zsh-libgen)' \
         "$host/json.php" "${args[@]}") || return
  fi
  [[ $r == '{"error"'* ]] && { print -u2 "libgen: API error: $r"; return 1; }
  print -r -- "$r"
}

# -- Normalisation -----------------------------------------------------------
# json.php returns {id: record, ...} or []; normalise to [{...record..., _k:id}]
_LG_NORM='(if type=="object" then (to_entries|map(.value + {_k: .key})) else . end)
  | map(select(type=="object"))'

# -- Enrich with file extension/size ----------------------------------------
# stdin: JSON array of edition objects → stdout: same array with extension/filesize
# injected into each .files[].* entry via a batch object=f lookup.
_lg_enrich() {
  local arr fids fdata
  arr=$(cat)
  [[ -z $arr || $arr == '[]' ]] && { print '[]'; return; }
  fids=$(print -r -- "$arr" | jq -r '
    [.[].files // {} |
     if type=="object" then to_entries[].value.f_id else .[].f_id end]
    | unique | .[] // empty' 2>/dev/null | head -200 | paste -sd,)
  if [[ -n $fids ]]; then
    fdata=$(_lg_api object=f ids="$fids" fields='extension,filesize' 2>/dev/null)
    if [[ -n $fdata && $fdata != '[]' && $fdata != '{}' ]]; then
      print -r -- "$arr" | jq --argjson fm "$fdata" '
        map(.files = ((.files // {}) |
          if type=="object" then
            to_entries | map(
              .value += ($fm[.value.f_id] // {} | {extension, filesize})
            ) | from_entries
          else . end))'
      return
    fi
  fi
  print -r -- "$arr"
}

# -- Dynamic-width row formatting --------------------------------------------
# stdin: enriched JSON array → stdout: id<TAB>formatted-display-line
_lg_rows() {
  local limit=${1:-0} fmt=${2:-${LIBGEN_FMT:-}}
  local w=${COLUMNS:-80}
  # Reserve: year(4) + ext(5) + size(7) + gaps(10) = 26
  local avail=$(( w - 26 ))
  local aw=$(( avail * 28 / 100 ))             # ~28 % for author
  local tw=$(( avail - aw ))                     # rest for title
  (( aw < 10 )) && aw=10; (( aw > 40 )) && aw=40
  (( tw < 15 )) && tw=15

  local filter_jq='.'
  if [[ -n $fmt ]]; then
    local pat="${fmt//,/|}"
    filter_jq='map(select(._ext == "" or (._ext | test("^('"$pat"')$"; "i"))))'
  fi
  local limit_jq='.'
  (( limit > 0 )) && limit_jq=".[0:$limit]"

  jq -r --argjson tw "$tw" --argjson aw "$aw" '
    # derive first-file extension & size for every record
    map(. + {
      _ext:   ((.files // {}) | [if type=="object" then to_entries[].value
               else .[] end] | map(select(.extension // "" | . != ""))
               | .[0].extension // ""),
      _fsize: ((.files // {}) | [if type=="object" then to_entries[].value
               else .[] end] | map(select(.filesize // "" | . != ""))
               | .[0].filesize // "")
    }) |
    sort_by(._k | tonumber? // 0) | reverse |
    '"$limit_jq"' |
    '"$filter_jq"' |
    .[] |
    (.e_id // ._k // .id // "") as $id |
    # pad / truncate title and author to computed widths
    (((.title  // "")|gsub("[\\r\\n\\t]+";" "))
      | . + (" " * ([($tw - length), 0] | max)) | .[:$tw]) as $title |
    (((.author // "")|gsub("[\\r\\n\\t]+";" "))
      | . + (" " * ([($aw - length), 0] | max)) | .[:$aw]) as $auth |
    (.year // ""  | . + "    " | .[:4]) as $yr |
    (._ext        | . + "     " | .[:5]) as $ext |
    (._fsize |
      if   . == "" or . == null                  then "       "
      elif (tonumber? // 0) >= 1073741824        then "\(. | tonumber/1073741824*10|floor/10)G"
      elif (tonumber? // 0) >= 1048576           then "\(. | tonumber/1048576*10|floor/10)M"
      elif (tonumber? // 0) >= 1024              then "\(. | tonumber/1024|floor)K"
      elif (tonumber? // 0) > 0                  then "\(.)B"
      else "       " end
      | . + "       " | .[:7]) as $sz |
    "\($id)\t\($title) \($auth) \($yr) \($ext) \($sz)"
  '
}

# Column header matching _lg_rows widths
_lg_header() {
  local w=${COLUMNS:-80}
  local avail=$(( w - 26 ))
  local aw=$(( avail * 28 / 100 )); local tw=$(( avail - aw ))
  (( aw < 10 )) && aw=10; (( aw > 40 )) && aw=40
  (( tw < 15 )) && tw=15
  printf "%-${tw}s %-${aw}s %-4s %-5s %-7s" "Title" "Author" "Year" "Fmt" "Size"
}

# -- Preview one edition (called by fzf --preview) ---------------------------
_lg_show() {
  local id=$1 ej fids fdata
  ej=$(_lg_api object=e ids="$id" fields='*' addkeys='*') || return
  # Fetch file extension/size for the preview's file list
  fids=$(print -r -- "$ej" | jq -r '
    '"$_LG_NORM"' | .[0].files // {} |
    if type=="object" then [to_entries[].value.f_id] else [.[].f_id] end |
    .[] // empty' 2>/dev/null | paste -sd,)
  fdata='{}'
  [[ -n $fids ]] && {
    fdata=$(_lg_api object=f ids="$fids" fields='extension,filesize' 2>/dev/null) || fdata='{}'
  }
  [[ $fdata == '[]' ]] && fdata='{}'

  print -r -- "$ej" | jq -r --argjson fm "$fdata" '
    '"$_LG_NORM"' | .[0] // {} |
    "ID:        \(.e_id // ._k // "")",
    "Title:     \((.title // "")|gsub("[\\r\\n\\t]+";" "))",
    "Author:    \((.author // "")|gsub("[\\r\\n\\t]+";" "))",
    "Publisher: \((.publisher // "")|gsub("[\\r\\n\\t]+";" "))",
    "Year:      \(.year // "")   Pages: \(.pages // "")",
    "Language:  \((.add // {}) | if type=="object" then (to_entries|map(.value))
                 else . end | map(select(.name_en=="Language" or .key=="101")
                 | .value) | join(", "))",
    "ISBN:      \((.add // {}) | if type=="object" then (to_entries|map(.value))
                 else . end | map(select(.name_en=="ISBN" or .key=="505")
                 | .value) | unique | join(", "))",
    "Edition:   \(.edition // "")",
    "Series:    \(.series_name // "")",
    "Added:     \(.time_added // "")",
    "Files:     \((.files // {}) | if type=="object" then (to_entries|map(.value))
                 else . end | length)",
    "",
    (((.files // {}) | if type=="object" then (to_entries|map(.value))
      else . end)[]? | . as $f |
      "  " + (.md5 // "?") +
      (($fm[$f.f_id] // {}) |
        (if .extension and .extension != "" then "  " + .extension else "" end) +
        (if .filesize then
           if   (.filesize|tonumber? // 0) >= 1048576
           then "  \(.filesize|tonumber/1048576*10|floor/10)M"
           elif (.filesize|tonumber? // 0) >= 1024
           then "  \(.filesize|tonumber/1024|floor)K"
           elif (.filesize|tonumber? // 0) > 0
           then "  \(.filesize)B"
           else "" end
         else "" end)))' 2>/dev/null
}

_lg_json() { _lg_api object=e ids="$1" fields='*' addkeys='*' | jq -C .; }

# First md5 of an edition (for the ads-page link)
_lg_md5_of() {
  _lg_api object=e ids="$1" fields=e_id addkeys=none 2>/dev/null |
    jq -r ''"$_LG_NORM"' | .[0].files // {} |
      if type=="object" then (to_entries|map(.value)) else . end |
      .[0].md5 // empty'
}

# Alternate download/mirror URLs for an MD5
_lg_alt_urls() {
  local md5=$1 m
  for m in $_LG_MIRRORS; do print -r -- "$m/ads.php?md5=$md5"; done
  print -r -- "https://en.annas-archive.gl/md5/$md5"
  print -r -- "https://libgen.xyz/book/$md5"
  print -r -- "https://libgen.pw/book/$md5"
  print -r -- "https://libgen.me/book/$md5"
}

# -- Hybrid download, save & reader helpers ---------------------------------
_lg_edition_filename() {
  local id=$1 md5=$2
  local ej fids fdata ext="" title="" author="" year=""
  ej=$(_lg_api object=e ids="$id" fields='e_id,title,author,year' addkeys=none 2>/dev/null)
  if [[ -n $ej && $ej != '[]' ]]; then
    title=$(print -r -- "$ej" | jq -r ''"$_LG_NORM"' | .[0].title // empty' 2>/dev/null)
    author=$(print -r -- "$ej" | jq -r ''"$_LG_NORM"' | .[0].author // empty' 2>/dev/null)
    year=$(print -r -- "$ej" | jq -r ''"$_LG_NORM"' | .[0].year // empty' 2>/dev/null)
    fids=$(print -r -- "$ej" | jq -r ''"$_LG_NORM"' | .[0].files // {} |
      if type=="object" then [to_entries[].value.f_id] else [.[].f_id] end | .[0] // empty' 2>/dev/null)
    if [[ -n $fids ]]; then
      fdata=$(_lg_api object=f ids="$fids" fields='extension' 2>/dev/null)
      ext=$(print -r -- "$fdata" | jq -r '.[].extension // empty' 2>/dev/null | head -1)
    fi
  fi
  [[ -z $ext ]] && ext="pdf"
  local name="${title:-$md5}"
  [[ -n $author ]] && name="${name}-${author}"
  [[ -n $year ]] && name="${name}-${year}"
  # Linux-friendly lowercase kebab-case filename
  name=$(print -r -- "$name" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/-+/-/g; s/^-|-$//g')
  [[ -z $name ]] && name="$md5"
  name=${name[1,140]}
  print -r -- "${name}.${ext:l}"
}

_lg_resolve_get_url() {
  local md5=$1 host=$2
  local html key_path m
  for m in "$host" $_LG_MIRRORS; do
    [[ -z $m ]] && continue
    html=$(curl -fsSL --max-time 12 -A 'Mozilla/5.0 (zsh-libgen)' "$m/ads.php?md5=$md5" 2>/dev/null) || continue
    key_path=$(print -r -- "$html" | grep -oE 'get\.php\?md5=[0-9a-fA-F]+&amp;key=[A-Za-z0-9]+|get\.php\?md5=[0-9a-fA-F]+&key=[A-Za-z0-9]+' | head -1)
    key_path=${key_path//&amp;/&}
    if [[ -n $key_path ]]; then
      print -r -- "$m/$key_path"
      return 0
    fi
  done
  return 1
}

# _lg_fetch_file <id> <md5> [perm=0|1]
_lg_fetch_file() {
  local id=$1 md5=$2 perm=${3:-0}
  local fname
  fname=$(_lg_edition_filename "$id" "$md5")
  local perm_file="$LIBGEN_DIR/$fname"
  local tmp_file="$LIBGEN_CACHE/books/$fname"

  if (( perm )); then
    [[ -s $perm_file ]] && { print -r -- "$perm_file"; return 0; }
    if [[ -s $tmp_file ]]; then
      mkdir -p "$LIBGEN_DIR"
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

  local host; host=$(_lg_host 2>/dev/null) || host="${_LG_MIRRORS[1]}"
  local get_url
  get_url=$(_lg_resolve_get_url "$md5" "$host") || {
    print -u2 "libgen: could not resolve direct download link for $md5 (try Ctrl-O for browser)"
    return 1
  }

  mkdir -p "${dest:h}"
  print -u2 "libgen: downloading $fname …"
  if curl -fL -C - --progress-bar -A 'Mozilla/5.0 (zsh-libgen)' -o "${dest}.part" "$get_url"; then
    mv -f "${dest}.part" "$dest"
    print -r -- "$dest"
  else
    print -u2 "libgen: download failed: $get_url"
    return 1
  fi
}

_lg_open_gui() {
  local file=$1
  if (( $+commands[mupdf] )); then
    setsid -f mupdf "$file" >/dev/null 2>&1
  elif (( $+commands[okular] )); then
    setsid -f okular "$file" >/dev/null 2>&1
  elif (( $+commands[xdg-open] )); then
    setsid -f xdg-open "$file" >/dev/null 2>&1
  else
    print -u2 "libgen: no GUI viewer found (install mupdf or okular)"
    return 1
  fi
}

_lg_open_nvim_text() {
  local file=$1
  local ext=${${file:e}:l}
  local txt_tmp=""
  local rtl_cmd=""
  [[ $file == *[ا-ي]* ]] && rtl_cmd='set rightleft'

  case $ext in
    txt|md|csv)
      txt_tmp=$file
      ;;
    doc)
      txt_tmp=$(mktemp /tmp/libgen-XXXXXX.txt)
      if (( $+commands[antiword] )); then antiword "$file" > "$txt_tmp" 2>/dev/null
      elif (( $+commands[catdoc] )); then catdoc "$file" > "$txt_tmp" 2>/dev/null
      else rm -f "$txt_tmp"; print -u2 "libgen: need antiword or catdoc for .doc"; return 1; fi
      ;;
    epub)
      if (( $+commands[pandoc] )); then
        txt_tmp=$(mktemp /tmp/libgen-XXXXXX.txt)
        pandoc "$file" -t plain -o "$txt_tmp" 2>/dev/null
      else
        print -u2 "libgen: pandoc not found for epub text; opening GUI"
        _lg_open_gui "$file"; return $?
      fi
      ;;
    pdf)
      if ! (( $+commands[pdftotext] )); then
        print -u2 "libgen: pdftotext not found; opening GUI"
        _lg_open_gui "$file"; return $?
      fi
      txt_tmp=$(mktemp /tmp/libgen-XXXXXX.txt)
      pdftotext -layout "$file" "$txt_tmp" 2>/dev/null
      local chars=$(wc -m < "$txt_tmp" 2>/dev/null || print 0)
      if (( chars < 120 )); then
        rm -f "$txt_tmp"
        print -u2 "libgen: scanned/image PDF ($chars chars) — opening in GUI viewer"
        _lg_open_gui "$file"; return $?
      fi
      ;;
    *)
      _lg_open_gui "$file"; return $?
      ;;
  esac

  local save_cmd=""
  local fname="${file:t}"
  local perm_dest="$LIBGEN_DIR/$fname"
  save_cmd="command! -nargs=0 SaveBook silent execute '!mkdir -p ' . shellescape('${LIBGEN_DIR}') . ' && cp -f ' . shellescape('${file}') . ' ' . shellescape('${perm_dest}') | echomsg 'Saved permanently -> ${perm_dest}'"

  local -a nvim_args=(
    -R
    -c "setlocal wrap linebreak nolist scrolloff=4"
    ${rtl_cmd:+-c "$rtl_cmd"}
    ${save_cmd:+-c "$save_cmd"}
    "$txt_tmp"
  )

  if [[ -n $TMUX && $LIBGEN_TMUX_MODE != current ]]; then
    if [[ $LIBGEN_TMUX_MODE == split ]]; then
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

  if [[ $txt_tmp != $file && $LIBGEN_TMUX_MODE != split ]]; then
    rm -f "$txt_tmp"
  fi
}

_lg_open_hybrid() {
  local file=$1 mode=${2:-$LIBGEN_READER}
  local ext=${${file:e}:l}
  case $mode in
    nvim)   _lg_open_nvim_text "$file" ;;
    bat)
      if [[ $ext == txt ]]; then bat --paging=always "$file"
      elif [[ $ext == pdf ]] && (( $+commands[pdftotext] )); then
        pdftotext -layout "$file" - | bat --paging=always -l txt
      else _lg_open_gui "$file"
      fi ;;
    mupdf)  setsid -f mupdf "$file" >/dev/null 2>&1 ;;
    okular) setsid -f okular "$file" >/dev/null 2>&1 ;;
    auto|*)
      case $ext in
        txt|doc) _lg_open_nvim_text "$file" ;;
        *)
          if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
            _lg_open_gui "$file"
          else
            _lg_open_nvim_text "$file"
          fi ;;
      esac ;;
  esac
}

# -- fzf picker with actions -------------------------------------------------
_lg_pick() {
  local input host hdr out key line l id md5 url f
  input=$(cat)
  [[ -z $input ]] && { print -u2 "libgen: no results"; return 1; }
  host=$(_lg_host 2>/dev/null) || host="${_LG_MIRRORS[1]}"
  hdr=$(_lg_header)
  [[ -n ${LIBGEN_FMT:-} ]] && hdr="[fmt: $LIBGEN_FMT]  $hdr"
  out=$(fzf --ansi --multi --delimiter=$'\t' --with-nth=2.. \
    --header "$hdr"$'\n'"enter:read  ^N:nvim  ^G:gui  ^S:save-perm  ^O:browser  ^A:anna  ^M:mirrors  ^Y:copy  ^J:JSON" \
    --expect=enter,ctrl-n,ctrl-g,ctrl-s,ctrl-o,ctrl-y,ctrl-j,ctrl-a,ctrl-m \
    --preview "zsh -c 'source ${(q)_LG_FILE}; _lg_show {1}'" \
    --preview-window 'right,55%,wrap' <<< "$input") || return
  key=${out%%$'\n'*}; line=${out#*$'\n'}
  [[ -z $line || $line == $key ]] && return
  while IFS= read -r l; do
    id=${l%%$'\t'*}
    case $key in
      ctrl-j) _lg_json "$id" | ${PAGER:-less -R} ;;
      *)
        md5=$(_lg_md5_of "$id")
        if [[ -z $md5 ]]; then
          url="$host/edition.php?id=$id"
          print "opening: $url"; _lg_open "$url"; continue
        fi
        case $key in
          ctrl-a)
            url="https://en.annas-archive.gl/md5/$md5"
            print "opening: $url"; _lg_open "$url" ;;
          ctrl-m)
            url=$(_lg_alt_urls "$md5" | fzf --height=40% --prompt="mirror ($md5)> ")
            [[ -n $url ]] && { print "opening: $url"; _lg_open "$url"; } ;;
          ctrl-y)
            url="$host/ads.php?md5=$md5"
            print -r -- "$url" | _lg_copy && print "copied: $url" ;;
          ctrl-o)
            url="$host/ads.php?md5=$md5"
            print "opening: $url"; _lg_open "$url" ;;
          ctrl-s)
            f=$(_lg_fetch_file "$id" "$md5" 1) && print -u2 "libgen: saved permanently → $f" ;;
          ctrl-n)
            f=$(_lg_fetch_file "$id" "$md5" 0) && {
              mkdir -p "$LIBGEN_CACHE"
              print -r -- "$id"$'\t'"$md5" > "$LIBGEN_CACHE/last"
              [[ $f == "$LIBGEN_CACHE/books/"* ]] && print -u2 "libgen: reading temp copy (run 'lg save' or ':SaveBook' in nvim to save permanently)"
              _lg_open_hybrid "$f" nvim
            } ;;
          ctrl-g)
            f=$(_lg_fetch_file "$id" "$md5" 0) && {
              mkdir -p "$LIBGEN_CACHE"
              print -r -- "$id"$'\t'"$md5" > "$LIBGEN_CACHE/last"
              [[ $f == "$LIBGEN_CACHE/books/"* ]] && print -u2 "libgen: reading temp copy (run 'lg save' to keep permanently)"
              _lg_open_gui "$f"
            } ;;
          enter|*)
            f=$(_lg_fetch_file "$id" "$md5" 0) && {
              mkdir -p "$LIBGEN_CACHE"
              print -r -- "$id"$'\t'"$md5" > "$LIBGEN_CACHE/last"
              [[ $f == "$LIBGEN_CACHE/books/"* ]] && print -u2 "libgen: reading temp copy (run 'lg save' or ':SaveBook' in nvim to save permanently)"
              _lg_open_hybrid "$f" "$LIBGEN_READER"
            } ;;
        esac ;;
    esac
  done <<< "$line"
}

_lg_save_last() {
  [[ -s "$LIBGEN_CACHE/last" ]] || { print -u2 "libgen: no recent book to save"; return 1; }
  local last_line id md5 saved
  last_line=$(<"$LIBGEN_CACHE/last")
  id=${last_line%%$'\t'*}
  md5=${last_line#*$'\t'}
  saved=$(_lg_fetch_file "$id" "$md5" 1) && print -u2 "libgen: saved permanently → $saved"
}

_lg_saved() {
  if [[ ! -d $LIBGEN_DIR ]]; then
    print -u2 "libgen: no saved books yet ($LIBGEN_DIR)"
    return 0
  fi
  local out key file
  out=$(
    find "$LIBGEN_DIR" -type f ! -name '*.part' | sort | sed "s|^$LIBGEN_DIR/||" \
      | fzf --expect=enter,ctrl-n,ctrl-g \
            --header='[SAVED LIBRARY] enter:open  ^N:nvim-text  ^G:gui'
  ) || return 0
  key=${out%%$'\n'*}
  file=${out#*$'\n'}
  [[ -z $file || $file == $key ]] && return 0
  local full="$LIBGEN_DIR/$file"
  case $key in
    ctrl-n) _lg_open_hybrid "$full" nvim ;;
    ctrl-g) _lg_open_gui "$full" ;;
    *)      _lg_open_hybrid "$full" "$LIBGEN_READER" ;;
  esac
}

# ============================================================================
#                              COMMANDS
# ============================================================================

# -- lg last: browse latest editions -----------------------------------------
_lg_last() {
  local n=${1:-200} d since until out
  (( n > 10000 )) && n=10000
  _lg_host >/dev/null || return 1       # cache mirror before pipeline
  for (( d = 0; d < LIBGEN_MAX_DAYS; d++ )); do
    since=$(_lg_date $d); until=$(_lg_date $(( d - 1 )))
    out=$(_lg_api object=e mode=last timefirst="$since" timelast="$until" \
            fields='e_id,title,author,publisher,year,pages') || return 1
    [[ $out != '[]' && $out != '{}' && -n $out ]] && break
  done
  # Normalise, sort newest-first, pre-slice, enrich, format, pick
  print -r -- "$out" \
    | jq ''"$_LG_NORM"' | sort_by(._k|tonumber? // 0) | reverse | .[0:'"$n"']' \
    | _lg_enrich | _lg_rows 0 | _lg_pick
}

# -- lg isbn / lg doi --------------------------------------------------------
_lg_lookup() {
  _lg_host >/dev/null || return 1
  _lg_api object=e "$1=$2" fields='e_id,title,author,publisher,year,pages' \
    | jq "$_LG_NORM" | _lg_enrich | _lg_rows | _lg_pick
}

# -- lg md5 ------------------------------------------------------------------
_lg_md5() {
  local md5=${1:l}
  [[ $md5 =~ '^[0-9a-f]{32}$' ]] || { print -u2 "libgen: invalid md5"; return 1; }
  _lg_host >/dev/null || return 1
  local eids
  eids=(${(f)"$(_lg_api object=f md5="$md5" | jq -r \
    '.[].editions // {} |
     if type=="object" then (to_entries|map(.value.e_id))
     else [.[].e_id] end | .[] // empty' 2>/dev/null)"})
  (( ${#eids} )) || { print -u2 "libgen: md5 not found"; return 1; }
  _lg_api object=e ids="${(j:,:)eids}" fields='e_id,title,author,publisher,year,pages' \
    | jq "$_LG_NORM" | _lg_enrich | _lg_rows | _lg_pick
}

# -- lg search: scrape index.php + batch API (all pages, format-aware) -------
_lg_search() {
  local fmt=${LIBGEN_FMT:-} q=""
  while [[ $1 == -* ]]; do
    case $1 in -f) fmt=$2; shift 2 ;; *) break ;; esac
  done
  q="$*"
  [[ -z $q ]] && { print -u2 "usage: lg search [-f fmt] <query>"; return 1; }
  local host; host=$(_lg_host) || return 1
  local page=1 max_pages=5 total_pages=1
  local html total pat
  local -a all_eids=() page_eids=()

  while (( page <= total_pages && page <= max_pages )); do
    html=$(curl -fsSG --max-time 30 -A 'Mozilla/5.0 (zsh-libgen)' \
      --data-urlencode "req=$q" --data-urlencode "res=100" \
      --data-urlencode "page=$page" "$host/index.php") || break
    # On first page, parse total pages from Paginator(id, pagesTotal, ...)
    if (( page == 1 )); then
      total=$(print -r -- "$html" \
        | sed -n 's/.*Paginator("[^"]*", *\([0-9]*\),.*/\1/p' | head -1)
      [[ -n $total && $total -gt 0 ]] && total_pages=$total
      (( total_pages > max_pages )) && total_pages=$max_pages
    fi
    # Extract edition IDs; optionally pre-filter by file format in HTML
    if [[ -n $fmt ]]; then
      pat="${fmt//,/|}"
      # Collapse newlines, split at <tr>, keep rows whose format <td> matches
      page_eids=(${(u)${(f)"$(print -r -- "$html" \
        | tr '\n' ' ' | sed 's/<tr/\n<tr/g' \
        | grep -iE "<td>($pat)</td>" \
        | grep -oE 'edition\.php\?id=[0-9]+' | cut -d= -f2)"}})
    else
      page_eids=(${(u)${(f)"$(print -r -- "$html" \
        | grep -oE 'edition\.php\?id=[0-9]+' | cut -d= -f2)"}})
    fi
    all_eids+=($page_eids)
    (( ${#page_eids} == 0 )) && break
    (( page++ ))
  done

  all_eids=(${(u)all_eids})
  (( ${#all_eids} > 300 )) && all_eids=(${all_eids[1,300]})
  (( ${#all_eids} )) || { print -u2 "libgen: no results"; return 1; }

  _lg_api object=e ids="${(j:,:)all_eids}" \
      fields='e_id,title,author,publisher,year,pages' \
    | jq "$_LG_NORM" | _lg_enrich | _lg_rows 0 "$fmt" | _lg_pick
}

# -- lg find: OpenLibrary fuzzy search → ISBN → libgen -----------------------
_lg_find() {
  local fmt=${LIBGEN_FMT:-} q=""
  while [[ $1 == -* ]]; do
    case $1 in -f) fmt=$2; shift 2 ;; *) break ;; esac
  done
  q="$*"
  [[ -z $q ]] && { print -u2 "usage: lg find [-f fmt] <query>"; return 1; }
  _lg_host >/dev/null || return 1

  print -u2 "libgen: searching OpenLibrary for '$q'…"
  local ol_json
  ol_json=$(curl -fsSG --max-time 15 -A 'Mozilla/5.0 (zsh-libgen)' \
    --data-urlencode "q=$q" --data-urlencode "limit=10" \
    --data-urlencode "fields=title,author_name,isbn" \
    "https://openlibrary.org/search.json") \
    || { print -u2 "libgen: OpenLibrary unreachable"; return 1; }

  # Show what OL matched
  local ol_title ol_author
  ol_title=$(print -r -- "$ol_json" | jq -r '.docs[0].title // empty' 2>/dev/null)
  ol_author=$(print -r -- "$ol_json" | jq -r '.docs[0].author_name[0] // empty' 2>/dev/null)
  [[ -n $ol_title ]] && print -u2 "  → $ol_title${ol_author:+ by $ol_author}"

  # Collect ≤2 ISBNs per work, ≤20 total
  local -a isbns
  isbns=(${(f)"$(print -r -- "$ol_json" | jq -r '
    [.docs[:10][] | (.isbn // [])[:2][]] | unique | .[:20][]' 2>/dev/null)"})
  (( ${#isbns} )) || { print -u2 "libgen: no ISBNs found on OpenLibrary"; return 1; }

  print -u2 "libgen: checking ${#isbns} ISBNs against libgen…"
  local -a all_eids=()
  local isbn out eid_list
  for isbn in "${isbns[@]}"; do
    out=$(_lg_api object=e isbn="$isbn" fields='e_id' 2>/dev/null)
    [[ -z $out || $out == '[]' || $out == '{}' ]] && continue
    eid_list=(${(f)"$(print -r -- "$out" | jq -r \
      ''"$_LG_NORM"' | .[]._k // empty' 2>/dev/null)"})
    all_eids+=($eid_list)
    (( ${#all_eids} >= 80 )) && break       # enough candidates
  done

  all_eids=(${(u)all_eids})
  (( ${#all_eids} )) || { print -u2 "libgen: no libgen editions found for those ISBNs"; return 1; }

  _lg_api object=e ids="${(j:,:)all_eids}" \
      fields='e_id,title,author,publisher,year,pages' \
    | jq "$_LG_NORM" | _lg_enrich | _lg_rows 0 "$fmt" | _lg_pick
}

# -- lg paper: CrossRef search → DOI → libgen --------------------------------
_lg_paper() {
  local fmt=${LIBGEN_FMT:-} q=""
  while [[ $1 == -* ]]; do
    case $1 in -f) fmt=$2; shift 2 ;; *) break ;; esac
  done
  q="$*"
  [[ -z $q ]] && { print -u2 "usage: lg paper [-f fmt] <query>"; return 1; }
  _lg_host >/dev/null || return 1

  print -u2 "libgen: searching CrossRef for '$q'…"
  local cr_json
  cr_json=$(curl -fsSG --max-time 15 -A 'Mozilla/5.0 (zsh-libgen)' \
    --data-urlencode "query=$q" --data-urlencode "rows=10" \
    "https://api.crossref.org/works") \
    || { print -u2 "libgen: CrossRef unreachable"; return 1; }

  local cr_title
  cr_title=$(print -r -- "$cr_json" | jq -r '.message.items[0].title[0] // empty' 2>/dev/null)
  [[ -n $cr_title ]] && print -u2 "  → $cr_title"

  local -a dois
  dois=(${(f)"$(print -r -- "$cr_json" | jq -r \
    '.message.items[].DOI // empty' 2>/dev/null)"})
  (( ${#dois} )) || { print -u2 "libgen: no DOIs found on CrossRef"; return 1; }

  print -u2 "libgen: checking ${#dois} DOIs against libgen…"
  local -a all_eids=()
  local doi out eid_list
  for doi in "${dois[@]}"; do
    out=$(_lg_api object=e doi="$doi" fields='e_id' 2>/dev/null)
    [[ -z $out || $out == '[]' || $out == '{}' ]] && continue
    eid_list=(${(f)"$(print -r -- "$out" | jq -r \
      ''"$_LG_NORM"' | .[]._k // empty' 2>/dev/null)"})
    all_eids+=($eid_list)
  done

  all_eids=(${(u)all_eids})
  (( ${#all_eids} )) || { print -u2 "libgen: no libgen editions found for those DOIs"; return 1; }

  _lg_api object=e ids="${(j:,:)all_eids}" \
      fields='e_id,title,author,publisher,year,pages' \
    | jq "$_LG_NORM" | _lg_enrich | _lg_rows 0 "$fmt" | _lg_pick
}

# -- Main dispatcher ---------------------------------------------------------
lg() {
  _lg_deps || return 1
  local cmd=${1:-last}
  (( $# )) && shift
  case $cmd in
    last)   _lg_last "$@" ;;
    search) _lg_search "$@" ;;
    find)   _lg_find "$@" ;;
    paper)  _lg_paper "$@" ;;
    isbn)   _lg_lookup isbn "$1" ;;
    doi)    _lg_lookup doi "$1" ;;
    md5)    _lg_md5 "$1" ;;
    saved)  _lg_saved ;;
    save)   _lg_save_last ;;
    clean)
      rm -rf "$LIBGEN_CACHE/books"
      print -u2 "libgen: cleared temp book cache (saved books in $LIBGEN_DIR untouched)" ;;
    mirror)
      if [[ -n $1 ]]; then LIBGEN_HOST=$1; print "mirror: $1"
      else
        _lg_host >/dev/null 2>&1
        print "mirror: ${LIBGEN_HOST:-(none reachable)}"
        print "pool:   ${_LG_MIRRORS[*]}"
      fi ;;
    -h|--help|help)
      awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$_LG_FILE" ;;
    *)      _lg_search "$cmd" "$@" ;;
  esac
}
