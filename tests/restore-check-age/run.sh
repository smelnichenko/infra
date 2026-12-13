#!/bin/sh
# clusters/production/cluster-config/restore-check-age.yaml's script, run as the CronJob runs it - the script from the
# manifest, its image's busybox sh and date - with rclone stubbed: what `rclone cat pi:restore-checks/<name>/last-success`
# returns for each Pi and for karabas's copy decides.
#   passes  all fresh; a Pi 59 h old (a turn retried late); one 30 min ahead of the clock; karabas's copy 35 h old
#   fails   either Pi 61 h old (STALE, the other fine), either 2 h ahead, garbage, missing, the store unreachable (its own
#           error shown); karabas's copy 37 h old (a missed night) or missing
# Each Pi's last-report is shown whatever the verdict.
#
# In the CronJob's own image (.woodpecker/ci.yaml runs it there; this checks the two images are the same), no network:
#   docker run --rm --network none -v "$PWD:/repo:ro" -w /repo --entrypoint sh <the CronJob's image> \
#     tests/restore-check-age/run.sh
cd "$(dirname "$0")/../.." || exit 1
M=clusters/production/cluster-config/restore-check-age.yaml
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
fails=0
# the script: the block under the container's `args: - |`, its indentation taken off (no yq in the image)
awk '/^ +args:$/ { a = 1; next } a && /^ +- \|$/ { s = 1; match($0, /^ */); ind = RLENGTH + 2; next }
     s { match($0, /^ */); if ($0 != "" && RLENGTH < ind) exit; print substr($0, ind + 1) }' "$M" > "$W/check.sh"
grep -q 'max_age_h=' "$W/check.sh" || { echo "FAIL the script not found in $M"; exit 1; }
# this image is the CronJob's: both name the same digest
want=$(sed -n 's/^ *image: //p' "$M")
image=$(sed -n 's/.*\(sha256:[0-9a-f]*\).*/\1/p' <<EOF_IMG
$want
EOF_IMG
)
# the CI step's image as .woodpecker/ci.yaml names it (the step's own image:, not a copy of it), and the one this runs in
step=$(awk '/^  - name: restore-check-age$/ { s = 1; next } s && /^  - name:/ { exit } s && /^    image:/ { print $2; exit }' \
  .woodpecker/ci.yaml)
if [ "$step" != "$want" ]; then
  echo "FAIL the CI step's image ($step, .woodpecker/ci.yaml) is not the CronJob's ($want)"; fails=$((fails + 1))
fi
if [ -n "${CI_STEP_IMAGE_CHECK:-}" ] && [ "$CI_STEP_IMAGE_CHECK" != "$want" ]; then
  echo "FAIL the CI step's image ($CI_STEP_IMAGE_CHECK) is not the CronJob's ($want)"; fails=$((fails + 1))
fi
[ -n "$image" ] || { echo "FAIL the CronJob's image is not pinned by digest: $want"; fails=$((fails + 1)); }
# the stub: last-success prints $PI1 / $PI2 and exits $RC (its error on stderr); last-report "REPORT <path>", then 149
# lines as long as a real one (each part's steps and checks) - the failed part's line the 90th
mkdir "$W/bin"
cat > "$W/bin/rclone" <<'STUB'
#!/bin/sh
[ "$1" = cat ] || exit 2
case "$2" in
  pi:restore-checks/pi1/last-success) [ -n "$PI1" ] && echo "$PI1" ;;
  pi:restore-checks/pi2/last-success) [ -n "$PI2" ] && echo "$PI2" ;;
  pi:restore-checks/karabas-copy/last-success) [ -n "$KC" ] && echo "$KC" ;;
  pi:restore-checks/*/last-report) echo "REPORT $2"; i=2; while [ $i -le 150 ]; do
      if [ $i = 90 ]; then echo "TIER0 FAILED: line 90 of $2"; else echo "line $i"; fi; i=$((i + 1)); done ;;
  *) exit 3 ;;
esac
[ "${RC:-0}" = 0 ] || echo "Failed to cat: SignatureDoesNotMatch: the signature does not match" >&2
exit "${RC:-0}"
STUB
chmod 0755 "$W/bin/rclone"
case_() { # name, want (0 pass / 1 fail), pi1's last-success, pi2's, [rclone's exit], [output must contain],
          # [karabas's copy's last-success: unset - an hour old, "none" - missing]
  kc="${7-$(at -3600)}"; [ "$kc" = none ] && kc=""
  out=$(PI1="$3" PI2="$4" KC="$kc" RC="${5:-0}" PATH="$W/bin:$PATH" sh -e "$W/check.sh" 2>&1); rc=$?
  if [ "$rc" = "$2" ] && { [ -z "${6:-}" ] || printf '%s\n' "$out" | grep -qF -- "$6"; }; then echo "PASS $1"
  else echo "FAIL $1 (rc $rc, want $2)"; printf '%s\n' "$out" | sed 's/^/    /'; fails=$((fails + 1)); fi
}
at() { date -u -d "@$(( $(date -u +%s) + $1 ))" +%Y%m%dT%H%M%SZ; }
F=$(at -72000)
case_ "all fresh" 0 "$(at -7200)" "$F" 0 "every check within its limit"
case_ "  each Pi's last report shown" 0 "$(at -7200)" "$F" 0 "REPORT pi:restore-checks/pi2/last-report"
case_ "  as far as a long report's failed part (its 90th line)" 1 "$(at -219600)" "$F" 0 "TIER0 FAILED: line 90 of pi:restore-checks/pi1/last-report"
case_ "pi1 59 h old (its turn retried late)" 0 "$(at -212400)" "$F"
case_ "pi1 61 h old (missed its turn), pi2 fresh" 1 "$(at -219600)" "$F" 0 "FAILED: pi1"
case_ "pi2 61 h old, pi1 fresh" 1 "$F" "$(at -219600)" 0 "FAILED: pi2"
case_ "30 min ahead of the clock" 0 "$(at 1800)" "$F"
case_ "2 h ahead of the clock" 1 "$F" "$(at 7200)" 0 "in the future"
case_ "garbage" 1 "not-a-time" "$F" 0 "missing or unreadable"
case_ "missing (rclone prints nothing)" 1 "$F" "" 0 "pi2's last-success missing or unreadable"
case_ "the store unreachable" 1 "" "" 1 "FAILED: pi1 pi2"
case_ "  the store's own error shown" 1 "" "" 1 "SignatureDoesNotMatch"
# "could not ask" is not "fresh": rclone failing after it printed a value
case_ "rclone fails after printing fresh values" 1 "$F" "$F" 1 "FAILED: pi1 pi2"
# karabas's copy of the store: nightly, 36 h its limit
case_ "karabas's copy 35 h old (a night's retries late)" 0 "$F" "$F" 0 "" "$(at -126000)"
case_ "karabas's copy 37 h old (a missed night)" 1 "$F" "$F" 0 "FAILED: karabas-copy" "$(at -133200)"
case_ "karabas's copy missing" 1 "$F" "$F" 0 "karabas-copy's last-success missing or unreadable" none
case_ "  the Pis named apart from it" 1 "$(at -219600)" "$F" 0 "FAILED: pi1 karabas-copy" none
# the real rclone of the image, no stub on PATH: a local remote named pi (RCLONE_CONFIG_PI_TYPE=local - the CronJob's is
# the Pi store) seeded with each Pi's files - the script works with the binary it ships with, not only with the stub's
# answers (the wave-patches review, 2026-11-28: the stub would pass with rclone gone from the image, and the copy skips
# this CronJob)
real_() { # name, want, pi1's last-success ("" - none), pi2's, [output must contain]
  rm -rf "$W/real"; mkdir -p "$W/real/restore-checks/pi1" "$W/real/restore-checks/pi2" "$W/real/restore-checks/karabas-copy"
  at -3600 > "$W/real/restore-checks/karabas-copy/last-success"
  for p in 1 2; do
    v=$(eval echo "\${$((p + 2))}")
    [ -z "$v" ] || echo "$v" > "$W/real/restore-checks/pi$p/last-success"
    printf 'REPORT pi%s\nline 2\n' "$p" > "$W/real/restore-checks/pi$p/last-report"
  done
  out=$(cd "$W/real" && RCLONE_CONFIG_PI_TYPE=local sh -e "$W/check.sh" 2>&1); rc=$?
  if [ "$rc" = "$2" ] && { [ -z "${5:-}" ] || printf '%s\n' "$out" | grep -qF -- "$5"; }; then echo "PASS $1"
  else echo "FAIL $1 (rc $rc, want $2)"; printf '%s\n' "$out" | sed 's/^/    /'; fails=$((fails + 1)); fi
}
if command -v rclone > /dev/null 2>&1; then
  real_ "the real rclone: both fresh - passes, each Pi's report read" 0 "$(at -7200)" "$F" "REPORT pi2"
  real_ "  the real rclone: pi2's last-success missing - fails, named" 1 "$(at -7200)" "" "pi2's last-success missing or unreadable"
  real_ "  the real rclone: pi1 61 h old - fails" 1 "$(at -219600)" "$F" "FAILED: pi1"
elif [ -n "${CI_STEP_IMAGE_CHECK:-}" ]; then
  echo "FAIL no rclone in the CronJob's image (the CI step's): the script cannot run there"; fails=$((fails + 1))
else
  echo "SKIP the real rclone's cases: none on this host (run in the CronJob's image, as CI does)"
fi
echo "restore-check-age: $([ $fails = 0 ] && echo ALL-PASS || echo "$fails FAILED")"
[ $fails = 0 ]
