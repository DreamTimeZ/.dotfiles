if zdotfiles_is_macos; then
  # poweroff exists natively on Linux but not macOS
  poweroff() { sudo shutdown -h "${@:-now}"; }

  # Keep the Mac awake until a weekday, date or time (awake --help)
  # The loop reads the clock because `caffeinate -t` pauses while the Mac sleeps:
  # a lid closed for a night would push the end back by that night. sleep pauses
  # too, so poll is how late a hold can end after the Mac wakes.
  # awake-hold marks our own holds, so that `caffeinate -t` in other scripts survives.
  # It is enough to end the shell: the caffeinate that runs it exits with it.
  # -v+1d instead of +86400 s, which can skip a 23-hour day or stay within a
  # 25-hour one (DST change).
  # caffeinate gets no stdout, else `awake | cat` blocks until the hold ends.
  awake() {
    emulate -L zsh
    local usage='Usage: awake [-d] [WEEKDAY|YYYY-MM-DD] [HH:MM]
       awake off'
    local -a display help
    zparseopts -D -E -- d=display h=help -help=help
    if (( $#help )); then
      print -r -- "$usage

Keep the Mac awake until then. A new hold replaces the earlier one.

  WEEKDAY     sun or sunday. Today's weekday means today if the time is
              still ahead, otherwise next week. No day: the next HH:MM
  HH:MM       08:00 if left out
  -d          Also keep the display on
  off         End the hold
  -h, --help  Show this help

Examples:
  awake            until the next 08:00
  awake sun 18:00  until Sunday 18:00
  awake -d 18:00   until the next 18:00, display on

The Mac can still sleep when the lid is closed or the battery is low."
      return 0
    fi
    local ours='^/bin/sh -c .* awake-hold [0-9]+$'
    if [[ "$*" == off ]]; then
      pkill -f "$ours"
      case $? in
        0) print 'Hold ended' ;;
        1) print 'No hold to end' ;;
        *) return 1 ;;
      esac
      return 0
    fi

    local arg at= day=
    for arg; do
      if [[ -z $at && $arg == ([01][0-9]|2[0-3]|[0-9]):[0-5][0-9] ]]; then
        at=$arg
      elif [[ -z $day && ${(L)arg} == (sun|mon|tue|wed|thu|fri|sat|sunday|monday|tuesday|wednesday|thursday|friday|saturday) ]]; then
        day=${(L)arg}
      # date turns 2027-02-30 into 2 March instead of refusing it
      elif [[ -z $day && $arg == ????-??-?? && $(date -j -f %F "$arg" +%F 2>/dev/null) == "$arg" ]]; then
        day=$arg
      else
        print -ru2 -- "awake: unexpected argument '$arg' (see awake --help)
$usage"
        return 1
      fi
    done
    at=${at:-08:00}

    local now end
    now=$(date +%s)
    if [[ $day == *-* ]]; then
      end=$(date -j -f '%F %H:%M:%S' "$day $at:00" +%s)
    else
      local -a to=(${day:+-v+$day} -v${at%:*}H -v${at#*:}M -v0S)
      end=$(date -r $now $to +%s)
      (( end <= now )) && end=$(date -r $now -v+1d $to +%s)
    fi
    local year= until_text
    [[ $(date -r $end +%Y) == $(date -r $now +%Y) ]] || year=' %Y'
    until_text=$(date -r $end "+%a %-d %b$year %H:%M")
    if (( end <= now )); then
      print -u2 "awake: $until_text is in the past"
      return 1
    fi

    local flags=-is
    (( $#display )) && flags=-dis
    pkill -f "$ours"
    if (( $? > 1 )); then
      print -u2 'awake: could not check for an earlier hold, so no new one was started'
      return 1
    fi
    caffeinate $flags /bin/sh -c 'poll=30; while left=$(($1 - $(date +%s))); [ "$left" -gt 0 ]; do sleep $((left < poll ? left : poll)); done' \
      awake-hold $end </dev/null >/dev/null 2>&1 &!
    print "Awake until $until_text${display:+, display on}"
  }
fi

_update_usage() {
  cat <<'EOF'
Usage: update [-y] [-r]

Upgrade the system and developer tools, in this order:

  macOS   check for macOS updates, Homebrew, App Store apps (mas), mise
          tools (global config), Rust toolchain (rustup), cargo packages
          (cargo-update), sheldon plugins, agent skills, then install
          the macOS updates
  Linux   APT packages (full-upgrade), Flatpak apps, then Homebrew and
          the developer tools as on macOS

A step whose tool is not installed is left out. A missing softwareupdate,
a missing or non-executable setup.sh, a missing sudo where apt-get exists,
and a missing cargo-update where cargo exists show as SKIPPED instead.
sudo asks for your password once: on macOS after the check for macOS
updates, on Linux with apt-get at the start. Until then update hides your
typing, unless it ran in the background, and drops what you typed early.
If sudo fails, no step runs.
On Apple silicon with macOS updates to install, update asks for the
password itself and also passes it to softwareupdate, which needs the
password of a volume owner to install them. Without a terminal to ask on,
they install without it, which can fail after the download. A Homebrew
cask that runs an installer may ask again.

  -y, --yes       Run unattended: apt, flatpak, mise and sheldon get their
                  yes flag, and macOS updates install without asking
  -r, --restart   macOS: let softwareupdate restart the Mac when an update
                  needs it. It quits all apps right after installing, so
                  the summary may not appear
  -h, --help      Show this help

Without -y, update asks after the check whether to install the macOS
updates, and skips them when stdin is not a terminal. apt and flatpak ask
before they change anything. Homebrew upgrades without asking.

Tool output streams as it runs. A summary closes the run with every step
marked OK, FAILED, SKIPPED or INTERRUPTED, and the duration of each that
ran. Ctrl-C stops the run and still prints the summary of the steps so
far. To keep it in a piped log, pipe through tee -i, which survives
Ctrl-C. Ctrl-Z suspends the whole run, and fg resumes it.

Returns 0 when no step failed, 1 when one did or sudo failed, 2 on bad
usage, 130 when interrupted.
EOF
}

_update_use_color() {
  [[ -t $1 && -z ${NO_COLOR-} && ${TERM-} != dumb ]]
}

_update_header() {
  (( printed++ )) && print
  print -r -- "${out[blue]}==>${out[reset]} ${out[bold]}$1${out[reset]}"
}

_update_error() {
  print -ru2 -- "${err[red]}Error:${err[reset]} $1"
}

_update_try_help() {
  print -ru2 -- "Try 'update --help' for more information."
}

_update_duration() {
  local -ri minute=60
  if (( $1 < minute )); then
    REPLY="${1}s"
  else
    printf -v REPLY '%dm%02ds' $(( $1 / minute )) $(( $1 % minute ))
  fi
}

_update_record() {
  step_labels+=("$1")
  step_states+=("$2")
  step_secs+=("$3")
  step_notes+=("${4-}")
}

_update_run() {
  local label=$1 note=
  shift
  _update_header "$label"
  current_label=$label
  current_start=$SECONDS
  "$@"
  local rc=$?
  current_label=
  if (( rc )); then
    [[ -n $note ]] || note="exit $rc"
    _update_error "$label failed: $note"
    _update_record "$label" FAILED $(( SECONDS - current_start )) "$note"
  else
    _update_record "$label" OK $(( SECONDS - current_start )) "$note"
  fi
}

_update_tool() {
  if whence -p -- "$2" >/dev/null; then
    _update_run "$1" "${@:3}"
  fi
}

# zselect sleeps without a child process, so killing the loop leaves nothing
# behind, and the redirections keep the loop from holding a pipe on update's
# output open. no_bg_nice: where setpriority is denied, as in the Claude Code
# sandbox, renicing the job prints an error that the job's own redirections
# do not catch.
_update_sudo_keepalive() {
  setopt local_options no_bg_nice
  zmodload zsh/zselect || return
  {
    while zselect -t $2; kill -0 $1; do
      sudo -n -v
    done
  } </dev/null >/dev/null 2>&1 &!
  keepalive_pid=$!
}

# hw.optional.arm64 is 1 under Rosetta as well, unlike uname -m
_update_apple_silicon() {
  [[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]]
}

# No answer from ps counts as the foreground: a background run stopped by stty
# (SIGTTOU) does less harm than a visible password. ps cannot tell a script's
# background job from its foreground, but the job's stdin is /dev/null, so a
# script that redirects stdin itself gets no hiding either.
_update_owns_terminal() {
  local job_state
  [[ -o interactive || -t 0 ]] || return 1
  ps -o stat= -p $sysparams[pid] 2>/dev/null | read -r job_state
  [[ -z $job_state || $job_state == *+* ]]
}

# Fails without a terminal and in the background. /dev/tty, because sudo asks
# there even if stdin is redirected. Read through a pipe for the reason given
# at _update_macos_check. In `update | less`, less has to set up the terminal
# first: it puts back what it found, and _update_show_typing does the same.
# Only for a pager in the foreground: in `update | tee`, the wait would show
# early typing, also while a suspended less waits for its fg.
_update_hide_typing() {
  local -r pager_start_secs=0.2
  local job_state program
  _update_owns_terminal || return 1
  if [[ -z $tty_state ]]; then
    [[ -t 1 ]] || ps -o stat= -o comm= -t $TTY | while IFS=' ' read -r job_state program; do
      [[ $job_state == *+* && ${program:t} == (less|more) ]] || continue
      pager=1
      sleep $pager_start_secs
    done
    stty -g </dev/tty | read -r tty_state
  fi
  [[ -n $tty_state ]] && stty $tty_state -echo $key_mode </dev/tty
} 2>/dev/null

# For a prompt: in the background, stty stops the run (SIGTTOU) until fg.
# Without the prompt, macOS updates would install without the owner password.
# Repeated, because on macOS a mere bg ends stty (EINTR), but not forever:
# where no shell is left to continue the run, stty fails without stopping it.
_update_take_terminal() {
  local -ri max_stops=10
  repeat $max_stops; do
    _update_hide_typing && return 0
    stty echo
  done 2>/dev/null </dev/tty
  return 1
}

# A waiting key means that someone may still be typing, so the rest is dropped
# too, up to a pause. $1 = 1 waits for the pause even if no key is waiting.
# No pause beside a pager: it reads the keyboard as well, and if it takes the
# key that ended the wait, read -t hangs until the next one.
_update_drop_typing() {
  local -ri pause_secs=$(( pager ? 0 : 1 ))
  local -i wait_secs=$(( ${1-0} ? pause_secs : 0 ))
  local key
  [[ -n $tty_state ]] && _update_owns_terminal || return 1
  while read -s -t $wait_secs -k 1 key; do wait_secs=$pause_secs; done </dev/tty
  return 0
}

# Drops first: if sudo had no need to ask, a password typed out of habit would
# show up here or at the next shell prompt and run as a command. sudo is then
# done before the first key, hence the 1.
_update_show_typing() {
  _update_drop_typing 1 && stty $tty_state </dev/tty
  tty_state=
}

# Without --user and --stdinpass, sudo softwareupdate has no owner password
# to pass on, and preparing the update fails with "Password rejected (3)"
# (macOS 27.2.1, 2026-12-15, macOS 27.3 with Command Line Tools, no
# --restart). Earlier macOS-only --restart runs got through without one,
# so without a terminal the run keeps that path. The password stays in
# memory (this subshell and the keepalive's fork) and reaches sudo and
# softwareupdate through a pipe, never argv or a file (a zsh here-string is
# a temp file). emulate -L zsh keeps the caller's xtrace, which would print
# it.
_update_read_password() {
  setopt local_options no_xtrace
  [[ -t 0 ]] || return 1
  # Not `read -s` instead: Homebrew's zsh 5.9.3 leaves the echo on with it,
  # /bin/zsh 5.9 does not (2026-12-29)
  _update_take_terminal || return 1
  { print -nr -- "Password for $USERNAME (sudo and macOS updates): " >/dev/tty } 2>/dev/null || return 1
  IFS= read -r owner_password
  print >/dev/tty
  owner_auth=1
}

# Homebrew resets the sudo timestamp the first time it needs sudo itself (pkg
# casks), so that step can still prompt. sudo -k first makes sudo check the
# typed password even with a cached timestamp, so a typo fails now and not
# at the install. Not -k on the -v call: with it, sudo caches nothing and
# the install asks again (man sudo).
_update_sudo() {
  setopt local_options no_xtrace
  local -ri keepalive_centiseconds=6000
  local -i rc
  # Also after the [y/N]: Homebrew's zsh 5.9.3 leaves line editing off after
  # read -q, and Backspace would become part of the password (2026-12-30)
  _update_hide_typing
  # sudo drops it itself only since 1.9.17
  _update_drop_typing
  if (( macos_install )) && _update_apple_silicon && _update_read_password; then
    sudo -k
    print -r -- "$owner_password" | sudo -S -p '' -v
    rc=$?
  else
    sudo -v
    rc=$?
  fi
  _update_show_typing
  if (( rc )); then
    _update_error "sudo authentication failed, no step ran"
    return 1
  fi
  # $$ is the calling shell, which outlives the run's subshell
  _update_sudo_keepalive $sysparams[pid] $keepalive_centiseconds
  return 0
}

_update_confirm() {
  local answer
  [[ -t 0 ]] || return 2
  _update_take_terminal || return 2
  _update_drop_typing
  { print -nr -- "$1 [y/N] " >/dev/tty } 2>/dev/null || return 2
  # For TRAPCONT: without it, the answer needs Enter after ^Z and fg
  key_mode=(-icanon min 1)
  read -q answer
  key_mode=()
  print -r -- $answer >/dev/tty
  # Without the pause, the rest of a typed "yes" goes to the password prompt
  _update_drop_typing 1
  [[ $answer == y ]]
}

# The exit status of a softwareupdate listing with updates is unknown, so labels
# win over it. The listing is read through a pipe: Ctrl-C during a command
# substitution makes update return 2, not 130 (zsh 5.9 and 5.9.2).
_update_macos_check() {
  if ! whence -p softwareupdate >/dev/null; then
    macos_state=SKIPPED macos_note="softwareupdate not installed"
    return
  fi
  local list
  local -a lines labels
  _update_header "Checking for macOS updates"
  current_label="macOS updates"
  current_start=$SECONDS
  softwareupdate --list 2>&1 | IFS= read -rd '' list
  local -i rc=$pipestatus[1]
  macos_secs=$(( SECONDS - current_start ))
  lines=(${(f)list})
  labels=(${(M)lines:#*[*-]' Label: '*})
  if (( ! $#labels )); then
    current_label=
    if (( rc )); then
      print -ru2 -- "${list%$'\n'}"
      macos_state=FAILED macos_note="listing failed, exit $rc"
      _update_error "macOS updates failed: $macos_note"
    else
      macos_state=OK macos_note="none available"
      print -r -- "No macOS updates available."
    fi
    return
  fi
  print -rl -- ${(M)lines:#*(Label|Title): *}
  [[ $list == *'Action: restart'* ]] && macos_restart=1
  if (( $#o_yes )); then
    macos_install=1
  else
    _update_confirm "Install $#labels macOS update(s) at the end of the run?"
    case $? in
      (0) macos_install=1 ;;
      (1) macos_state=SKIPPED macos_note="declined" ;;
      (*) macos_state=SKIPPED macos_note="no terminal to confirm, run update -y" ;;
    esac
  fi
  current_label=
}

_update_macos_install() {
  setopt local_options no_xtrace
  local -a args=(--install --all --no-scan --agree-to-license)
  (( $#o_restart )) && args+=(--restart)
  if (( owner_auth )); then
    print -r -- "$owner_password" | sudo softwareupdate $args --user $USERNAME --stdinpass || return
  else
    sudo softwareupdate $args || return
  fi
  (( macos_restart && ! $#o_restart )) && note="restart required"
  return 0
}

_update_macos() {
  if (( macos_install )); then
    _update_run "macOS updates" _update_macos_install
  else
    _update_macos_result
  fi
}

_update_macos_result() {
  (( ${step_labels[(Ie)macOS updates]} )) && return
  if (( macos_install )); then
    _update_record "macOS updates" SKIPPED "" "interrupted before the install"
  elif [[ $macos_state == SKIPPED ]]; then
    _update_record "macOS updates" SKIPPED "" "$macos_note"
  elif [[ -n $macos_state ]]; then
    _update_record "macOS updates" $macos_state $macos_secs "$macos_note"
  fi
}

# A refresh failure fails the step but must not hold back the upgrades from
# the sources that did refresh. The refresh status is read on its own line:
# after `cmd || rc=$?`, Ctrl-C during cmd makes update return 1, not 130
# (zsh 5.9 and 5.9.2).
_update_apt() {
  # Another apt client (Pop!_Shop, automatic updates) can hold the dpkg lock.
  # The timeout does not cover the lists lock of apt-get update.
  local -ri lock_timeout_seconds=300
  sudo apt-get update -qq --error-on=any
  local -i refresh_rc=$?
  sudo apt-get full-upgrade ${o_yes:+-y} -o "DPkg::Lock::Timeout=$lock_timeout_seconds" || return
  (( refresh_rc )) && note="package list refresh failed, see the apt output"
  return refresh_rc
}

_update_flatpak() {
  flatpak update ${o_yes:+-y}
}

# Same refresh pattern as _update_apt. --yes: brew's own prompt reads Ctrl-C
# as a key and exits 1, so Ctrl-C there could not stop the run, and n would
# count as a failure.
_update_brew() {
  brew update
  local -i refresh_rc=$?
  brew upgrade --yes || return
  (( refresh_rc )) && note="brew update failed, see the brew output"
  return refresh_rc
}

_update_mise() {
  mise upgrade --global ${o_yes:+--yes}
}

_update_sheldon() {
  sheldon ${o_yes:+--non-interactive} lock --update
}

_update_summary() {
  local -A color=(OK green FAILED red SKIPPED yellow INTERRUPTED red)
  local -i i n=$#step_labels width=0 state_width=0 duration_width=0
  local -a durations
  local line
  for (( i = 1; i <= n; i++ )); do
    REPLY=
    [[ -n $step_secs[i] ]] && _update_duration $step_secs[i]
    durations[i]=$REPLY
    (( $#step_labels[i] > width )) && width=$#step_labels[i]
    (( $#step_states[i] > state_width )) && state_width=$#step_states[i]
    (( $#REPLY > duration_width )) && duration_width=$#REPLY
  done
  _update_duration $1
  printed=0
  print
  _update_header "Summary: $REPLY"
  for (( i = 1; i <= n; i++ )); do
    line="  ${out[$color[$step_states[i]]]}${(r:state_width:)step_states[i]}${out[reset]}"
    line+="  ${(r:width:)step_labels[i]}  ${(l:duration_width:)durations[i]}"
    [[ -n $step_notes[i] ]] && line+="  $step_notes[i]"
    print -r -- "$line"
  done
}

# Upgrade the system and developer tools (update --help)
update() {
  emulate -L zsh
  local -ri exit_usage=2 interrupted=130

  local -A sgr=(blue $'\e[1;34m' green $'\e[1;32m' yellow $'\e[1;33m' red $'\e[1;31m' bold $'\e[1m' reset $'\e[0m')
  local -A out err
  _update_use_color 1 && out=("${(@kv)sgr}")
  _update_use_color 2 && err=("${(@kv)sgr}")

  local -a o_help o_yes o_restart
  zparseopts -D -E -- \
    h=o_help    -help=o_help \
    y=o_yes     -yes=o_yes \
    r=o_restart -restart=o_restart
  local -i end_of_options=0
  [[ ${1-} == -- ]] && { shift; end_of_options=1 }
  if (( $# )); then
    if [[ $1 == -?* ]] && (( ! end_of_options )); then
      _update_error "unknown option: $1"
    else
      _update_error "unknown argument: $1"
    fi
    _update_try_help
    return exit_usage
  fi
  if (( $#o_help )); then
    _update_usage
    return 0
  fi
  local -i macos=0
  zdotfiles_is_macos && macos=1
  if (( $#o_restart && ! macos )); then
    _update_error "--restart applies to macOS updates only"
    _update_try_help
    return exit_usage
  fi

  zmodload zsh/system || return
  # One job: ^Z suspends the whole run and fg resumes it. Run in this shell,
  # ^Z would stop only the running tool, and the run would go on without it.
  ( _update_main )
  local -i rc=$?
  # Under job control the Ctrl-C reached only the subshell's process group.
  # Raising it in this shell as well aborts the rest of the command line.
  (( rc == interrupted )) && kill -INT $sysparams[pid]
  # Killed by another signal, the run leaves the echo off, at [y/N] also line
  # editing, and only an interactive zsh repairs that itself. Not after a mere
  # failure: the terminal may belong to a pager by then. SIGHUP looks like one
  # (status 1).
  (( rc > interrupted )) && _update_owns_terminal && stty echo icanon 2>/dev/null </dev/tty
  return rc
}

_update_main() {
  local -a step_labels step_states step_secs step_notes
  local -i printed=0 current_start=0 started=$SECONDS keepalive_pid=0
  local -i macos_install=0 macos_restart=0 owner_auth=0 pager=0
  local -a key_mode
  local current_label= macos_state= macos_secs= macos_note= owner_password= tty_state= REPLY
  local setup=${ZDOTFILES_DIR:-$HOME/.dotfiles}/setup.sh

  # The subshell has no job control (emulate -L zsh leaves POSIX_JOBS off), so
  # every step runs in its process group, and Ctrl-C reaches the subshell as
  # well, also when the tool traps SIGINT and exits normally (brew exits 130).
  # The trap's non-zero status (128 + signal) then aborts the run like an
  # interrupt.
  TRAPINT() {
    local -ri signal_status_base=128
    return $(( signal_status_base + $1 ))
  }
  # fg gives the run a terminal with the echo on. During the check, stdin is
  # its pipe here.
  TRAPCONT() { [[ -z $tty_state ]] || _update_hide_typing </dev/tty }

  {
    if (( macos )); then
      _update_hide_typing
      # The check needs no root, and its answer decides who asks for the
      # password
      _update_macos_check
      _update_sudo || return
    else
      if whence -p apt-get >/dev/null; then
        if whence -p sudo >/dev/null; then
          _update_sudo || return
          _update_run "APT packages" _update_apt
        else
          _update_record "APT packages" SKIPPED "" "sudo not installed"
        fi
      fi
      _update_tool "Flatpak apps" flatpak _update_flatpak
    fi

    # mas, mise and sheldon come from brew, and cargo packages build with the
    # toolchain that brew or rustup has just updated
    _update_tool "Homebrew" brew _update_brew
    (( macos )) && _update_tool "App Store apps" mas mas upgrade
    _update_tool "mise tools" mise _update_mise
    _update_tool "Rust toolchain" rustup rustup update
    if whence -p cargo-install-update >/dev/null; then
      _update_run "cargo packages" cargo install-update -a
    elif whence -p cargo >/dev/null; then
      _update_record "cargo packages" SKIPPED "" "cargo-install-update not installed"
    fi
    _update_tool "sheldon plugins" sheldon _update_sheldon

    if [[ -x $setup ]]; then
      _update_run "agent skills" "$setup" --update
    elif [[ -e $setup ]]; then
      _update_record "agent skills" SKIPPED "" "setup.sh not executable"
    else
      _update_record "agent skills" SKIPPED "" "setup.sh not found"
    fi

    (( macos )) && _update_macos
  } always {
    # A second Ctrl-C would end this block before the summary
    trap '' INT
    [[ -n $tty_state ]] && _update_owns_terminal && stty $tty_state </dev/tty
    # Else TRAPCONT would hide typing again
    tty_state=
    (( keepalive_pid )) && kill $keepalive_pid 2>/dev/null
    # Left set, so the subshell ends with the interrupt status (130).
    # The message goes first and to stderr: in `update | tee log`, tee dies on
    # Ctrl-C and the next write to stdout ends the run (SIGPIPE).
    if (( TRY_BLOCK_INTERRUPT )); then
      [[ -n $current_label ]] && _update_record "$current_label" INTERRUPTED $(( SECONDS - current_start ))
      (( macos )) && _update_macos_result
      print -u2
      _update_error "interrupted, the remaining steps did not run"
    fi
    (( $#step_labels )) && _update_summary $(( SECONDS - started ))
  }

  (( ${step_states[(I)FAILED]} )) && return 1
  return 0
}
