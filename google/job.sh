#!/system/bin/sh
# job.sh <deploy|update|remove|refresh|verify|reset> [arg]
# Background job runner. One job at a time; progress goes to $STATE/job (key=value).
G_DIR=${0%/*}; . "$G_DIR/lib.sh"
ACTION=$1; ARG=$2
LOCK=$STATE/lock
mkdir "$LOCK" 2>/dev/null || { echo busy; exit 6; }
echo $$ > "$LOCK/pid"; rm -f "$STATE/cancel"
trap 'rm -rf "$LOCK"' EXIT
now() { date +%s; }
: > "$JOBF"
job_patch ID "$(now)" ACTION "$ACTION" ARG "$ARG" STATUS running STEP start PCT 0 MSG "Starting" START "$(now)" END ""
echo "$ACTION $ARG" > "$STATE/last.job"
fail()    { glog "job $ACTION $ARG failed: $*"; job_patch STATUS failed STEP failed MSG "$*" END "$(now)"; exit 1; }
finish()  { glog "job $ACTION $ARG done: $*"; job_patch STATUS done STEP done PCT 100 MSG "$*" END "$(now)"; exit 0; }
stopped() { glog "job $ACTION $ARG cancelled"; job_patch STATUS cancelled STEP cancelled MSG "Cancelled" END "$(now)"; exit 0; }
chk()     { cancelled && stopped; }

# an earlier run may have died mid-commit (power loss, killed process): recover before doing anything else
job_patch STEP recover MSG "Checking for an interrupted deployment"
sh "$G_DIR/deploy.sh" recover >/dev/null 2>&1

deploy_profile() {
  profile=$1
  job_patch STEP plan PCT 2 MSG "Checking compatibility"
  out=$(sh "$G_DIR/plan.sh" "$profile" 2>&1) || fail "$(echo "$out" | head -n 1)"
  chk
  manifest_prepare
  while IFS="$TAB" read -r id act v ver vc reason; do
    [ "$act" = blocked ] || continue
    idx=$(pkg_index "$id")
    if [ -z "$idx" ] || [ "$(jget "packages.$idx.core")" = true ]; then fail "$id: $reason"; fi
    glog "plan: skipping optional $id ($reason)"
  done < "$STATE/plan.tsv"

  total=$(grep -cE "$TAB(install|update)$TAB" "$STATE/plan.tsv")
  k=0
  while IFS="$TAB" read -r id act v ver vc reason; do
    case "$act" in install|update) ;; *) continue ;; esac
    p0=$((5 + 65 * k / total)); p1=$((5 + 65 * (k + 1) / total))
    job_patch STEP fetch MSG "Fetching $id"
    out=$(sh "$G_DIR/fetch.sh" "$id" "$v" "$p0" "$p1" 2>&1); rc=$?
    [ $rc -eq 130 ] && stopped
    [ $rc -eq 0 ] || fail "$id: $(echo "$out" | tail -n 1)"
    chk
    job_patch STEP verify PCT "$p1" MSG "Verifying $id"
    out=$(sh "$G_DIR/verify.sh" pre "$id" "$v" 2>&1) || fail "$id: $(echo "$out" | tail -n 1)"
    k=$((k + 1))
  done < "$STATE/plan.tsv"
  [ "$total" -gt 0 ] && chk

  job_patch STEP commit PCT 80 MSG "Staging packages"
  out=$(sh "$G_DIR/deploy.sh" commit 2>&1) || fail "$(echo "$out" | tail -n 1)"
  echo "$profile" > "$STATE/profile"
  case "$out" in
    *changed=1*) finish "Deployed. Reboot to activate." ;;
    *) finish "Already up to date." ;;
  esac
}

case "$ACTION" in
  deploy)
    [ -n "$ARG" ] || fail "no profile given"
    if [ "$ARG" = none ]; then
      sh "$G_DIR/remove.sh" --all >/dev/null 2>&1; finish "Google packages removed. Reboot to apply."
    else deploy_profile "$ARG"; fi ;;
  update)
    sh "$G_DIR/update.sh" refresh >/dev/null 2>&1
    profile=$(cat "$STATE/profile" 2>/dev/null)
    [ -n "$profile" ] || fail "no profile selected yet"
    deploy_profile "$profile" ;;
  remove)
    out=$(sh "$G_DIR/remove.sh" $ARG 2>&1) || fail "$(echo "$out" | tail -n 1)"
    finish "$out. Reboot to apply." ;;
  refresh)
    out=$(sh "$G_DIR/update.sh" refresh 2>&1) || fail "$(echo "$out" | tail -n 1)"
    finish "$out" ;;
  verify)
    sh "$G_DIR/verify.sh" post >/dev/null 2>&1; finish "Verification report updated" ;;
  reset)
    sh "$G_DIR/remove.sh" --all >/dev/null 2>&1
    rm -f "$STATE/QUARANTINE" "$STATE/TRIAL" "$STATE/pending_reboot"; echo 0 > "$HG_DATA/boot.count"
    finish "Reset complete. Choose a profile to deploy again." ;;
  *) fail "unknown action" ;;
esac
