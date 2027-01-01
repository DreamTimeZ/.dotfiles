#!/usr/bin/env zsh
set -uo pipefail

DIR=${0:A:h}
MODULE=${MODULE:-$DIR/../config/modules/functions/60-system.zsh}
HELPERS=${HELPERS:-$DIR/../config/helpers.zsh}
PASS=0
FAIL=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tawake.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

ok() { (( ++PASS )); print -r -- "PASS  $1" }
no() { (( ++FAIL )); print -r -- "FAIL  $1 ($2)" }
eq() { [[ $2 == "$3" ]] && ok "$1" || no "$1" "expected [$2] got [$3]" }

source "$HELPERS"
source "$MODULE"
if ! zdotfiles_is_macos; then
  print -r -- "SKIP  awake is macOS-only"
  exit 0
fi

export TZ=Europe/Berlin LC_ALL=C
LOG=$WORK/log
CLOCK=$WORK/clock
STUB_HOLD_SECS=3
MAX_PIPE_SECS=1
LONG_SLEEP_SECS=864000
LOG_POLLS=100
LOG_POLL_SECS=0.02
PKILL_RC=0
HOLD_SECS=0
CALLER_OPTION=
export LOG CLOCK ASLEEP_SECS=$LONG_SLEEP_SECS

# The hold's loop runs for real against this clock. Each sleep also skips
# ASLEEP_SECS, as when the Mac sleeps meanwhile.
mkdir "$WORK/bin"
print -r -- '#!/bin/sh
cat "$CLOCK"' > "$WORK/bin/date"
print -r -- '#!/bin/sh
echo "sleep $1" >> "$LOG"
echo $(($(cat "$CLOCK") + $1 + ASLEEP_SECS)) > "$CLOCK"' > "$WORK/bin/sleep"
chmod +x "$WORK"/bin/*

epoch() { command date -j -f '%F %H:%M:%S' "$1:00" +%s }
date() { if [[ "$*" == +%s ]]; then print -r -- "$NOW"; else command date "$@"; fi }
pkill() { print -r -- "pkill $*" >> "$LOG"; return $PKILL_RC }
caffeinate() {
  print -r -- "caffeinate $*" >> "$LOG"
  # Without the return the loop would outlive $WORK and run on with the real clock
  (( HOLD_SECS )) && { command sleep $HOLD_SECS; return }
  PATH=$WORK/bin:$PATH "${@:2}"
  print -r -- released >> "$LOG"
}

run() { # $1: the time it is, rest: arguments
  NOW=$(epoch "$1")
  shift
  print -r -- "$NOW" >| "$CLOCK"
  : >| "$LOG"
  OUT=$([[ -z $CALLER_OPTION ]] || setopt $CALLER_OPTION; awake "$@" 2>"$WORK/err")
  RC=$?
  ERR=$(<"$WORK/err")
  (( RC )) || [[ ${1-} == off ]] && return
  local tries
  for tries in {1..$LOG_POLLS}; do
    grep -q '^released' "$LOG" && return
    command sleep $LOG_POLL_SECS
  done
}

hold() { grep '^caffeinate' "$LOG" }
ends() { command date -r "${$(hold)##* }" '+%F %H:%M:%S' }

FRI='2027-01-01 15:44'
while IFS='|' read -r now args expected; do
  run "$now" ${=args}
  eq "at $now, [$args]" "$expected:00" "$(ends)"
done <<EOF
$FRI||2027-01-02 08:00
$FRI|18:00|2027-01-01 18:00
$FRI|14:00|2027-01-02 14:00
$FRI|15:44|2027-01-02 15:44
$FRI|9:30|2027-01-02 09:30
$FRI|sun|2027-01-03 08:00
$FRI|sun 18:00|2027-01-03 18:00
$FRI|18:00 sun|2027-01-03 18:00
$FRI|SUNDAY 18:00|2027-01-03 18:00
$FRI|thursday|2027-01-07 08:00
$FRI|fri 18:00|2027-01-01 18:00
$FRI|fri 08:00|2027-01-08 08:00
$FRI|2027-01-08|2027-01-08 08:00
$FRI|2027-01-08 18:00|2027-01-08 18:00
2027-12-30 22:00|sat|2028-01-01 08:00
2028-02-28 22:00|2028-02-29|2028-02-29 08:00
2027-03-27 22:00||2027-03-28 08:00
2027-03-26 22:00|mon|2027-03-29 08:00
2027-10-30 22:00||2027-10-31 08:00
2027-10-29 22:00|mon|2027-11-01 08:00
2027-03-27 23:30|00:15|2027-03-28 00:15
2027-10-31 00:30|00:15|2027-11-01 00:15
EOF

USAGE='Usage: awake [-d] [WEEKDAY|YYYY-MM-DD] [HH:MM]
       awake off'
for bad in 24:00 08:60 08:00junk 7 ' 8:00' 008:00 '' su sonntag 03.01. 01/03 2027-02-30 2027-1-8 'a\nb'; do
  run "$FRI" "$bad"
  eq "rejects [$bad]" 1 "$RC"
  eq "message for [$bad]" "awake: unexpected argument '$bad' (see awake --help)"$'\n'"$USAGE" "$ERR"
  eq "no hold for [$bad]" '' "$(<"$LOG")"
done
for args in '8:00 9:00' 'mon tue' 'sun 2027-01-08' 'off 18:00' '18:00 off' 'off -x' '-x' '-dx' '--foo'; do
  run "$FRI" ${=args}
  eq "rejects [$args]" 1 "$RC"
  eq "no hold for [$args]" '' "$(<"$LOG")"
done
run "$FRI" -x
eq 'names the unknown option' "awake: unexpected argument '-x' (see awake --help)"$'\n'"$USAGE" "$ERR"

for args in '-h' '--help' 'sun 18:00 -h' 'off --help'; do
  : >| "$LOG"
  OUT=$(awake ${=args} 2>"$WORK/err")
  eq "[$args] shows the help" "0 $USAGE" "$? ${OUT[1,$#USAGE]}"
  eq "[$args] touches no hold" '' "$(<"$LOG")$(<"$WORK/err")"
done
examples=(${(M)${(f)OUT}:#  awake*})
(( $#examples )) && ok 'the help has examples' || no 'the help has examples' "$OUT"
for example in $examples; do
  args=(${=${${example#  awake}%%  [a-z]*}})
  run "$FRI" $args
  eq "the help's example [awake $args] works" 0 "$RC"
done

run "$FRI" 2027-01-01 15:00
eq 'rejects a past date' 'awake: Fri 1 Jan 15:00 is in the past' "$ERR"
eq 'no hold for a past date' '' "$(<"$LOG")"
run "$FRI" 2026-01-08
eq 'shows another year in the error' 'awake: Thu 8 Jan 2026 08:00 is in the past' "$ERR"
run "$FRI" 2028-01-08
eq 'shows another year in the message' 'Awake until Sat 8 Jan 2028 08:00' "$OUT"

run "$FRI" sun 18:00
eq 'says when it ends' 'Awake until Sun 3 Jan 18:00' "$OUT"
[[ $(hold) == 'caffeinate -is '* ]] && ok 'lets the display sleep by default' || no 'lets the display sleep by default' "$(hold)"
for args in '-d sun 18:00' 'sun 18:00 -d'; do
  run "$FRI" ${=args}
  [[ $(hold) == 'caffeinate -dis '* ]] && ok "keeps the display on with [$args]" || no "keeps the display on with [$args]" "$(hold)"
  eq "says the display stays on with [$args]" 'Awake until Sun 3 Jan 18:00, display on' "$OUT"
done

IFS= read -r first < "$LOG"
pattern=${first#pkill -f }
[[ $first == 'pkill -f '* ]] && ok 'replaces the previous hold first' || no 'replaces the previous hold first' "$first"
matches() { print -r -- "$1" | grep -Eq "$pattern" }
own="${$(hold)#caffeinate -dis }"
matches "$own" && ok 'pkill matches the shell of our own hold' || no 'pkill matches the shell of our own hold' "pattern [$pattern] on [$own]"
for other in 'caffeinate -i -t 300' 'caffeinate -dis -t 100' 'caffeinate -is claude /goal' '/bin/zsh -c pgrep -f awake-hold 1'; do
  matches "$other" && no "pkill spares [$other]" "pattern [$pattern]" || ok "pkill spares [$other]"
done

run "$FRI" off
eq 'off ends the hold' 'Hold ended' "$OUT"
eq 'off ends only our own hold and starts none' "$first" "$(<"$LOG")"
PKILL_RC=1
run "$FRI" off
eq 'off without a hold says so' '0 No hold to end' "$RC $OUT"
PKILL_RC=3
run "$FRI" off
eq 'off claims nothing when pkill fails' '1 ' "$RC $OUT"
run "$FRI" 18:00
eq 'starts nothing when pkill fails' '1 awake: could not check for an earlier hold, so no new one was started' "$RC $OUT$ERR"
eq 'no hold when pkill fails' "$first" "$(<"$LOG")"
PKILL_RC=0

PKILL_RC=1
for CALLER_OPTION in ksh_arrays err_exit; do
  run "$FRI" sun 18:00
  eq "starts the same hold for a caller with $CALLER_OPTION" '0 Awake until Sun 3 Jan 18:00' "$RC $OUT"
  run "$FRI" off
  eq "off answers a caller with $CALLER_OPTION" '0 No hold to end' "$RC $OUT"
done
CALLER_OPTION=
PKILL_RC=0

ASLEEP_SECS=0
run '2027-01-01 17:58' 18:00
eq 'releases on the minute' $'sleep 30\nsleep 30\nsleep 30\nsleep 30\nreleased' "$(grep -E '^(sleep|released)' "$LOG")"
ASLEEP_SECS=36000
run "$FRI" 18:00
eq 'releases on waking when the end passed during sleep' $'sleep 30\nreleased' "$(grep -E '^(sleep|released)' "$LOG")"
ASLEEP_SECS=$LONG_SLEEP_SECS

HOLD_SECS=$STUB_HOLD_SECS
start=$SECONDS
awake 18:00 2>/dev/null | cat >/dev/null
(( SECONDS - start <= MAX_PIPE_SECS )) && ok 'a pipe does not wait for the hold' || no 'a pipe does not wait for the hold' "took $(( SECONDS - start )) s"

print -r -- "$PASS passed, $FAIL failed"
(( FAIL == 0 ))
