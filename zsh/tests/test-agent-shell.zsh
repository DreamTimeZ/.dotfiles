#!/usr/bin/env zsh
# What Claude Code and Codex get from .zshrc, and what a real terminal keeps.
set -uo pipefail

DIR=${0:A:h}
ZSHRC=${ZSHRC:-$DIR/../.zshrc}
CONFIG=${CONFIG:-$DIR/../config}
export ZDOTFILES_CONFIG_DIR=${CONFIG:A} ZDOTFILES_MODULES_DIR=${CONFIG:A}/modules
PASS=0
FAIL=0
SKIP=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tagent.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

ok() { (( ++PASS )); print -r -- "PASS  $1" }
no() { (( ++FAIL )); print -r -- "FAIL  $1 ($2)" }
skip() { (( ++SKIP )); print -r -- "SKIP  $1 ($2)" }
eq() { [[ $2 == "$3" ]] && ok "$1" || no "$1" "expected [$2] got [$3]" }

# Own ZDOTDIR, so no completion dump lands in the repo
print -r -- "source ${(q)ZSHRC:A}" >| $WORK/.zshrc

FILES=$WORK/files
mkdir -p $FILES/sub
touch $FILES/.hidden $FILES/keep.png $FILES/sub/deep.log

# The profile's own output goes to stderr, only the probe reaches the result.
CHECK=$WORK/check.zsh
cat >| $CHECK <<'EOF'
print -r -- "aliases=${#aliases}"
eval "t() { print -r -- helper; }; ls() { print -r -- helper; }; head() { print -r -- helper; }
print -r -- \"helpers=\$(t)\$(ls)\$(head)\""
set -- --include=*.nothere watch?v=nothere KEEP* **.log
print -r -- "patterns=$*"
print -r -- "histfile=${HISTFILE-none} comments=$options[interactivecomments]"

# Claude Code turns this off after loading the profile
setopt NO_BARE_GLOB_QUAL
print -r -- "lh=$(lh | awk '{ print $NF }')"
# A pattern with a qualifier, `*(.)`, `*.x(om[1])` or `a?(f644)`, and N after anything, `"$dir"(ND)`,
# but not `opts=(NAME)` or `print(NF)`. Rare forms such as `*(Y1)` are not seen.
qualifier='[^[:space:]$(=]\((#q)?[-./@^D]*N[-./@^D]*([^[:alpha:][:space:]()|][^[:space:]()|]*|[oO][nLamcd][^[:space:]()|]*)?\)|[]*?][^[:space:]()]*\((#q)?(([-./@=%^*NDU]|[fPe][^[:alpha:][:space:]]|\[-?[0-9]|[oO][nLlamcdN]|[amc][smhdwM]?[-+]?[0-9]|L[kmgtp]?[-+]?[0-9]|[ugl][-+:0-9])[^[:space:]()|]*|[rwxstRWXAIEFG]+)\)'
dependent=()
for name in ${(ok)functions}; do
  [[ $functions_source[$name] == $ZDOTFILES_CONFIG_DIR/* && $functions[$name] != *'emulate -L'* ]] || continue
  [[ $functions[$name] =~ $qualifier ]] && dependent+=$name
done
print -r -- "need emulate -L zsh=$dependent"
EOF
expected='aliases=0
helpers=helperhelperhelper
patterns=--include=*.nothere watch?v=nothere KEEP* **.log
histfile=none comments=on
lh=.hidden
need emulate -L zsh='

eq 'no tty, non-interactive' "$expected" \
  "$(cd $FILES && ZDOTDIR=$WORK zsh -fc 'source $ZDOTDIR/.zshrc >&2; source $1' - $CHECK 2>/dev/null </dev/null)"
eq 'no tty, interactive' "$expected" \
  "$(cd $FILES && ZDOTDIR=$WORK zsh -ic "print -r -- START; source $CHECK" 2>/dev/null </dev/null | awk 'seen; /^START$/ { seen = 1 }')"
eq 'reloaded by hand with the options Claude Code sets' 'dirty: function' \
  "$(ZDOTDIR=$WORK zsh -fc 'setopt NO_BARE_GLOB_QUAL; source $ZDOTDIR/.zshrc >&2; whence -w dirty' 2>/dev/null </dev/null)"
own=(ERR_EXIT PIPE_FAIL NO_UNSET XTRACE NO_CLOBBER EXTENDED_GLOB)
kept=()
for option in $own; do
  ZDOTDIR=$WORK zsh -fc 'setopt KSH_OPTION_PRINT $1; source $ZDOTDIR/.zshrc; [[ -o $1 ]]' - $option >/dev/null 2>&1 </dev/null && kept+=$option
done
eq 'a script that sources the profile keeps its own options' "$own" "$kept"

gnu=$(( $+commands[gcat] && $+commands[ghead] && $+commands[gmktemp] ))
if (( gnu )); then
  gnu() {
    ZDOTDIR=$WORK zsh -fc 'source $ZDOTDIR/.zshrc >&2
      for tool in cat head mktemp; do $tool --version 2>&1 </dev/null | command grep -c "GNU coreutils"; done' 2>/dev/null </dev/null
  }
  eq 'GNU tools under Claude Code' $'1\n1\n1' "$(CLAUDECODE=1 gnu)"
  eq 'system tools when PATH lacks the GNU ones' 'ok' \
    "$(CLAUDECODE=1 ZDOTDIR=$WORK zsh -fc 'source $ZDOTDIR/.zshrc >&2; PATH=/usr/bin:/bin; print ok | cat | head -n 1' 2>/dev/null </dev/null)"
  eq 'system tools otherwise' "$(for tool in cat head mktemp; do
    command $tool --version 2>&1 </dev/null | command grep -c 'GNU coreutils'; done)" "$(unset CLAUDECODE; gnu)"
else
  skip 'GNU tools' 'coreutils with the g prefix not installed'
fi

# Stands in for Powerlevel10k's instant prompt, which skips itself under `zsh -c`
mkdir $WORK/cache
print -r -- 'exec 0</dev/null' >| "$WORK/cache/p10k-instant-prompt-${(%):-%n}.zsh"
print -r -- 'print -r -- "RESULT sudo=${+aliases[sudo]} nullglob=$options[nullglob] caseglob=$options[caseglob] history=${+HISTFILE} gnu=${+functions[cat]}."' >| $WORK/tty.zsh
# exec: a plain child would run this script's EXIT trap and delete $WORK. So would one that is closed
# before its exec, hence no probe terminal first.
terminal() { # $1: name, $2: expected, $3: zsh arguments, $4: CLAUDECODE
  local out= line
  if ! zmodload zsh/zpty 2>/dev/null || ! zpty term "CLAUDECODE=${4-} XDG_CACHE_HOME=$WORK/cache ZDOTDIR=$WORK exec zsh $3" 2>/dev/null; then
    skip "$1" 'no pseudo-terminal'
    return
  fi
  while zpty -r term line; do out+=$line; done
  zpty -d term
  out=${out##*RESULT }
  eq "$1" "$2" "${out%%.*}"
}
terminal 'a real terminal keeps its aliases and options' 'sudo=1 nullglob=on caseglob=off history=1 gnu=0' "-ic 'source $WORK/tty.zsh'"
terminal 'a real terminal opened by Claude Code also gets the GNU tools' 'sudo=1 nullglob=on caseglob=off history=1 gnu='$gnu "-ic 'source $WORK/tty.zsh'" 1
terminal 'non-interactive in a real terminal' 'sudo=0 nullglob=off caseglob=on history=0 gnu='$gnu "-fc 'source $WORK/.zshrc; source $WORK/tty.zsh'"

print -r -- '---'
print -r -- "$PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
