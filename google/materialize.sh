#!/system/bin/sh
# materialize.sh [--boot]
# Build the systemless payload ($MODDIR/system/...) from packages.tsv + the store. Idempotent.
# Nothing outside the module directory is touched: the system partition stays unmodified.
# Partition prefixes follow the Magisk/KernelSU convention: product -> system/product, system_ext -> system/system_ext.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
LIST=$STATE/materialized.list
PARTIAL=$STATE/materialized.partial   # paths a failed or interrupted build may have created: cleaned up by the next successful build
ctx() { chcon -R u:object_r:system_file:s0 "$1" >/dev/null 2>&1; }
# remove a path we created, then any parent directories that became empty (never the module's system/ itself)
drop_path() {
  rm -rf "$MODDIR/$1"; _d=${1%/*}
  while [ "$_d" != system ] && [ "$_d" != "${_d%/*}" ] && rmdir "$MODDIR/$_d" 2>/dev/null; do _d=${_d%/*}; done
}
remove_listed() {
  for _lf in "$LIST" "$PARTIAL"; do
    [ -f "$_lf" ] || continue
    while read -r p; do case "$p" in system/*) drop_path "$p" ;; esac; done < "$_lf"
  done
  rm -f "$PARTIAL"
}

if [ -f "$STATE/QUARANTINE" ]; then
  remove_listed; glog "materialize: quarantined, payload removed"; rm -f "$STATE/materialize.pending"; exit 0
fi

case "$1" in
  --pending)
    [ -f "$STATE/materialize.pending" ] || exit 0
    glog "materialize: finishing an interrupted build" ;;
  --boot)
    # Cheap at every boot. Rebuild when a build was interrupted, when the payload is missing paths (fresh module
    # update), or when a payload exists but nothing is deployed any more.
    need=0
    [ -f "$STATE/materialize.pending" ] && need=1
    if [ $need = 0 ]; then
      if [ -s "$PKGS" ]; then
        if [ -s "$LIST" ]; then while read -r p; do [ -e "$MODDIR/$p" ] || need=1; done < "$LIST"; else need=1; fi
      else
        [ -s "$LIST" ] && need=1
      fi
    fi
    [ $need = 0 ] && exit 0
    glog "materialize: rebuilding payload at boot" ;;
esac

touch "$STATE/materialize.pending"      # cleared only after a complete, verified build
NEW=$STATE/materialized.new
[ -s "$NEW" ] && cat "$NEW" >> "$PARTIAL"      # a build that was killed halfway: remember what it may have created
: > "$NEW"
rc=0
while IFS="$TAB" read -r id vc ver loc dir status part; do
  [ -n "$id" ] || continue
  [ "$status" = failed ] && continue
  [ -n "$part" ] || part=system
  case "$part" in system|product|system_ext) ;; *) glog "materialize: bad partition for $id"; continue ;; esac
  src=$STORE/$id
  [ -d "$src" ] || { glog "materialize: $id missing from store"; continue; }
  pfx=$(part_prefix "$part")
  if [ "$loc" != "-" ]; then
    case "$loc" in app|priv-app) ;; *) glog "materialize: bad location for $id"; continue ;; esac
    safe_name "$dir" || { glog "materialize: bad dir for $id"; continue; }
    dst=$MODDIR/$pfx/$loc/$dir
    echo "$pfx/$loc/$dir" >> "$NEW"              # recorded BEFORE it is created
    rm -rf "$dst"; mkdir -p "$dst" || { rc=1; break; }
    for f in "$src"/*; do
      [ -f "$f" ] || continue
      ln "$f" "$dst/${f##*/}" 2>/dev/null || cp -p "$f" "$dst/${f##*/}" || rc=1
    done
    [ -d "$src/.lib" ] && cp -rp "$src/.lib" "$dst/lib"
    chmod 755 "$dst"; find "$dst" -type d -exec chmod 755 {} + 2>/dev/null; find "$dst" -type f -exec chmod 644 {} + 2>/dev/null
    ctx "$dst"
    fail_point materialize_mid || { rc=1; break; }
    crash_point materialize_mid
  fi
  if [ -d "$src/.extras" ]; then
    ( cd "$src/.extras" && find . -type f ) | while read -r e; do
      e=${e#./}
      case "$e" in */*) ;; *) continue ;; esac
      echo "system/$e" >> "$NEW"
      mkdir -p "$MODDIR/system/${e%/*}"
      cp -p "$src/.extras/$e" "$MODDIR/system/$e" && chmod 644 "$MODDIR/system/$e" && ctx "$MODDIR/system/$e"
    done
  fi
done < "$PKGS"
[ $rc = 0 ] || { glog "materialize: failed"; cat "$NEW" >> "$PARTIAL"; exit 1; }

# remove paths we created earlier (a finished build, or a failed one) that are no longer wanted
for _lf in "$LIST" "$PARTIAL"; do
  [ -f "$_lf" ] || continue
  while read -r p; do
    grep -qx "$p" "$NEW" || case "$p" in system/*) drop_path "$p" ;; esac
  done < "$_lf"
done
# post-condition: everything the new list promises must exist
while read -r p; do [ -e "$MODDIR/$p" ] || { glog "materialize: missing $p after build"; exit 1; }; done < "$NEW"
mv -f "$NEW" "$LIST"
rm -f "$STATE/materialize.pending" "$PARTIAL"
glog "materialize: $(wc -l < "$LIST") path(s) in module payload"
exit 0
