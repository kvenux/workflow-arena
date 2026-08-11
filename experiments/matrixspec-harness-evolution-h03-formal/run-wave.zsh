#!/bin/zsh
set -u

wave="${1:-}"
root="${0:A:h}"
controller="$root/controller.ps1"
receipt_root="$root/../../.scratch/matrixspec-h03-formal-20260811-r1"

case "$wave" in
  1)
    tasks=(cli-item-list-fields eslint-preserve-caught-error pytest-plugin-entry-points pytest-addini-type-expressions)
    ;;
  2)
    tasks=(bat-sanitize sqlmodel-field-constraints axum-custom-executor prometheus-utf8-negotiation)
    jq -e '.status == "complete"' "$receipt_root/waves/wave-1.json" >/dev/null || {
      print -u2 "Wave 1 is not complete; Wave 2 will not start."
      exit 1
    }
    ;;
  *)
    print -u2 "usage: $0 1|2"
    exit 2
    ;;
esac

log_root="$receipt_root/logs/wave-$wave"
[[ ! -e "$log_root" ]] || {
  print -u2 "Wave log root already exists; automatic retry is forbidden: $log_root"
  exit 1
}
mkdir -p "$log_root"

pids=()
for task in "${tasks[@]}"; do
  pwsh -NoProfile -File "$controller" -Action RunTask -TaskId "$task" >"$log_root/$task.log" 2>&1 &
  pids+=("$!")
done

failed=0
for pid in "${pids[@]}"; do
  wait "$pid" || failed=1
done

pwsh -NoProfile -File "$controller" -Action CompleteWave -Wave "$wave"
complete_status=$?
if (( failed != 0 || complete_status != 0 )); then
  print -u2 "Wave $wave requires attention; no retry was attempted."
  exit 1
fi
