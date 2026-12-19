#!/system/bin/sh
# grants.sh run | list
# Applies the manifest's "post_boot_grants" (runtime permissions) once per package build, after boot.
# Default-permission files are only applied by Android on first boot or after an OTA, so a package that
# was added systemlessly later would otherwise start with no grants. A grant the user revokes later is
# not re-applied: each (package, versionCode) is handled once.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
DONE=$STATE/grants.done; touch "$DONE"
case "$1" in
  run)
    manifest_prepare || exit 3
    while IFS="$TAB" read -r id vc ver loc dir status part; do
      [ -n "$id" ] || continue
      gf=$STORE/$id/.grants; [ -f "$gf" ] || continue
      grep -qx "$id:$vc" "$DONE" && continue
      idx=$(pkg_index "$id"); pname=$(jget "packages.$idx.package")
      [ -n "$pname" ] || continue
      [ -n "$(inst_vcode "$pname")" ] || { glog "grants: $pname not installed yet"; continue; }
      ok=0; bad=0
      while read -r perm; do
        case "$perm" in ""|*[!A-Za-z0-9_.]*) continue ;; esac
        if pm grant --user 0 "$pname" "$perm" >/dev/null 2>&1; then ok=$((ok + 1)); else bad=$((bad + 1)); fi
      done < "$gf"
      glog "grants: $pname $ok granted, $bad refused"
      echo "$id:$vc" >> "$DONE"
    done < "$PKGS" ;;
  list) for g in "$STORE"/*/.grants; do [ -f "$g" ] || continue; d=${g%/.grants}; echo "${d##*/}: $(tr '\n' ' ' < "$g")"; done ;;
  *) echo "usage: grants.sh run|list"; exit 2 ;;
esac
exit 0
