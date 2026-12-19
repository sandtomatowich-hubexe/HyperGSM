#!/system/bin/sh
# remove.sh <id> [force] | --all
# Removes a package from the systemless payload. User data is never touched; any update the user
# installed from the Play Store stays on the device as a normal app.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
manifest_prepare || { echo "manifest invalid"; exit 3; }
if [ "$1" = "--all" ]; then
  sh "$G_DIR/deploy.sh" recover
  touch "$STATE/materialize.pending"
  : > "$PKGS.tmp"; mv -f "$PKGS.tmp" "$PKGS"; crash_point remove_mid
  rm -rf "$STORE"/*; rm -f "$STATE/profile"
  sh "$G_DIR/materialize.sh" --pending; touch "$STATE/pending_reboot"; glog "remove: all packages"; echo "removed all"; exit 0
fi
id=$1; force=$2
safe_name "$id" || { echo "invalid id"; exit 2; }
row=$(pk_row "$id"); [ -n "$row" ] || { echo "not managed by HyperGSM"; exit 0; }
idx=$(pkg_index "$id")
if [ "$(jget "packages.$idx.core")" = true ] && [ "$force" != force ]; then
  echo "core package: remove it by switching the profile to None"; exit 4
fi
# refuse when another managed package depends on it
for other in $(cut -f1 "$PKGS"); do
  [ "$other" = "$id" ] && continue
  oidx=$(pkg_index "$other"); n=$(jget "packages.$oidx.requires.#"); i=0
  while [ "$i" -lt "${n:-0}" ]; do
    [ "$(jget "packages.$oidx.requires.$i")" = "$id" ] && [ "$force" != force ] && { echo "needed by $other"; exit 5; }
    i=$((i + 1))
  done
done
sh "$G_DIR/deploy.sh" recover
cp -f "$PKGS" "$PKGS.bak"
touch "$STATE/materialize.pending"
pk_drop "$id"; crash_point remove_mid; rm -rf "$STORE/$id"
sh "$G_DIR/materialize.sh" --pending || { cp -f "$PKGS.bak" "$PKGS"; echo "failed"; exit 1; }
touch "$STATE/pending_reboot"; glog "remove: $id"; echo "removed $id"
exit 0
