#!/usr/bin/env zsh
set -uo pipefail

DIR=${0:A:h}
MODULE=${MODULE:-$DIR/../config/modules/functions/60-system.zsh}
HELPERS=${HELPERS:-$DIR/../config/helpers.zsh}
PASS=0
FAIL=0
SKIP=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tupdate.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

ok()   { (( ++PASS )); print -r -- "PASS  $1" }
no()   { (( ++FAIL )); print -r -- "FAIL  $1 ($2)" }
skip() { (( ++SKIP )); print -r -- "SKIP  $1 ($2)" }

eq()    { [[ $2 == "$3" ]] && ok "$1" || no "$1" "expected [$2] got [$3]" }
has()   { [[ $3 == *"$2"* ]] && ok "$1" || no "$1" "[$2] not in [$3]" }
lacks() { [[ $3 != *"$2"* ]] && ok "$1" || no "$1" "[$2] found in [$3]" }

# feed sends its first key SETTLE_SECS after $MARK and each further one
# KEY_GAP_SECS later, which outlasts the pause of _update_drop_typing.
SETTLE_SECS=0.3
KEY_GAP_SECS=1.5
# Seconds a slow stub sleeps after touching $MARK. STUB_SLOW outlasts feed's
# first key, STUB_BRIEF ends between the first and the second, STUB_RESUMED
# between the third and the fourth.
STUB_SLOW=5
STUB_BRIEF=1
STUB_RESUMED=$(( SETTLE_SECS + 2.5 * KEY_GAP_SECS ))

STUB_BODY=$WORK/stub-body
print -r -- 'echo "$name $*" >> "$STUB_LOG"
case "${1:-}" in *[!A-Za-z0-9]*|"") sub=_ ;; *) sub=$1 ;; esac
eval "out=\${OUT_$var:-} err=\${ERR_$var:-} mode=\${MODE_${var}_$sub:-\${MODE_$var:-}} rc=\${RC_${var}_$sub:-\${RC_$var:-0}}"
[ -n "$out" ] && printf "%s\n" "$out"
[ -n "$err" ] && printf "%s\n" "$err" >&2
case "$mode" in
  die) touch "$MARK"; sleep "$STUB_SLOW" ;;
  exit130) trap "exit 130" INT; touch "$MARK"; sleep "$STUB_SLOW" ;;
  ignore) trap "" INT; touch "$MARK"; sleep "$STUB_BRIEF" ;;
  tty) echo "$name $(tty-modes)" >> "$STUB_LOG" ;;
esac
exit "$rc"' >| $STUB_BODY

mkstub() {
  print -r -- "#!/bin/sh
name=$2 var=${2//[^a-zA-Z0-9]/_}
. \"\$STUB_BODY\"" >| $1/$2
  chmod +x $1/$2
}

mkswupdate() {
  print -r -- '#!/bin/sh
echo "softwareupdate $*" >> "$STUB_LOG"
if [ "$1" = --list ]; then
  [ -n "${SW_MARK:-}${SW_SLOW:-}" ] && touch "$MARK"
  [ -n "${SW_SLOW:-}" ] && sleep "$SW_SLOW"
  echo "Software Update Tool"
  echo
  echo "Finding available software"
  case "${SW_LIST:-none}" in
    none) echo "No new software available." >&2; exit 0 ;;
    fail) echo "Error: The Internet connection appears to be offline." >&2; exit 1 ;;
  esac
  echo "Software Update found the following new or updated software:"
  if [ "$SW_LIST" = odd ]; then
    printf "%s\n" "* Label: Odd\\cName-1"
  elif [ "$SW_LIST" = nonrec ]; then
    echo "- Label: Tool27.3-1"
  else
    echo "* Label: Safari27.3-27.3"
  fi
  printf "\tTitle: Safari, Version: 27.3, Size: 100K, Recommended: YES,\n"
  if [ "$SW_LIST" = restart ]; then
    echo "* Label: macOS 27.3-27D5"
    printf "\tTitle: macOS 27.3, Version: 27.3, Size: 9000K, Recommended: YES, Action: restart,\n"
  fi
  exit 0
fi
case " $* " in *" --stdinpass "*) IFS= read -r pw; echo "softwareupdate stdin [$pw]" >> "$STUB_LOG" ;; esac
exit "${RC_softwareupdate:-0}"' >| $1/softwareupdate
  chmod +x $1/softwareupdate
}

mksudo() {
  print -r -- '#!/bin/sh
echo "sudo $*" >> "$STUB_LOG"
case "$1" in
  -v) [ -n "${SUDO_MARK:-}" ] && touch "$MARK"
      if [ -n "${SUDO_ASKS:-}" ]; then
        echo "sudo $(tty-modes)" >> "$STUB_LOG"
        exec 3<>/dev/tty
        tty_state=$(stty -g <&3)
        stty -echo <&3
        printf "Password:" >&3
        touch "$MARK"
        IFS= read -r pw <&3
        stty "$tty_state" <&3
        echo "sudo tty [$pw]" >> "$STUB_LOG"
      fi
      exit "${RC_sudo_v:-0}" ;;
  -k) exit 0 ;;
  -S) IFS= read -r pw; echo "sudo stdin [$pw]" >> "$STUB_LOG"; exit "${RC_sudo_v:-0}" ;;
  -n) exit 0 ;;
esac
exec "$@"' >| $1/sudo
  chmod +x $1/sudo
}

mkbin() {
  local dir=$1 tool
  shift
  mkdir -p $dir
  mksudo $dir
  for tool; do
    if [[ $tool == softwareupdate ]]; then mkswupdate $dir; else mkstub $dir $tool; fi
  done
}

ALL_TOOLS=(softwareupdate brew mas mise rustup cargo cargo-install-update sheldon apt-get flatpak)
BIN=$WORK/bin
mkbin $BIN $ALL_TOOLS
FIXHOME=$WORK/home
mkdir -p $FIXHOME/.dotfiles
mkstub $FIXHOME/.dotfiles setup.sh
LOG=$WORK/log
MARK=$WORK/started
# Apple silicon: the same tools plus a sysctl that reports arm64. Without
# sysctl on the PATH, a case runs as on an Intel Mac.
ARM=$WORK/bin-arm
mkbin $ARM $ALL_TOOLS
print -r -- '#!/bin/sh
[ "$*" = "-n hw.optional.arm64" ] && echo "${ARM64:-1}"' >| $ARM/sysctl
chmod +x $ARM/sysctl

# The only host tools on the PATH of a case: with /usr/bin, /usr/sbin or the
# Homebrew prefix on it, the host sudo, softwareupdate or brew would run for
# real where a case leaves its stub out.
SYS=$WORK/sys
mkdir -p $SYS
for tool in zsh cat chmod head ps sleep stty tee touch; do
  ln -s ${commands[$tool]:?$tool not found} $SYS/$tool
done
print -r -- '#!/bin/sh
state=" $(stty -a </dev/tty) "
case $state in *" -echo "*) echo "echo off" ;; *) echo "echo on" ;; esac
case $state in *" -icanon "*) echo "line editing off" ;; esac' >| $SYS/tty-modes
# Like less: its own mode while it reads, then back to what it found. Named
# less, because update looks for that name.
ln -s zsh $SYS/less
PAGER_BODY=$WORK/pager-body
print -r -- '
tty_state=$(stty -g </dev/tty)
stty -icanon -echo </dev/tty
touch "$MARK.pager"
cat >/dev/null
echo "in the pager:" $(tty-modes) >> "$STUB_LOG"
read -s -t $STUB_BRIEF -k 1 key </dev/tty && echo "a key for the pager" >> "$STUB_LOG"
stty "$tty_state" </dev/tty
echo "after the pager:" $(tty-modes) >> "$STUB_LOG"' >| $PAGER_BODY
chmod +x $SYS/tty-modes
STUB_ENV=(HOME=$FIXHOME TMPPREFIX=$WORK/zsh STUB_LOG=$LOG STUB_BODY=$STUB_BODY
  MARK=$MARK HELPERS=$HELPERS MODULE=$MODULE PLATFORM=macos STUB_SLOW=$STUB_SLOW STUB_BRIEF=$STUB_BRIEF)

LOADER='source "$HELPERS"; ZDOTFILES_PLATFORM=$PLATFORM; source "$MODULE"'
DRIVER=$LOADER$'\nupdate "$@"'

run() {
  local bin=$BIN
  [[ $1 == -b ]] && { bin=$2; shift 2 }
  local -a vars
  while [[ $1 != -- ]]; do vars+=("$1"); shift; done
  shift
  : >| $LOG
  env -i $STUB_ENV PATH=$bin:$SYS "${vars[@]}" zsh -f -c "$DRIVER" update "$@" \
    < /dev/null >| $WORK/out 2>| $WORK/err
  RC=$?
  OUT=$(<$WORK/out)
  ERR=$(<$WORK/err)
  CALLS=$(<$LOG)
}

row() {
  local line
  local -a words
  for line in ${(f)OUT}; do
    words=(${=line})
    [[ "$words" == "$1 $2"* ]] && { print -r -- ${words:#(<->s|<->m<->s)}; return }
  done
}

count() { print -r -- ${#${(M)${(f)2}:#${~1}}} }

first_calls() {
  local -a lines=(${(f)CALLS})
  print -r -- ${(F)lines[1,$1]}
}

summary_rows() {
  [[ $OUT == *'==> Summary'* ]] || { print 0; return }
  local rows=${OUT#*==> Summary*$'\n'}
  print -r -- ${#${(f)rows}}
}

MAC_HEAD=('softwareupdate --list' 'sudo -v')
TOOLS=('brew update' 'brew upgrade --yes' 'mas upgrade' 'mise upgrade --global' 'rustup update'
  'cargo install-update -a' 'sheldon lock --update' 'setup.sh --update')
TOOLS_YES=('brew update' 'brew upgrade --yes' 'mas upgrade' 'mise upgrade --global --yes'
  'rustup update' 'cargo install-update -a' 'sheldon --non-interactive lock --update' 'setup.sh --update')
INSTALL=('sudo softwareupdate --install --all --no-scan --agree-to-license'
  'softwareupdate --install --all --no-scan --agree-to-license')
LINUX_HEAD=('sudo -v'
  'sudo apt-get update -qq --error-on=any' 'apt-get update -qq --error-on=any'
  'sudo apt-get full-upgrade -o DPkg::Lock::Timeout=300' 'apt-get full-upgrade -o DPkg::Lock::Timeout=300'
  'flatpak update')

for flag in -h --help; do
  run -- $flag
  eq  "T1 $flag rc" 0 $RC
  has "T1 $flag usage" "Usage: update [-y] [-r]" "$OUT"
  eq  "T1 $flag runs nothing, not even sudo" "" "$CALLS"
done
for bad in "-x" "-f" "--force" "--yes=1" "-yx" "foo" "-y foo" "-- -y"; do
  run -- ${(z)bad}
  eq "T1 '$bad' rc 2" 2 $RC
  has "T1 '$bad' hint on stderr" "Try 'update --help'" "$ERR"
  lacks "T1 '$bad' in update's own format" "zparseopts" "$ERR"
  eq "T1 '$bad' runs nothing" "" "$CALLS"
  eq "T1 '$bad' nothing on stdout" "" "$OUT"
done
run -- foo
has "T1 positional named" "Error: unknown argument: foo" "$ERR"
run -- -yx
has "T1 unknown option named" "Error: unknown option: -yx" "$ERR"
run -- -- -y
has "T1 after --, an argument" "Error: unknown argument: -y" "$ERR"
run SW_LIST=restart -- --yes --restart
eq "T1 long forms" "${(F)MAC_HEAD}"$'\n'"${(F)TOOLS_YES}"$'\n'"${INSTALL[1]} --restart"$'\n'"${INSTALL[2]} --restart" "$CALLS"
run -- --
eq "T1 bare -- accepted" 0 $RC
run -- -y -y
eq "T1 repeated flag accepted" 0 $RC
run SW_LIST=restart -- -yr
eq "T1 bundled -yr rc" 0 $RC
has "T1 bundled -yr restarts" "softwareupdate --install --all --no-scan --agree-to-license --restart" "$CALLS"
run PLATFORM=linux -- -r
eq "T1 --restart on Linux rc 2" 2 $RC
has "T1 --restart on Linux named" "Error: --restart applies to macOS updates only" "$ERR"
eq "T1 --restart on Linux runs nothing" "" "$CALLS"

run --
eq  "T2 rc" 0 $RC
eq  "T2 call order" "${(F)MAC_HEAD}"$'\n'"${(F)TOOLS}" "$CALLS"
eq  "T2 one row per step" 8 $(summary_rows)
eq  "T2 all OK" 8 $(count '  OK  *' "$OUT")
eq  "T2 macOS row" "OK macOS updates none available" "$(row OK 'macOS updates')"
has "T2 says none available" "No macOS updates available." "$OUT"
has "T2 headers on stdout" "==> Homebrew" "$OUT"
lacks "T2 no ANSI color off a terminal" $'\e[' "$OUT$ERR"
eq  "T2 stderr empty" "" "$ERR"
lacks "T2 no Linux steps on macOS" "apt-get" "$CALLS"
lacks "T2 no flatpak on macOS" "flatpak" "$CALLS"

run SW_LIST=restart -- -y
eq  "T3 rc" 0 $RC
eq  "T3 call order" "${(F)MAC_HEAD}"$'\n'"${(F)TOOLS_YES}"$'\n'"${(F)INSTALL}" "$CALLS"
eq  "T3 restart needed, not done" "OK macOS updates restart required" "$(row OK 'macOS updates')"
has "T3 labels listed" "* Label: macOS 27.3-27D5" "$OUT"
lacks "T3 never --restart without -r" "--restart" "$CALLS"
run SW_LIST=restart -- -y -r
has "T3 -r passes --restart" "${INSTALL[1]} --restart" "$CALLS"
eq  "T3 -r row has no restart note" "OK macOS updates" "$(row OK 'macOS updates')"
run SW_LIST=one -- -y
eq  "T3 no restart needed, no note" "OK macOS updates" "$(row OK 'macOS updates')"
run SW_LIST=odd -- -y
has "T3 backslashes printed verbatim" '* Label: Odd\cName-1' "$OUT"
run SW_LIST=nonrec -- -y
has "T3 a non-recommended update is found" "- Label: Tool27.3-1" "$OUT"
has "T3 a non-recommended update installs" "${INSTALL[1]}" "$CALLS"
run SW_LIST=restart -- --restart
eq  "T3 -r alone asks, no terminal skips" 0 $(count '*--install*' "$CALLS")

run SW_LIST=one --
eq  "T4 rc" 0 $RC
eq  "T4 no install" 0 $(count '*--install*' "$CALLS")
eq  "T4 row" "SKIPPED macOS updates no terminal to confirm, run update -y" "$(row SKIPPED 'macOS updates')"
lacks "T4 no prompt printed" "[y/N]" "$OUT$ERR"
eq  "T4 install still last in order" "setup.sh --update" "${${(f)CALLS}[-1]}"

run SW_LIST=fail --
eq  "T5 listing failure rc" 1 $RC
eq  "T5 listing failure row" "FAILED macOS updates listing failed, exit 1" "$(row FAILED 'macOS updates')"
has "T5 listing output on stderr" "appears to be offline" "$ERR"
has "T5 listing error line" "Error: macOS updates failed: listing failed, exit 1" "$ERR"
eq  "T5 listing failure installs nothing" 0 $(count '*--install*' "$CALLS")
has "T5 other steps still run" "setup.sh --update" "$CALLS"
run SW_LIST=fail -- -y
eq  "T5 listing failure with -y installs nothing" 0 $(count '*--install*' "$CALLS")
run SW_LIST=one RC_softwareupdate=3 -- -y
eq  "T5 install failure rc" 1 $RC
eq  "T5 install failure row" "FAILED macOS updates exit 3" "$(row FAILED 'macOS updates')"
mkbin $WORK/bin-nosw brew
run -b $WORK/bin-nosw --
eq  "T5 no softwareupdate" "SKIPPED macOS updates softwareupdate not installed" "$(row SKIPPED 'macOS updates')"

run SW_LIST=restart -- -y
lacks "T15 Intel: no owner password" "--stdinpass" "$CALLS"
run -b $ARM SW_LIST=restart -- -y
eq  "T15 Apple silicon, no terminal: rc" 0 $RC
eq  "T15 Apple silicon, no terminal: installs as before" "OK macOS updates restart required" "$(row OK 'macOS updates')"
has "T15 Apple silicon, no terminal: plain install" "${INSTALL[1]}"$'\n' "$CALLS"$'\n'
lacks "T15 Apple silicon, no terminal: no owner password" "--stdinpass" "$CALLS"
eq  "T15 Apple silicon, no terminal: plain sudo" "${(F)MAC_HEAD}" "$(first_calls 2)"
has "T15 Apple silicon, no terminal: other steps run" "setup.sh --update" "$CALLS"
run -b $ARM --
eq  "T15 Apple silicon, no update: plain sudo" "${(F)MAC_HEAD}" "$(first_calls 2)"
run -b $ARM ARM64=0 SW_LIST=restart -- -y
has "T15 sysctl 0 is Intel: installs as before" "${INSTALL[1]}"$'\n' "$CALLS"$'\n'
lacks "T15 sysctl 0 is Intel: no owner password" "--stdinpass" "$CALLS"

run RC_brew_update=1 --
eq  "T6 brew update failure rc" 1 $RC
has "T6 upgrade still runs after a failed brew update" "brew upgrade" "$CALLS"
eq  "T6 brew update failure row" "FAILED Homebrew brew update failed, see the brew output" "$(row FAILED Homebrew)"
has "T6 later steps run" "mas upgrade" "$CALLS"
run RC_brew_upgrade=1 --
eq  "T6 brew upgrade failure row" "FAILED Homebrew exit 1" "$(row FAILED Homebrew)"
eq  "T6 other rows OK" "OK mise tools" "$(row OK 'mise tools')"
run RC_mas=2 ERR_mas="mas: Warning: 1 error" --
eq  "T6 mas rc" 1 $RC
eq  "T6 mas row" "FAILED App Store apps exit 2" "$(row FAILED 'App Store apps')"
has "T6 inline error on stderr" "Error: App Store apps failed: exit 2" "$ERR"
has "T6 mas stderr streams to stderr" "mas: Warning: 1 error" "$ERR"
lacks "T6 mas stderr not merged into stdout" "mas: Warning" "$OUT"
has "T6 mas failure, later steps run" "setup.sh --update" "$CALLS"
run OUT_mas="Installed Xcode" --
has "T6 mas stdout streams to stdout" "Installed Xcode" "$OUT"
for label tool in 'mise tools' mise 'Rust toolchain' rustup 'cargo packages' cargo \
    'sheldon plugins' sheldon 'agent skills' setup.sh; do
  run RC_${tool//[^a-zA-Z0-9]/_}=4 --
  eq "T6 $label failure rc" 1 $RC
  eq "T6 $label failure row" "FAILED $label exit 4" "$(row FAILED $label)"
done
run RC_sudo_v=1 --
eq  "T6 sudo failure rc" 1 $RC
eq  "T6 sudo failure runs only the check" "${(F)MAC_HEAD}" "$CALLS"
has "T6 sudo failure named" "Error: sudo authentication failed, no step ran" "$ERR"
lacks "T6 sudo failure prints no summary" "Summary" "$OUT"

mkbin $WORK/bin-bare softwareupdate
run -b $WORK/bin-bare --
eq "T7 rc" 0 $RC
eq "T7 only the macOS and Claude rows" 2 $(summary_rows)
for label in Homebrew 'App Store apps' 'mise tools' 'Rust toolchain' 'cargo packages' 'sheldon plugins'; do
  lacks "T7 $label left out" "$label" "$OUT"
done
for label tool in Homebrew brew 'App Store apps' mas 'mise tools' mise 'Rust toolchain' rustup \
    'sheldon plugins' sheldon; do
  mkbin $WORK/bin-no-$tool ${ALL_TOOLS:#$tool}
  run -b $WORK/bin-no-$tool --
  lacks "T7 without $tool, $label left out" "$label" "$OUT"
  eq "T7 without $tool, every other row stays" 7 $(summary_rows)
done
mkbin $WORK/bin-no-cargo ${ALL_TOOLS:#cargo(|-install-update)}
run -b $WORK/bin-no-cargo --
lacks "T7 without cargo, cargo packages left out" "cargo packages" "$OUT"
eq "T7 without cargo, every other row stays" 7 $(summary_rows)
mkbin $WORK/bin-cargo cargo
run -b $WORK/bin-cargo --
eq "T7 cargo without cargo-update skipped" "SKIPPED cargo packages cargo-install-update not installed" "$(row SKIPPED 'cargo packages')"
run HOME=$WORK/nohome --
eq "T7 setup.sh missing" "SKIPPED agent skills setup.sh not found" "$(row SKIPPED 'agent skills')"
run ZDOTFILES_DIR=$FIXHOME/.dotfiles HOME=$WORK/nohome --
has "T7 ZDOTFILES_DIR honored" "setup.sh --update" "$CALLS"
mkdir -p $WORK/noexec/.dotfiles
: >| $WORK/noexec/.dotfiles/setup.sh
run HOME=$WORK/noexec --
eq "T7 setup.sh not executable" "SKIPPED agent skills setup.sh not executable" "$(row SKIPPED 'agent skills')"

run PLATFORM=linux --
eq  "T8 rc" 0 $RC
eq  "T8 call order" "${(F)LINUX_HEAD}"$'\n'"${(F)${(@)TOOLS:#mas upgrade}}" "$CALLS"
lacks "T8 no App Store on Linux" "mas" "$CALLS"
lacks "T8 no softwareupdate on Linux" "softwareupdate" "$CALLS"
eq  "T8 one row per step" 8 $(summary_rows)
eq  "T8 all OK" 8 $(count '  OK  *' "$OUT")
run PLATFORM=linux -- -y
has "T8 -y full-upgrade" "apt-get full-upgrade -y -o DPkg::Lock::Timeout=300" "$CALLS"
has "T8 -y flatpak" "flatpak update -y" "$CALLS"
has "T8 -y brew" "brew upgrade --yes" "$CALLS"
run PLATFORM=linux RC_apt_get_update=100 --
eq  "T8 refresh failure rc" 1 $RC
has "T8 upgrade runs after a failed refresh" "apt-get full-upgrade" "$CALLS"
eq  "T8 refresh failure row" "FAILED APT packages package list refresh failed, see the apt output" "$(row FAILED 'APT packages')"
run PLATFORM=linux RC_apt_get=100 --
eq  "T8 failed upgrade wins over a failed refresh" "FAILED APT packages exit 100" "$(row FAILED 'APT packages')"
has "T8 later steps run" "flatpak update" "$CALLS"
run PLATFORM=linux RC_flatpak=1 --
eq  "T8 flatpak failure row" "FAILED Flatpak apps exit 1" "$(row FAILED 'Flatpak apps')"
mkbin $WORK/bin-noapt brew
run -b $WORK/bin-noapt PLATFORM=linux --
eq  "T8 no apt-get, no sudo" "brew update"$'\n'"brew upgrade --yes"$'\n'"setup.sh --update" "$CALLS"
lacks "T8 no apt-get, no row" "APT packages" "$OUT"
lacks "T8 no flatpak, no row" "Flatpak apps" "$OUT"
mkbin $WORK/bin-nosudo apt-get brew
rm $WORK/bin-nosudo/sudo
run -b $WORK/bin-nosudo PLATFORM=linux --
eq  "T8 no sudo rc" 0 $RC
eq  "T8 no sudo, the other steps run" "brew update"$'\n'"brew upgrade --yes"$'\n'"setup.sh --update" "$CALLS"
eq  "T8 no sudo row" "SKIPPED APT packages sudo not installed" "$(row SKIPPED 'APT packages')"
run PLATFORM=linux RC_sudo_v=1 --
eq  "T8 sudo failure rc" 1 $RC
eq  "T8 sudo failure runs nothing else" "sudo -v" "$CALLS"

run RC_mas=1 --
has "T9 OK row aligned" $'\n'"$(printf '  %-6s  %-15s  ' OK Homebrew)" "$OUT"
has "T9 FAILED row aligned" $'\n'"$(printf '  %-6s  %-15s  ' FAILED 'App Store apps')" "$OUT"
has "T9 summary header" "==> Summary: " "$OUT"
dur() {
  env -i PATH=$SYS TMPPREFIX=$WORK/zsh HELPERS=$HELPERS MODULE=$MODULE PLATFORM=macos \
    zsh -f -c "$LOADER"'; local REPLY; _update_duration $1; print -r -- $REPLY' _ $1
}
for secs want in 0 0s 59 59s 60 1m00s 61 1m01s 3599 59m59s 3600 60m00s; do
  eq "T9 duration $secs" $want "$(dur $secs)"
done

resrc=$(env -i $STUB_ENV PATH=$BIN:$SYS zsh -f -c '
  repeat 2; do
    source "$HELPERS"; ZDOTFILES_PLATFORM=$PLATFORM; source "$MODULE"
    update -h | { read -r line; print -r -- $line; cat >/dev/null }
    update >/dev/null
    print -r -- "rc=$?"
  done' < /dev/null 2>&1)
eq "T10 re-sourced twice" $'Usage: update [-y] [-r]\nrc=0\nUsage: update [-y] [-r]\nrc=0' "$resrc"

# The modules update loads are preloaded: loading one adds its own parameters.
leak=$(env -i $STUB_ENV PATH=$BIN:$SYS SW_LIST=restart RC_mas=1 zsh -f -c '
  zmodload zsh/zutil zsh/system zsh/zselect
  source "$HELPERS"; ZDOTFILES_PLATFORM=$PLATFORM; source "$MODULE"
  note=caller list=caller answer=caller labels=caller REPLY=caller
  typeset -a before funcs
  typeset opts
  before=(${(k)parameters}) funcs=(${(k)functions}) opts=$(setopt)
  update -y >/dev/null 2>&1
  print -r -- rc=$?
  print -r -- new=${${(k)parameters}:|before}
  print -r -- funcs=${${(k)functions}:|funcs}
  print -r -- opts=$([[ $(setopt) == $opts ]] && print same)
  print -r -- vars=$note,$list,$answer,$labels,$REPLY' < /dev/null)
eq "T11 the probe run failed a step" "rc=1" "${${(f)leak}[1]}"
eq "T11 no new parameters" "new=" "${${(f)leak}[2]}"
eq "T11 no new functions, no TRAPINT left" "funcs=" "${${(f)leak}[3]}"
eq "T11 options restored" "opts=same" "${${(f)leak}[4]}"
eq "T11 caller variables untouched" "vars=caller,caller,caller,caller,caller" "${${(f)leak}[5]}"
# The run's subshell hides a helper's leak from the caller, so _update_run's
# own contract is checked directly
note=$(env -i $STUB_ENV PATH=$SYS zsh -f -c "$LOADER"'
  local -a step_labels step_states step_secs step_notes
  local -i printed=0 current_start=0
  local current_label=
  local -A out err
  sets_note() { note="set by the step"; return 1 }
  note=caller
  _update_run Step sets_note >/dev/null 2>&1
  print -r -- "$note|$step_notes[1]"' < /dev/null 2>&1)
eq "T11 _update_run keeps note to itself" "caller|set by the step" "$note"

mkbin $WORK/bin-late softwareupdate
OUT=$(env -i $STUB_ENV PATH=$WORK/bin-late:$SYS MKSTUB="$(whence -f mkstub)" LATE=$WORK/bin-late zsh -f -c '
  eval "$MKSTUB"
  source "$HELPERS"; ZDOTFILES_PLATFORM=$PLATFORM; source "$MODULE"
  update >/dev/null 2>&1
  hash -f
  mkstub $LATE rustup
  update 2>/dev/null' < /dev/null 2>&1)
eq "T12 rustup found after install" "OK Rust toolchain" "$(row OK 'Rust toolchain')"

# The real keepalive interval is 60 s, so a keepalive holding a pipe on
# update's output open would outlast PIPE_LIMIT_SECS.
KEEPALIVE_TEST_CS=10
OWNER_SECS=1
WATCH_SECS=2
MIN_REFRESHES=3
REAP_POLLS=20
REAP_POLL_SECS=0.05
PIPE_LIMIT_SECS=10
REAP=(REAP_POLLS=$REAP_POLLS REAP_POLL_SECS=$REAP_POLL_SECS)
: >| $LOG
keep=$(env -i $STUB_ENV PATH=$BIN:$SYS OWNER_SECS=$OWNER_SECS WATCH_SECS=$WATCH_SECS \
    INTERVAL=$KEEPALIVE_TEST_CS zsh -f -c '
  source "$HELPERS"; source "$MODULE"
  integer keepalive_pid
  setopt no_bg_nice
  sleep $OWNER_SECS & owner=$!
  _update_sudo_keepalive $owner $INTERVAL
  sleep $WATCH_SECS
  print -r -- ${#${(M)${(f)"$(<$STUB_LOG)"}:#sudo -n -v}}
  kill -0 $keepalive_pid 2>/dev/null && print alive || print gone' < /dev/null 2>&1)
(( ${${(f)keep}[1]} >= MIN_REFRESHES )) && ok "T13 refreshes repeatedly with sudo -n -v" || no "T13 refreshes repeatedly with sudo -n -v" "$keep"
eq "T13 stops once the owner exits" "gone" "${${(f)keep}[2]}"
left=$(env -i $STUB_ENV PATH=$BIN:$SYS KPID=$WORK/kpid $REAP zsh -f -c "$LOADER"'
  functions[_test_keepalive]=$functions[_update_sudo_keepalive]
  _update_sudo_keepalive() { _test_keepalive "$@"; print -r -- $keepalive_pid >| $KPID }
  update >/dev/null 2>&1
  repeat $REAP_POLLS; do kill -0 $(<$KPID) 2>/dev/null || break; sleep $REAP_POLL_SECS; done
  kill -0 $(<$KPID) 2>/dev/null && print alive || print gone' < /dev/null 2>&1)
eq "T13 keepalive gone after update" "gone" "$left"
owner=$(env -i $STUB_ENV PATH=$BIN:$SYS KPID=$WORK/kpid zsh -f -c "$LOADER"'
  zmodload zsh/system
  functions[_test_keepalive]=$functions[_update_sudo_keepalive]
  _update_sudo_keepalive() { print -r -- "$1 $sysparams[pid] $$" >| $KPID; _test_keepalive "$@" }
  update 2>&1 | cat >/dev/null
  read -r watched current shell < $KPID
  [[ $watched == $current && $watched != $shell ]] && print subshell || print "$watched $current $shell"' < /dev/null 2>&1)
eq "T13 piped, the keepalive watches the update subshell, not the shell" "subshell" "$owner"
nokeep=$(env -i $STUB_ENV PATH=$BIN:$SYS zsh -f -c "$LOADER"'
  zmodload() { [[ $1 == zsh/zselect ]] && return 1; builtin zmodload "$@" }
  update >/dev/null 2>&1
  print -r -- rc=$?' < /dev/null 2>&1)
eq "T13 no keepalive, the run goes on" "rc=0" "$nokeep"
has "T13 no keepalive, steps still run" "setup.sh --update" "$(<$LOG)"
SECONDS=0
env -i $STUB_ENV PATH=$BIN:$SYS zsh -f -c "$DRIVER" update < /dev/null 2>&1 | cat >/dev/null
(( SECONDS < PIPE_LIMIT_SECS )) && ok "T13 update | cat ends with update" || no "T13 update | cat ends with update" "${SECONDS}s"

pty() {
  if script --version >/dev/null 2>&1; then
    script -qec "${(j: :)${(q)@}}" /dev/null
  else
    script -q /dev/null "$@"
  fi
}
if ! pty true < /dev/null >/dev/null 2>&1; then
  skip "T14 pty" "no pseudo-terminal (sandboxed?)"
else
  ptyrun() {
    local cmd=$1
    shift
    : >| $LOG
    pty env -i $STUB_ENV PATH=$BIN:$SYS TERM=xterm "$@" \
      zsh -fi -c "$LOADER; $cmd"'; print "RC=$?"' 2>&1 < /dev/null | tr -d '\r'
  }
  out=$(ptyrun update RC_mas=1)
  has "T14 color on a terminal" $'\e[1;34m==>' "$out"
  has "T14 colored error" $'\e[1;31mError:' "$out"
  out=$(ptyrun update NO_COLOR=1)
  lacks "T14 NO_COLOR" $'\e[' "$out"
  has "T14 NO_COLOR plain header" "==> Homebrew" "$out"
  out=$(ptyrun update NO_COLOR= RC_mas=1)
  has "T14 empty NO_COLOR keeps color" $'\e[1;34m==>' "$out"
  out=$(ptyrun update TERM=dumb)
  lacks "T14 TERM=dumb" $'\e[' "$out"
  has "T14 TERM=dumb plain header" "==> Homebrew" "$out"
  out=$(ptyrun "update 2>$WORK/errfile" RC_mas=1)
  has "T14 stdout colored, stderr to a file" $'\e[1;34m==>' "$out"
  has "T14 stderr file has the error" "Error: App Store apps failed" "$(<$WORK/errfile)"
  lacks "T14 stderr file plain" $'\e[' "$(<$WORK/errfile)"
  out=$(ptyrun "update | cat" RC_mas=1)
  lacks "T14 stdout piped plain" $'\e[1;34m==>' "$out"
  has "T14 stderr on the terminal colored" $'\e[1;31mError:' "$out"

  # Lines typed after a key wait in the terminal until the shell reads them.
  # $? is probed on a later input line because an interrupt must also abort
  # the rest of the line that ran update. An empty first key delays the next
  # by KEY_GAP_SECS, giving a prompt time to show up. The lines after the keys
  # wait for the next shell prompt ($DONE), because update drops what is typed
  # until sudo is done, and Linux loses part of what follows ^C at a prompt. A
  # run that does not get there is stopped with ^C, so its case fails and does
  # not hang.
  # A key that starts with TYPED arrives character by character, like typing.
  print -r -- $LOADER'
precmd() { print at-prompt >| $DONE }
preexec() { : >| $DONE }' >| $WORK/driver.zsh
  DONE=$WORK/done
  KEY_GAP=$'\x1f'
  TYPED=$'\x1e'
  feed() {
    local -ri max_polls=100
    local -r poll_interval=0.1 typing_interval=0.12
    local -i i
    local char
    local -a keys=("${(@ps:$KEY_GAP:)2}")
    print -r -- "source \"\$DRIVER_FILE\"; $1; print AFTER-ON-SAME-LINE"
    for (( i = 0; i < max_polls; i++ )); do [[ -e $MARK ]] && break; sleep $poll_interval; done
    sleep $SETTLE_SECS
    for (( i = 1; i <= $#keys; i++ )); do
      (( i > 1 )) && sleep $KEY_GAP_SECS
      : >| $DONE
      if [[ $keys[i] == $TYPED* ]]; then
        for char in "${(@s::)keys[i]#$TYPED}"; do printf '%s' "$char"; sleep $typing_interval; done
      else
        printf '%s' "$keys[i]"
      fi
    done
    for (( i = 0; i < max_polls; i++ )); do [[ -s $DONE ]] && break; sleep $poll_interval; done
    [[ -s $DONE ]] || printf '\003'
    print -r -- 'print RC=$?'
    print -r -- 'exit'
  }
  # An outer interactive shell runs the shell under test as a job, as a
  # terminal window's login does. Run directly under script, the shell under
  # test leads an orphaned process group, and the kernel discards ^Z for
  # tools run in that group without job control.
  ptykey() {
    local cmd=$1 key=$2
    shift 2
    : >| $LOG
    rm -f $MARK $DONE
    out=$(feed $cmd $key | pty env -i $STUB_ENV PATH=$BIN:$SYS TERM=dumb NO_COLOR=1 \
      DRIVER_FILE=$WORK/driver.zsh DONE=$DONE "$@" zsh -fi -c 'zsh -fi; :' 2>&1 | tr -d '\r')
  }

  ptykey update ${KEY_GAP}y SW_LIST=one SW_MARK=1
  has "T14 prompt shown" "Install 1 macOS update(s) at the end of the run? [y/N]" "$out"
  [[ $out == *'[y/N]'*'==> Homebrew'* ]] && ok "T14 prompt before the first tool step" \
    || no "T14 prompt before the first tool step" "$out"
  has "T14 y installs" "${INSTALL[1]}" "$(<$LOG)"
  ptykey update ${KEY_GAP}n SW_LIST=one SW_MARK=1
  eq  "T14 n declines" 0 $(count '*--install*' "$(<$LOG)")
  OUT=$out
  eq  "T14 declined row" "SKIPPED macOS updates declined" "$(row SKIPPED 'macOS updates')"
  ptykey "update 2>/dev/null >/dev/null" ${KEY_GAP}y SW_LIST=one SW_MARK=1
  has "T14 prompt on the terminal with both streams redirected" "[y/N]" "$out"
  has "T14 answer read with both streams redirected" "${INSTALL[1]}" "$(<$LOG)"
  ptykey "update < /dev/null" ${KEY_GAP}y SW_LIST=one SW_MARK=1
  lacks "T14 stdin not a terminal: no prompt" "[y/N]" "$out"
  OUT=$out
  eq  "T14 stdin not a terminal: skipped" "SKIPPED macOS updates no terminal to confirm, run update -y" "$(row SKIPPED 'macOS updates')"
  ptykey update ${TYPED}nnnnnnnnnnnn${KEY_GAP}y SW_LIST=one SW_SLOW=$STUB_BRIEF
  has "T14 typing across the end of the check does not answer" "${INSTALL[1]}" "$(<$LOG)"

  ARM_INSTALL="sudo softwareupdate --install --all --no-scan --agree-to-license --user $USERNAME --stdinpass"
  ptykey "update -y" ${KEY_GAP}$' s3cret \n' PATH=$ARM:$SYS SW_LIST=restart SW_MARK=1
  has "T15 password prompt" "Password for $USERNAME (sudo and macOS updates): " "$out"
  eq  "T15 one prompt" 1 $(count '*Password*' "$out")
  lacks "T15 password not echoed" "s3cret" "$out"
  has "T15 sudo checks the typed password, spaces kept" "sudo -k"$'\n'"sudo -S -p  -v"$'\n'"sudo stdin [ s3cret ]" "$(<$LOG)"
  lacks "T15 no second sudo prompt" $'\nsudo -v\n' $'\n'"$(<$LOG)"$'\n'
  has "T15 owner password to softwareupdate" "$ARM_INSTALL"$'\n'"${ARM_INSTALL#sudo }"$'\n'"softwareupdate stdin [ s3cret ]" "$(<$LOG)"
  has "T15 run completes" "RC=0" "$out"
  ptykey 'update -y; print UPDATE_RC=$?' ${KEY_GAP}$'wrong\n' PATH=$ARM:$SYS SW_LIST=restart SW_MARK=1 RC_sudo_v=1
  has "T15 wrong password: rc 1" "UPDATE_RC=1" "$out"
  has "T15 wrong password named" "Error: sudo authentication failed, no step ran" "$out"
  lacks "T15 wrong password: no tool step" "brew" "$(<$LOG)"
  ptykey "update -y -r" ${KEY_GAP}$'s3cret\n' PATH=$ARM:$SYS SW_LIST=restart SW_MARK=1
  has "T15 -r keeps the owner password" "softwareupdate --install --all --no-scan --agree-to-license --restart --user $USERNAME --stdinpass" "$(<$LOG)"
  ptykey "update -y" ${KEY_GAP}$'\003' PATH=$ARM:$SYS SW_LIST=restart SW_MARK=1
  has "T15 ^C at the password: rc 130" "RC=130" "$out"
  OUT=$out
  eq  "T15 ^C at the password: row" "SKIPPED macOS updates interrupted before the install" "$(row SKIPPED 'macOS updates')"
  lacks "T15 ^C at the password: no tool step" "brew" "$(<$LOG)"
  ptykey update ${KEY_GAP}n PATH=$ARM:$SYS SW_LIST=restart SW_MARK=1
  lacks "T15 declined: no password prompt" "Password for" "$out"
  has "T15 declined: plain sudo" "sudo -v" "$(<$LOG)"

  ptykey "update -y" ${TYPED}123456789abc$'\n'${KEY_GAP}$'s3cret\n' PATH=$ARM:$SYS SW_LIST=restart SW_SLOW=$STUB_BRIEF
  lacks "T16 typing across the end of the check: not shown" "abc" "$out"
  has "T16 typing across the end of the check: the prompt takes the later password" "sudo stdin [s3cret]" "$(<$LOG)"
  ptykey update $'early1\n'${KEY_GAP}${KEY_GAP}$'s3cretx\x7f\n' SW_SLOW=$STUB_BRIEF SUDO_ASKS=1
  lacks "T16 sudo's own prompt: not shown" "early1" "$out"
  has "T16 sudo's own prompt takes the later password" "sudo tty [s3cret]" "$(<$LOG)"
  ptykey update ${TYPED}123456789abc$'\n' SW_SLOW=$STUB_BRIEF MODE_brew_update=tty
  lacks "T16 sudo asks nothing: neither shown nor run as a command" "abc" "$out"
  has "T16 sudo asks nothing: run completes" "RC=0" "$out"
  has "T16 echo back for the tool steps" "brew echo on" "$(<$LOG)"
  ptykey update ${KEY_GAP}${TYPED}xearly1$'\n' SW_LIST=one SW_MARK=1
  lacks "T16 typed at [y/N], sudo asks nothing: neither shown nor run" "early1" "$out"
  has "T16 typed at [y/N], sudo asks nothing: run completes" "RC=0" "$out"
  ptykey update ${KEY_GAP}${TYPED}yearly1$'\n'${KEY_GAP}$'s3cret\n' PATH=$ARM:$SYS SW_LIST=one SW_MARK=1
  lacks "T16 typed right after y: not shown" "early1" "$out"
  has "T16 typed right after y: the answer is" "[y/N] y"$'\n' "$out"
  has "T16 typed right after y: the prompt takes the later password" "sudo stdin [s3cret]" "$(<$LOG)"
  ptykey "update -y" $'\032'${KEY_GAP}$'fg\n'${KEY_GAP}$'early1\n'${KEY_GAP}${KEY_GAP}$'s3cret\n' \
    PATH=$ARM:$SYS SW_LIST=restart SW_SLOW=$STUB_RESUMED
  has "T16 ^Z then fg: suspended" "suspended" "$out"
  lacks "T16 ^Z then fg: not shown" "early1" "$out"
  has "T16 ^Z then fg: the prompt takes the later password" "sudo stdin [s3cret]" "$(<$LOG)"
  ptykey update ${KEY_GAP}$'\032'${KEY_GAP}$'fg\n'${KEY_GAP}y SW_LIST=one SW_MARK=1
  has "T16 ^Z then fg at [y/N]: installs" "${INSTALL[1]}" "$(<$LOG)"
  has "T16 ^Z then fg at [y/N]: y needs no Enter" "RC=0" "$out"
  ptykey update ${KEY_GAP}n${KEY_GAP}$'s3cretx\x7f\n' SW_LIST=one SW_MARK=1 SUDO_ASKS=1
  has "T16 Backspace works at sudo's prompt after n" "sudo tty [s3cret]" "$(<$LOG)"
  ptykey update $'s3cret\n' PLATFORM=linux SUDO_ASKS=1
  has "T16 Linux: hidden before sudo asks" "sudo echo off" "$(<$LOG)"
  ptykey update ${TYPED}123456789abc$'\n' PLATFORM=linux SUDO_MARK=1
  lacks "T16 Linux, sudo asks nothing: neither shown nor run as a command" "abc" "$out"
  has "T16 Linux, sudo asks nothing: run completes" "RC=0" "$out"
  ptykey 'zmodload zsh/system; tty_state=; { _update_hide_typing; print HIDE_RC=$?; tty_state=set; _update_drop_typing 1; print DROP_RC=$? } &
    sleep $STUB_BRIEF; kill -9 %1 2>/dev/null; touch $MARK' $'\n'
  has "T16 in the background: terminal left alone" $'HIDE_RC=1\nDROP_RC=1\n' "$out"
  ptykey 'update & :' $'fg\n'${KEY_GAP}y${KEY_GAP}${KEY_GAP}${KEY_GAP}n SW_LIST=one SW_SLOW=$STUB_RESUMED
  has "T16 & then fg: an early y does not answer" "[y/N] n"$'\n' "$out"
  ptykey update $'\032'${KEY_GAP}$'bg\n'${KEY_GAP}${KEY_GAP}$'fg\n'${KEY_GAP}y SW_LIST=one SW_SLOW=$STUB_RESUMED
  has "T16 ^Z then bg: [y/N] waits for fg" "${INSTALL[1]}" "$(<$LOG)"
  ptykey "update -y" $'\032'${KEY_GAP}$'bg\n'${KEY_GAP}${KEY_GAP}$'bg\n'${KEY_GAP}$'fg\n'${KEY_GAP}$'s3cret\n' \
    PATH=$ARM:$SYS SW_LIST=restart SW_SLOW=$STUB_RESUMED
  has "T16 ^Z then bg twice: the password prompt waits for fg" "sudo stdin [s3cret]" "$(<$LOG)"
  lacks "T16 ^Z then bg twice: password not shown" "s3cret" "$out"
  mkdir -p $WORK/bin-nops
  print -r -- '#!/bin/sh' >| $WORK/bin-nops/ps
  chmod +x $WORK/bin-nops/ps
  ptykey update $'early1\n' PATH=$WORK/bin-nops:$BIN:$SYS SW_SLOW=$STUB_BRIEF
  lacks "T16 no answer from ps: not shown" "early1" "$out"
  # The wait for the pager lasts until it is ready, also on a busy machine
  mkdir -p $WORK/bin-pager
  print -r -- "#!/bin/sh
echo 'waits for a pager' >> \"\$STUB_LOG\"
until [ -e \"\$MARK.pager\" ]; do $SYS/sleep \"\$@\"; done" >| $WORK/bin-pager/sleep
  chmod +x $WORK/bin-pager/sleep
  ptykey "update 2>&1 | less -f $PAGER_BODY" $'\n' PATH=$WORK/bin-pager:$BIN:$SYS SUDO_MARK=1 RC_brew=1
  has "T16 pager: keeps its mode after a failed step" "in the pager: echo off line editing off" "$(<$LOG)"
  has "T16 pager: waited for" "waits for a pager" "$(<$LOG)"
  has "T16 pager: keys left to it after sudo" "a key for the pager" "$(<$LOG)"
  has "T16 pager: terminal back to normal after it" "after the pager: echo on"$'\n' "$(<$LOG)"$'\n'
  ptykey "less -fc '$SYS/sleep $STUB_SLOW; :' & update 2>&1 | tee /dev/null; kill %1" $'\n' PATH=$WORK/bin-pager:$BIN:$SYS SW_MARK=1
  has "T16 tee, less in the background: run completes" "==> Summary" "$out"
  lacks "T16 tee, less in the background: hidden without a wait" "waits for a pager" "$(<$LOG)"

  # An interactive zsh repairs the terminal itself, so a script runs update here
  print -r -- '#!/bin/sh
trap : INT
zsh -f -c "source \"\$DRIVER_FILE\"; $1"
tty-modes' >| $WORK/script-caller
  chmod +x $WORK/script-caller
  ptykey "$WORK/script-caller update" $'\003' SW_SLOW=$STUB_SLOW
  has "T16 ^C in a script: echo back" "echo on" "$out"
  ptykey "$WORK/script-caller update" $'\032'${KEY_GAP}$'fg\n'${KEY_GAP}$'early1\n' SW_SLOW=$STUB_RESUMED
  has "T16 ^Z then fg in a script: suspended" "suspended" "$out"
  lacks "T16 ^Z then fg in a script: not shown" "early1" "$out"
  ptykey "$WORK/script-caller 'update | head -1'" $'\n' SW_SLOW=$STUB_BRIEF
  has "T16 killed in a script (SIGPIPE): echo back" "echo on" "$out"
  print -r -- "source $WORK/driver.zsh"'
read() {
  [[ $1 == -q ]] || { builtin read "$@"; return }
  stty -icanon </dev/tty
  kill -TERM $sysparams[pid]
}' >| $WORK/killed-at-question.zsh
  ptykey "$WORK/script-caller update" $'\n' SW_LIST=one SW_MARK=1 DRIVER_FILE=$WORK/killed-at-question.zsh
  has "T16 killed at [y/N] in a script: echo and line editing back" "[y/N] echo on"$'\nAFTER' "$out"
  ptykey "$WORK/script-caller 'update >/dev/null & sleep $STUB_BRIEF; tty-modes; wait'" $'\n' SW_SLOW=$STUB_BRIEF
  has "T16 background job of a script: ran" "setup.sh --update" "$(<$LOG)"
  lacks "T16 background job of a script: terminal left alone" "echo off" "$out"
  # Keeps ps running at the second ^C, sent typing_interval after the first
  SLOW_PS_SECS=0.3
  mkdir -p $WORK/bin-slowps
  print -r -- "#!/bin/sh
sleep $SLOW_PS_SECS
exec ${commands[ps]} \"\$@\"" >| $WORK/bin-slowps/ps
  chmod +x $WORK/bin-slowps/ps
  ptykey update ${TYPED}$'\003\003' PATH=$WORK/bin-slowps:$BIN:$SYS SW_SLOW=$STUB_SLOW
  has "T16 second ^C: summary kept" "INTERRUPTED  macOS updates" "$out"

  ptykey update $'\003' SW_SLOW=$STUB_SLOW
  has "T14 ^C in the check: rc 130" "RC=130" "$out"
  has "T14 ^C in the check: interrupted row" "INTERRUPTED  macOS updates" "$out"
  lacks "T14 ^C in the check: no tool step" "brew" "$(<$LOG)"
  ptykey update ${KEY_GAP}$'\003' SW_LIST=one SW_MARK=1
  has "T14 ^C at the prompt: rc 130" "RC=130" "$out"
  has "T14 ^C at the prompt: interrupted row" "INTERRUPTED  macOS updates" "$out"
  lacks "T14 ^C at the prompt: no tool step" "brew" "$(<$LOG)"
  ptykey update $'\003' SW_LIST=fail MODE_brew=die
  OUT=$out
  eq  "T14 ^C after a failed check: row kept" "FAILED macOS updates listing failed, exit 1" "$(row FAILED 'macOS updates')"
  ptykey "update -y" $'\003' SW_LIST=one MODE_brew=die
  OUT=$out
  eq  "T14 ^C before the install: row" "SKIPPED macOS updates interrupted before the install" "$(row SKIPPED 'macOS updates')"
  eq  "T14 ^C before the install: nothing installed" 0 $(count '*--install*' "$(<$LOG)")

  for mode in die exit130 ignore; do
    ptykey update $'\003' MODE_brew=$mode
    has "T14 ^C $mode: rc 130" "RC=130" "$out"
    has "T14 ^C $mode: interrupted step in summary" "INTERRUPTED  Homebrew" "$out"
    has "T14 ^C $mode: message" "Error: interrupted, the remaining steps did not run" "$out"
    lacks "T14 ^C $mode: rest of the line aborted" $'\nAFTER-ON-SAME-LINE' "$out"
    lacks "T14 ^C $mode: later steps not run" "mas upgrade" "$(<$LOG)"
  done
  ptykey "update 2>&1 | tee -i $WORK/teelog >/dev/null" $'\003' MODE_brew=die
  has "T14 ^C piped: summary still written" "INTERRUPTED  Homebrew" "$(<$WORK/teelog)"
  lacks "T14 ^C piped: later steps not run" "mas upgrade" "$(<$LOG)"
  ptykey "update | tee $WORK/teelog2 >/dev/null" $'\003' MODE_brew=die
  has "T14 ^C piped to plain tee: error on the terminal" "Error: interrupted" "$out"
  ptykey update $'\003' MODE_brew_upgrade=die
  has "T14 ^C in brew upgrade: rc 130" "RC=130" "$out"
  has "T14 ^C in brew upgrade: interrupted" "INTERRUPTED  Homebrew" "$out"
  ptykey update $'\003' PLATFORM=linux MODE_apt_get_update=exit130
  has "T14 ^C in apt-get update: rc 130" "RC=130" "$out"
  has "T14 ^C in apt-get update: interrupted" "INTERRUPTED  APT packages" "$out"
  lacks "T14 ^C in apt-get update: no upgrade after" "full-upgrade" "$(<$LOG)"
  ptykey update $'\003' MODE_mas=die
  OUT=$out
  eq  "T14 ^C later step: earlier rows kept" "OK Homebrew" "$(row OK Homebrew)"
  eq  "T14 ^C later step: interrupted row" "INTERRUPTED App Store apps" "$(row INTERRUPTED 'App Store apps')"

  ptykey update $'\032'${KEY_GAP}$'fg\n' MODE_brew_update=ignore
  has "T14 ^Z: suspended" "suspended" "$out"
  has "T14 ^Z then fg: run completes" "RC=0" "$out"
  OUT=$out
  eq  "T14 ^Z then fg: step OK" "OK Homebrew" "$(row OK Homebrew)"
  lacks "T14 ^Z then fg: nothing failed" "FAILED" "$out"
  has "T14 ^Z then fg: later steps run" "setup.sh --update" "$(<$LOG)"
fi

print -r -- "---"
print -r -- "$PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
