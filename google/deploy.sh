#!/system/bin/sh
# deploy.sh commit | recover
#   commit  : verify, stage and switch the whole plan in ONE journaled transaction
#   recover : idempotent crash recovery, run at every job start and at every boot before modules are mounted
#
# Transaction (the environment is always entirely the old set or entirely the new set):
#   1 prepare   build <id>.new for every changed package; nothing live changes. Failure => discard .new.
#   2 journal   save packages.tsv.prev, write the journal
#   3 swap      <id> -> <id>.old, <id>.new -> <id>
#   4 COMMIT    rename packages.tsv.next -> packages.tsv   (single atomic step)
#   5 payload   materialize.pending is set, the payload is rebuilt, then cleanup
# recover: journal + packages.tsv.next still present => not committed => roll back; otherwise roll forward.
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
NEXT=$STATE/packages.tsv.next; PREV=$STATE/packages.tsv.prev; JOURNAL=$STATE/journal

restore_old() { # put the previous store back (uses packages.tsv.prev as the list of what existed)
  for d in "$STORE"/*.old; do
    [ -d "$d" ] || continue
    id=${d##*/}; id=${id%.old}
    rm -rf "$STORE/$id"; mv "$d" "$STORE/$id"
  done
  for d in "$STORE"/*; do
    [ -d "$d" ] || continue
    id=${d##*/}; case "$id" in *.new|*.old) continue ;; esac
    [ -f "$PREV" ] && ! grep -q "^$id$TAB" "$PREV" && rm -rf "$d"
  done
  rm -rf "$STORE"/*.new
  [ -f "$PREV" ] && cp -f "$PREV" "$PKGS"
  rm -f "$NEXT" "$PREV" "$JOURNAL" "$STATE/TRIAL" "$STATE/pending_reboot"
  touch "$STATE/materialize.pending"
}

recover() {
  if [ -f "$JOURNAL" ]; then
    if [ -f "$NEXT" ] || [ ! -f "$PKGS" ]; then
      glog "recover: unfinished commit, rolling back"; restore_old
    else
      glog "recover: commit had completed, rolling forward"
      rm -rf "$STORE"/*.old "$STORE"/*.new; rm -f "$PREV" "$JOURNAL"
      touch "$STATE/materialize.pending"
    fi
  else
    rm -rf "$STORE"/*.new; rm -f "$NEXT"      # crash before the journal: nothing live was touched
    for d in "$STORE"/*; do                   # store directories no deployed package refers to are orphans
      [ -d "$d" ] || continue
      id=${d##*/}; grep -q "^$id$TAB" "$PKGS" || { rm -rf "$d"; glog "recover: removed orphan store directory $id"; }
    done
  fi
  [ -f "$STATE/materialize.pending" ] && sh "$G_DIR/materialize.sh" --pending
  return 0
}

case "$1" in
  recover) recover; exit 0 ;;
  commit) ;;
  *) echo "usage: deploy.sh commit | recover"; exit 2 ;;
esac

recover
manifest_prepare || { echo "manifest invalid"; exit 3; }
[ -f "$STATE/plan.tsv" ] || { echo "no plan"; exit 2; }
ABIS=$(dev_abis); changed_ids=""
abort_prepare() { echo "$*"; rm -rf "$STORE"/*.new; rm -f "$NEXT"; exit 1; }
cp -f "$PKGS" "$NEXT"

# ---- 1. prepare ----
while IFS="$TAB" read -r id act v ver vc reason; do
  case "$act" in install|update) ;; *) continue ;; esac
  idx=$(pkg_index "$id"); b="packages.$idx.variants.$v"
  kind=$(jget "packages.$idx.kind"); [ -n "$kind" ] || kind=app
  part=$(jget "packages.$idx.partition"); [ -n "$part" ] || part=system
  case "$part" in system|product|system_ext) ;; *) abort_prepare "bad partition for $id" ;; esac
  if [ "$kind" = config ]; then loc="-"; dir="-"
  else
    loc=$(jget "packages.$idx.location"); dir=$(jget "packages.$idx.dir")
    case "$loc" in app|priv-app) ;; *) abort_prepare "bad location for $id" ;; esac
    safe_name "$dir" || abort_prepare "bad dir for $id"
    # identity, versionCode, split names and signer certificate are read from the APKs before anything is staged
    out=$(sh "$G_DIR/apkcheck.sh" build "$id" "$v" 2>&1) || abort_prepare "$id: $(echo "$out" | tail -n 1)"
  fi
  new=$STORE/$id.new; rm -rf "$new"; mkdir -p "$new"

  if [ "$kind" != config ]; then
    nf=$(jget "$b.files.#"); f=0
    while [ "$f" -lt "${nf:-0}" ]; do
      name=$(jget "$b.files.$f.name"); sha=$(jget "$b.files.$f.sha256"); size=$(jget "$b.files.$f.size")
      safe_name "$name" || abort_prepare "bad file name"
      file_ok "$CACHE/$id/$vc/$name" "$sha" "$size" || abort_prepare "re-verification failed: $name"
      ln "$CACHE/$id/$vc/$name" "$new/$name" 2>/dev/null || cp -p "$CACHE/$id/$vc/$name" "$new/$name" || abort_prepare "copy failed"
      f=$((f + 1))
    done
  fi

  etc_all "$idx" "$v" > "$STATE/etc.list"
  while IFS="$TAB" read -r es ed eh; do
    [ -n "$es" ] || continue
    rel=$(etc_rel "$ed") || abort_prepare "bad config destination for $id: $ed"
    safe_rel "$es" && [ -f "$G_DIR/files/$es" ] || abort_prepare "missing config file for $id: $es"
    [ -z "$eh" ] || file_ok "$G_DIR/files/$es" "$eh" || abort_prepare "config file changed: $es"
    mkdir -p "$new/.extras/${rel%/*}" && cp -p "$G_DIR/files/$es" "$new/.extras/$rel" || abort_prepare "copy failed"
  done < "$STATE/etc.list"

  ng=$(jget "packages.$idx.post_boot_grants.#"); g=0
  while [ "$g" -lt "${ng:-0}" ]; do
    perm=$(jget "packages.$idx.post_boot_grants.$g")
    case "$perm" in ""|*[!A-Za-z0-9_.]*) abort_prepare "bad permission name for $id" ;; esac
    echo "$perm" >> "$new/.grants"
    g=$((g + 1))
  done

  if [ "$kind" != config ] && [ "$(jget "packages.$idx.extract_libs")" = true ] && have unzip; then
    for a in $(echo "$ABIS" | tr ',' ' '); do
      case "$a" in arm64-v8a) arch=arm64 ;; armeabi-v7a) arch=arm ;; x86_64) arch=x86_64 ;; x86) arch=x86 ;; *) continue ;; esac
      for apk in "$new"/*.apk; do
        [ -f "$apk" ] || continue
        mkdir -p "$new/.lib/$arch"
        x unzip -qoj "$apk" "lib/$a/*.so" -d "$new/.lib/$arch" >/dev/null 2>&1
      done
      break
    done
  fi
  fail_point prepare_copy || abort_prepare "preparing $id failed (injected)"
  grep -v "^$id$TAB" "$NEXT" > "$NEXT.t"; mv -f "$NEXT.t" "$NEXT"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$vc" "$ver" "$loc" "$dir" staged "$part" >> "$NEXT"
  changed_ids="$changed_ids $id"
done < "$STATE/plan.tsv"

[ -n "$changed_ids" ] || { rm -f "$NEXT"; echo "committed (changed=0)"; exit 0; }

# ---- invariants of the resulting environment (checked before anything live changes) ----
while IFS="$TAB" read -r id vc ver loc dir st part; do
  [ -n "$id" ] || continue
  idx=$(pkg_index "$id"); n=$(jget "packages.$idx.requires.#"); i=0
  while [ "$i" -lt "${n:-0}" ]; do
    r=$(jget "packages.$idx.requires.$i")
    if ! grep -q "^$r$TAB" "$NEXT" && [ "$(awk -F'\t' -v k="$r" '$1==k{print $2}' "$STATE/plan.tsv" | head -n 1)" != external ]; then
      abort_prepare "incomplete environment: $id needs $r"
    fi
    i=$((i + 1))
  done
  if [ "$loc" = priv-app ]; then
    case "${part:-system}" in product) pre="product/etc/permissions/privapp-permissions" ;; system_ext) pre="system_ext/etc/permissions/privapp-permissions" ;; *) pre="etc/permissions/privapp-permissions" ;; esac
    found=0
    while IFS="$TAB" read -r id2 rest; do
      d=$STORE/$id2; case " $changed_ids " in *" $id2 "*) d=$STORE/$id2.new ;; esac
      for xml in "$d"/.extras/$pre*; do [ -f "$xml" ] && found=1; done
    done < "$NEXT"
    [ $found = 1 ] || abort_prepare "incomplete environment: $id has no privapp-permissions allowlist for $part"
  fi
done < "$NEXT"
crash_point prepared

# ---- 2. journal ----
cp -f "$PKGS" "$PREV"
echo "$changed_ids" > "$JOURNAL.tmp" && mv -f "$JOURNAL.tmp" "$JOURNAL"
touch "$STATE/TRIAL" "$STATE/pending_reboot"; echo 0 > "$HG_DATA/boot.count"
crash_point journaled

# ---- 3. swap ----
n=0
for id in $changed_ids; do
  if [ -d "$STORE/$id" ]; then rm -rf "$STORE/$id.old"; mv "$STORE/$id" "$STORE/$id.old"; fi
  n=$((n + 1)); crash_point "swap$n"
  { fail_point swap_mv && mv "$STORE/$id.new" "$STORE/$id"; } || { restore_old; sh "$G_DIR/materialize.sh" --pending; echo "could not stage $id"; exit 1; }
done
crash_point swapped

# ---- 4. COMMIT ----
mv -f "$NEXT" "$PKGS"
crash_point committed

# ---- 5. payload ----
touch "$STATE/materialize.pending"
if ! sh "$G_DIR/materialize.sh" --pending; then
  glog "deploy: building the payload failed, undoing"; restore_old; sh "$G_DIR/materialize.sh" --pending
  echo "building the payload failed"; exit 1
fi
crash_point materialized
rm -rf "$STORE"/*.old; rm -f "$PREV" "$JOURNAL"
for id in $changed_ids; do glog "deploy: $id committed"; done
echo "committed (changed=1)"
exit 0
