#!/usr/bin/env zsh
set -uo pipefail

DIR=${0:A:h}
MODULE=${MODULE:-$DIR/../config/modules/functions/60-system.zsh}
HELPERS=${HELPERS:-$DIR/../config/helpers.zsh}
PASS=0
FAIL=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tnightly.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

ok() { (( ++PASS )); print -r -- "PASS  $1" }
no() { (( ++FAIL )); print -r -- "FAIL  $1 ($2)" }
eq() { [[ $2 == "$3" ]] && ok "$1" || no "$1" "expected [$2] got [$3]" }

source "$HELPERS"
source "$MODULE"
if ! zdotfiles_is_macos; then
  print -r -- "SKIP  nightly is macOS-only"
  exit 0
fi

LOG=$WORK/log
# Outlasts the pipe check below, so a caffeinate holding stdout shows as a delay.
STUB_HOLD_SECS=3
MAX_PIPE_SECS=1
SECS_PER_DAY=86400
DST_SHIFT_SECS=3600
SECS_PER_MIN=60
OFFSET_MINS=2
OFFSET_SECS=$(( OFFSET_MINS * SECS_PER_MIN ))
TICK_SLACK_SECS=1
LOG_POLLS=50
LOG_POLL_SECS=0.05

caffeinate() { print -r -- "caffeinate $*" >> "$LOG"; sleep "$STUB_HOLD_SECS" }
pkill() { print -r -- "pkill $*" >> "$LOG" }

wait_log() {
  local tries
  for tries in {1..$LOG_POLLS}; do
    [[ -s $LOG ]] && grep -q '^caffeinate' "$LOG" && return 0
    sleep $LOG_POLL_SECS
  done
  return 1
}

run() {
  : >| "$LOG"
  OUT=$(nightly "$@" 2>"$WORK/err")
  RC=$?
  ERR=$(<"$WORK/err")
}

timeout_secs() { sed -nE 's/^caffeinate -d?is -t ([0-9]*).*/\1/p' "$LOG" }
hold_flags() { sed -nE 's/^caffeinate (-[a-z]+) -t .*/\1/p' "$LOG" }

for bad in 24:00 08:60 08:00junk 7 ' 8:00' 008:00; do
  run "$bad"
  eq "rejects [$bad]" 1 "$RC"
  eq "message for [$bad]" "nightly: expected HH:MM, got '$bad'" "$ERR"
  eq "no hold for [$bad]" '' "$(<"$LOG")"
done

ahead=(${=$(date -v+${OFFSET_MINS}M '+%H:%M %a')})
run $ahead[1]
wait_log
eq "accepts a time ahead" 0 "$RC"
eq "replaces the previous hold first" "pkill -f ^caffeinate -d?is -t " "$(head -1 "$LOG")"
eq "lets the display sleep by default" -is "$(hold_flags)"
eq "says when it ends" "Awake until $ahead[2] $ahead[1]" "$OUT"
IFS= read -r first < "$LOG"
pattern=${first#pkill -f }
for cmd in 'caffeinate -is -t 100' 'caffeinate -dis -t 100'; do
  print -r -- "$cmd" | grep -Eq "$pattern" && ok "pkill matches [$cmd]" || no "pkill matches [$cmd]" "pattern [$pattern]"
done
print -r -- 'caffeinate -i -t 300' | grep -Eq "$pattern" \
  && no "pkill spares Claude Code's hold" "pattern [$pattern]" || ok "pkill spares Claude Code's hold"
secs=$(timeout_secs)
(( secs >= OFFSET_SECS - SECS_PER_MIN && secs <= OFFSET_SECS )) && ok "holds until a time later today" || no "holds until a time later today" "got $secs s"
(( ($(date +%s) + secs) % SECS_PER_MIN <= TICK_SLACK_SECS )) && ok "ends on the full minute" || no "ends on the full minute" "ends $(( ($(date +%s) + secs) % SECS_PER_MIN )) s past"

run "$(date -v-${OFFSET_MINS}M '+%H:%M')"
wait_log
secs=$(timeout_secs)
(( secs > SECS_PER_DAY - OFFSET_SECS - DST_SHIFT_SECS && secs <= SECS_PER_DAY + DST_SHIFT_SECS )) \
  && ok "a passed time rolls over to the next day" || no "a passed time rolls over to the next day" "got $secs s"

for args in "-d $ahead[1]" "$ahead[1] -d"; do
  run ${=args}
  wait_log
  eq "keeps the display on with [$args]" -dis "$(hold_flags)"
  eq "says the display stays on with [$args]" "Awake until $ahead[2] $ahead[1], display on" "$OUT"
done

run -x 08:00
eq "rejects an unknown option" 1 "$RC"
eq "no hold for an unknown option" '' "$(<"$LOG")"

: >| "$LOG"
start=$SECONDS
nightly "$(date -v+${OFFSET_MINS}M '+%H:%M')" 2>/dev/null | cat >/dev/null
(( SECONDS - start <= MAX_PIPE_SECS )) && ok "a pipe does not wait for the hold" || no "a pipe does not wait for the hold" "took $(( SECONDS - start )) s"

print -r -- "$PASS passed, $FAIL failed"
(( FAIL == 0 ))
