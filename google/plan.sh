#!/system/bin/sh
# plan.sh <profile>  ->  $STATE/plan.tsv   (id action variant version vcode reason)
# action: install | update | ok | keep | external | conflict | blocked
# "blocked" means the build may not be deployed (unsupported, unverified, unpinned, incompatible).
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
profile=$1
case "$profile" in ""|*[!a-z0-9_-]*) echo "invalid profile name"; exit 2 ;; esac
[ -f "$G_DIR/profiles/$profile.json" ] || { echo "unknown profile: $profile"; exit 2; }
manifest_prepare || { echo "manifest is not valid"; exit 3; }

# 1. resolve "extends" chain (base first), collect package ids
chain=""; cur=$profile; depth=0
while [ -n "$cur" ] && [ $depth -lt 5 ]; do
  case "$cur" in *[!a-z0-9_-]*) echo "invalid profile in chain"; exit 2 ;; esac
  [ -f "$G_DIR/profiles/$cur.json" ] || { echo "missing profile: $cur"; exit 2; }
  chain="$cur $chain"
  jflat "$G_DIR/profiles/$cur.json" "$STATE/p.flat" || exit 3
  cur=$(jget_f "$STATE/p.flat" extends); depth=$((depth + 1))
done
: > "$STATE/plan.ids.raw"
for p in $chain; do
  jflat "$G_DIR/profiles/$p.json" "$STATE/p.flat" || exit 3
  n=$(jget_f "$STATE/p.flat" 'packages.#'); i=0
  while [ "$i" -lt "${n:-0}" ]; do jget_f "$STATE/p.flat" "packages.$i" >> "$STATE/plan.ids.raw"; i=$((i + 1)); done
done
x awk '!seen[$0]++' "$STATE/plan.ids.raw" > "$STATE/plan.ids"

# 2. dependency closure ("requires")
changed=1; rounds=0
while [ $changed = 1 ] && [ $rounds -lt 10 ]; do
  changed=0; rounds=$((rounds + 1))
  for id in $(cat "$STATE/plan.ids"); do
    idx=$(pkg_index "$id"); [ -n "$idx" ] || continue
    n=$(jget "packages.$idx.requires.#"); i=0
    while [ "$i" -lt "${n:-0}" ]; do
      r=$(jget "packages.$idx.requires.$i")
      grep -qx "$r" "$STATE/plan.ids" || { echo "$r" >> "$STATE/plan.ids"; changed=1; }
      i=$((i + 1))
    done
  done
done

# 3. device facts
SDK=$(dev_sdk); ABIS=$(dev_abis)
installed_list > "$STATE/installed.list"
# If neither listing method produced package lines, the installed state of every package is UNKNOWN. It is never
# read as "absent": only positive evidence (the listing, or `pm path` finding the package) counts.
LIST_OK=0; list_usable "$STATE/installed.list" && LIST_OK=1
[ $LIST_OK = 1 ] || glog "plan: package listing unavailable; installed state is unknown"

# 4. decide an action per package.
#    Classes: app = an Android package (checked against the device); config = permission/sysconfig files placed in the
#    module payload (never an installed package). Any other kind is refused.
: > "$STATE/plan.tsv"
for id in $(cat "$STATE/plan.ids"); do
  idx=$(pkg_index "$id")
  if [ -z "$idx" ]; then printf '%s\tblocked\t-\t-\t0\tnot in the manifest\n' "$id" >> "$STATE/plan.tsv"; continue; fi
  kind=$(jget "packages.$idx.kind"); [ -n "$kind" ] || kind=app
  case "$kind" in
    app|config) ;;
    *) printf '%s\tblocked\t-\t-\t0\tunknown package kind %s\n' "$id" "$(printf %s "$kind" | san | cut -c1-30)" >> "$STATE/plan.tsv"; continue ;;
  esac
  pname=""; [ "$kind" = app ] && pname=$(jget "packages.$idx.package")
  sel=$(select_variant "$idx")
  row=$(pk_row "$id"); mvc=""; [ -n "$row" ] && mvc=$(pk_field "$row" 2)
  pstate=absent; dvc=""; how=""
  if [ "$kind" = app ] && [ -n "$pname" ]; then
    if [ $LIST_OK = 1 ]; then
      if list_has "$pname" "$STATE/installed.list"; then pstate=present; dvc=$(inst_vcode "$pname" "$STATE/installed.list"); fi
    elif pm_path_present "$pname"; then pstate=present; how=" (found by pm path, version unknown)"
    else pstate=unknown; fi
  fi
  case "$sel" in
    OK\|*) rest=${sel#OK"|"}; v=${rest%%"|"*}; rest=${rest#*"|"}; vc=${rest%%"|"*}; ver=${rest#*"|"}; [ -n "$ver" ] || ver="-"; breason="" ;;
    *) v="-"; vc=0; ver="-"; breason=${sel#NO"|"} ;;
  esac

  conflict=""; cunknown=0
  nc=$(jget "packages.$idx.conflicts.#"); c=0
  while [ "$c" -lt "${nc:-0}" ] && [ "$kind" = app ]; do
    cp_=$(jget "packages.$idx.conflicts.$c")
    if [ $LIST_OK = 1 ]; then
      [ -z "$row" ] && list_has "$cp_" "$STATE/installed.list" && conflict=$cp_
    else
      if pm_path_present "$cp_"; then [ -z "$row" ] && conflict=$cp_; else cunknown=1; fi
    fi
    c=$((c + 1))
  done

  # Classification (first match wins):
  #   conflict   a conflicting package is installed
  #   managed    HyperGSM deployed it: ok / update / keep (or blocked when an update needs the unreadable listing)
  #   external   installed but not managed by HyperGSM, whether or not the manifest has a usable build for it
  #   blocked    not installed and no usable build, or the installed state cannot be determined
  #   install    not installed (confirmed) and a valid build is available
  if [ -n "$conflict" ]; then act=conflict; reason="conflicts with installed $conflict"
  elif [ -n "$row" ] && [ -n "$breason" ]; then act=keep; reason="keeping the deployed build ($breason)"
  elif [ -n "$row" ]; then
    if [ "${mvc:-0}" -eq "$vc" ]; then act=ok; reason="up to date"
    elif [ "${mvc:-0}" -gt "$vc" ]; then act=keep; reason="deployed build is newer than the pinned one"
    elif [ "$kind" = app ] && [ $LIST_OK = 0 ]; then act=blocked; reason="installed state unknown (package listing failed); not updating"
    elif [ -n "$dvc" ] && [ "$dvc" -ge "$vc" ]; then act=keep; reason="device already has a newer build"
    else act=update; reason="$mvc -> $vc (pinned)"; fi
  elif [ "$pstate" = present ]; then
    act=external; reason="already on device$how, not managed by HyperGSM"
    [ -n "$breason" ] && reason="$reason; no usable build in the manifest ($breason)"
    # text only: what is observed about it. This never changes the decision above.
    obsx=$(sh "$G_DIR/inventory.sh" summary "$pname" 2>/dev/null | tr '\t\r\n' '   ' | cut -c1-200)
    [ -n "$obsx" ] && reason="$reason; observed: $obsx"
  elif [ -n "$breason" ]; then act=blocked; reason=$breason
  elif [ "$pstate" = unknown ] || [ $cunknown = 1 ]; then
    act=blocked; reason="installed state unknown (package listing failed): absence is not confirmed, nothing is planned"
  else act=install; reason="new"; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$act" "$v" "$ver" "$vc" "$reason" >> "$STATE/plan.tsv"
done

# 4b. configuration packages are planned only when something that needs them is being deployed, or when the profile
#     lists them itself. Otherwise they are "unneeded": no install action, and no failure because of them.
cp "$STATE/plan.tsv" "$STATE/plan.tsv.in"; : > "$STATE/plan.need"
for id in $(cat "$STATE/plan.ids.raw"); do
  idx=$(pkg_index "$id"); [ -n "$idx" ] && [ "$(jget "packages.$idx.kind")" = config ] && echo "$id" >> "$STATE/plan.need"
done
changed=1; rounds=0
while [ $changed = 1 ] && [ $rounds -lt 10 ]; do
  changed=0; rounds=$((rounds + 1))
  while IFS="$TAB" read -r id act v ver vc reason; do
    [ "$act" = install ] || [ "$act" = update ] || continue
    idx=$(pkg_index "$id"); [ -n "$idx" ] || continue
    if [ "$(jget "packages.$idx.kind")" = config ] && ! grep -qx "$id" "$STATE/plan.need"; then continue; fi
    n=$(jget "packages.$idx.requires.#"); i=0
    while [ "$i" -lt "${n:-0}" ]; do
      r=$(jget "packages.$idx.requires.$i")
      grep -qx "$r" "$STATE/plan.need" || { echo "$r" >> "$STATE/plan.need"; changed=1; }
      i=$((i + 1))
    done
  done < "$STATE/plan.tsv.in"
done
: > "$STATE/plan.tsv"; : > "$STATE/plan.etc"
while IFS="$TAB" read -r id act v ver vc reason; do
  idx=$(pkg_index "$id")
  if [ -n "$idx" ] && [ "$(jget "packages.$idx.kind")" = config ] && { [ "$act" = install ] || [ "$act" = blocked ]; } && ! grep -qx "$id" "$STATE/plan.need"; then
    act=unneeded; reason="not needed: no package that requires it is being deployed"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$act" "$v" "$ver" "$vc" "$reason" >> "$STATE/plan.tsv"
  # config files the selected builds bring (input of the privileged-app check below)
  if [ -n "$idx" ] && [ "$v" != "-" ] && [ "$act" != unneeded ]; then
    etc_all "$idx" "$v" | while IFS="$TAB" read -r es ed eh; do
      [ -n "$es" ] && echo "$(etc_rel "$ed")" >> "$STATE/plan.etc"
    done
  fi
done < "$STATE/plan.tsv.in"
rm -f "$STATE/plan.tsv.in"

# 5. a privileged app needs a privapp-permissions allowlist in its own partition,
#    otherwise a strict ROM can refuse to boot. Refuse to deploy it without one.
cp "$STATE/plan.tsv" "$STATE/plan.tsv.in"
: > "$STATE/plan.tsv"
while IFS="$TAB" read -r id act v ver vc reason; do
  if [ "$act" = install ] || [ "$act" = update ]; then
    idx=$(pkg_index "$id")
    if [ "$(jget "packages.$idx.location")" = priv-app ]; then
      part=$(jget "packages.$idx.partition"); [ -n "$part" ] || part=system
      case "$part" in product) pre="product/etc/permissions/privapp-permissions" ;; system_ext) pre="system_ext/etc/permissions/privapp-permissions" ;; *) pre="etc/permissions/privapp-permissions" ;; esac
      if ! grep -q "^$pre" "$STATE/plan.etc"; then act=blocked; reason="privileged app has no privapp-permissions allowlist for the $part partition"; fi
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$act" "$v" "$ver" "$vc" "$reason" >> "$STATE/plan.tsv"
done < "$STATE/plan.tsv.in"
rm -f "$STATE/plan.tsv.in"

echo "profile=$profile sdk=$SDK abis=$ABIS"
cut -f2 "$STATE/plan.tsv" | sort | uniq -c | tr '\n' ' '; echo
exit 0
