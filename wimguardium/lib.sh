# lib.sh -- shared by every WIMguardium shell script: logging, reading settings, and
# replacing served files safely. Source it after setting LOG_TAG:
#
#   LOG_TAG=winmedia
#   for WG_LIB in "${0%/*}/lib.sh" "${0%/*}/../lib.sh" /usr/local/lib/wimguardium/lib.sh; do
#     [ -f "$WG_LIB" ] && break; done; . "$WG_LIB"
#
# (In the image the scripts are in /usr/local/bin and this file in /usr/local/lib/wimguardium;
# in the repository it sits next to them.)

# ---------------------------------------------------------------- logging
# One format for every part of the container: "[tag] message", on stderr (so a function's
# output on stdout stays clean for $(...)).
log(){ echo "[${LOG_TAG:-wimguardium}] $*" >&2; }
warn(){ log "WARNING: $*"; }
die(){ log "ERROR: $*"; exit 1; }

# ---------------------------------------------------------------- settings
# setting_bool NAME DEFAULT -> true when the variable NAME is "true" (any case), else false.
setting_bool(){
  local v="${!1:-$2}"; v="${v,,}"; v="${v//[[:space:]]/}"
  [ "$v" = true ]
}
# setting_choice NAME DEFAULT ALLOWED... -> prints the variable NAME's value (lower case) if
# it is one of ALLOWED, else DEFAULT, with a warning for anything other than empty.
setting_choice(){
  local name="$1" def="$2" raw v x; shift 2
  raw="${!name:-}"; v="${raw,,}"; v="${v//[[:space:]]/}"
  [ -z "$v" ] && { printf '%s' "$def"; return; }
  for x in "$@"; do [ "$v" = "$x" ] && { printf '%s' "$v"; return; }; done
  warn "$name='$raw' is not one of: $*; using $def"
  printf '%s' "$def"
}

# ---------------------------------------------------------------- files
# put SRC DEST -> DEST becomes a copy of SRC, swapped in whole and only when they differ
# (a device reading DEST never sees a half-written file). Fails only if it can't write.
put(){
  mkdir -p "$(dirname "$2")"
  cmp -s "$1" "$2" 2>/dev/null && return 0
  cp "$1" "$2.new" && mv -f "$2.new" "$2"
}
# write_atomic FILE -> FILE gets the content on stdin, swapped in whole.
write_atomic(){ local t="$1.tmp.$$"; cat > "$t" && mv -f "$t" "$1"; }
# same SRC DEST -> true when DEST exists with the same content as SRC.
same(){ cmp -s "$1" "$2" 2>/dev/null; }
# swap_dir NEW DEST -> the directory NEW replaces DEST in one step (the old one is removed).
swap_dir(){
  rm -rf "$2.old"
  [ -e "$2" ] && mv "$2" "$2.old"
  mv "$1" "$2" && rm -rf "$2.old"
}
# tree_listing DIR -> one line per file (path, size, time): a cheap fingerprint of a folder.
tree_listing(){ ( cd "$1" 2>/dev/null && find -L . -type f -printf '%p %s %T@\n' | sort ); }
