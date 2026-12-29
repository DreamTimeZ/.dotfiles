#!/usr/bin/env zsh
# dirty and fgf on throwaway repos, plus the other places that handle text from
# outside (serve's request log, the terminal title, yt2note, ytt, cfab) under
# prompt_subst, and lan-scan on a stub network.
set -uo pipefail

DIR=${0:A:h}
CONFIG=${CONFIG:-$DIR/../config}
MODULE=${MODULE:-$CONFIG/modules/functions/20-git.zsh}
SERVE=${SERVE:-$CONFIG/modules/functions/50-webserver.zsh}
TITLE=${TITLE:-$DIR/../sheldon/terminal-title.zsh}
KNOWLEDGE=${KNOWLEDGE:-$CONFIG/modules/functions/75-knowledge.zsh}
PASS=0
FAIL=0
SKIP=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tdirty.XXXXXX") || exit 1
WORK=${WORK:A}
trap 'rm -rf "$WORK"' EXIT

ok()   { (( ++PASS )); print -r -- "PASS  $1" }
no()   { (( ++FAIL )); print -r -- "FAIL  $1 ($2)" }
skip() { (( ++SKIP )); print -r -- "SKIP  $1 ($2)" }

eq()    { [[ $2 == "$3" ]] && ok "$1" || no "$1" "expected [$2] got [$3]" }
has()   { [[ $3 == *"$2"* ]] && ok "$1" || no "$1" "[$2] not in [$3]" }
lacks() { [[ $3 != *"$2"* ]] && ok "$1" || no "$1" "[$2] found in [$3]" }

export GIT_CONFIG_GLOBAL=$WORK/gitconfig GIT_CONFIG_NOSYSTEM=1
export HOME=$WORK/home ZDOTFILES_LOG_LEVEL=1
mkdir -p $HOME $WORK/remotes
git config --file $GIT_CONFIG_GLOBAL user.name test
git config --file $GIT_CONFIG_GLOBAL user.email test@example.invalid
git config --file $GIT_CONFIG_GLOBAL init.defaultBranch main
git config --file $GIT_CONFIG_GLOBAL commit.gpgsign false

mkrepo() { git init -q "$1"; git -C "$1" commit -q --allow-empty -m init }
publish() {
  local bare=$WORK/remotes/$2.git
  git init -q --bare $bare
  git -C "$1" remote add origin $bare
  git -C "$1" push -qu origin main
  git -C "$1" remote set-head origin main
}
commit_file() {
  print -r -- "$3" >| "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -qm "$4"
}

# Own shell per call, prompt_subst on as Powerlevel10k leaves it. The cwd is a hit
# dir: code that runs by mistake leaves a file there. no_hits empties it, so one
# failure does not fail the next check.
HITS=$WORK/hits
mkdir $HITS
no_hits() { eq "$1" '' "$(ls $HITS)"; rm -rf $HITS; mkdir $HITS }
RUNNER=$WORK/run.zsh
print -r -- 'setopt prompt_subst
source "$1/helpers.zsh"; source "$2"; shift 2
"$@"' >| $RUNNER
run() { (cd $HITS && zsh -f $RUNNER $CONFIG $MODULE "$@" 2>&1) }

r=$WORK/names/r; mkrepo $r; publish $r names
touch "$r/\$(touch FILE).txt" "$r/100%Fdone.txt" "$r/Übung.txt"
git -C $r commit -q --allow-empty -m 'use 50% for $(touch COMMIT)'
out=$(run dirty $WORK/names)
no_hits 'no code from file names or commit messages runs'
has 'file name with $(...) is literal' '$(touch FILE).txt' "$out"
has 'file name with % is literal' '100%Fdone.txt' "$out"
has 'file name with an umlaut is literal' 'untracked: Übung.txt' "$out"
has 'commit message is literal' 'use 50% for $(touch COMMIT)' "$out"
lacks 'no color codes outside a terminal' $'\e' "$out"

r=$WORK/folder/'$(touch FOLDER)%n'; mkrepo $r; publish $r folder
touch $r/f{1..21}; git -C $r switch -qc '$(touch${IFS}BRANCH)'; git -C $r commit -q --allow-empty -m work
out=$(run dirty $WORK/folder)
no_hits 'no code from a folder or branch name runs'
has 'folder name is literal' 'folder/$(touch FOLDER)%n' "$out"

# A copied .git brings its config and hooks along, unlike a clone. A harness may
# set core.fsmonitor through GIT_CONFIG_COUNT, which would hide the first case.
r=$WORK/hostile/r; mkrepo $r; publish $r hostile; commit_file $r f one f
print -r -- "#!/bin/sh
touch $HITS/\${0##*/}" >| $WORK/program; chmod +x $WORK/program
for name in fsmonitor gpg; do cp $WORK/program $WORK/$name; done
cp $WORK/program $r/.git/hooks/post-index-change
cp $WORK/program $r/.git/hooks/reference-transaction
signed=$(git -C $r cat-file commit HEAD | awk '!body && !NF { print "gpgsig -----BEGIN PGP SIGNATURE-----\n \n x\n -----END PGP SIGNATURE-----"; body = 1 } { print }' | git -C $r hash-object -t commit -w --stdin)
git -C $WORK/remotes/hostile.git branch extra main
git -C $r -c core.hooksPath=/dev/null update-ref HEAD $signed
git -C $r config core.fsmonitor $WORK/fsmonitor
git -C $r config gpg.program $WORK/gpg
git -C $r config log.showSignature true
git -C $r config color.ui always
touch -t 203001010000 $r/f; touch $r/new; rm -rf $HITS; mkdir $HITS
out=$(GIT_CONFIG_COUNT=0 run dirty -f $WORK/hostile)
no_hits 'no hook, fsmonitor or gpg program of a repo runs'
has 'color.ui=always keeps the labels' 'untracked: new' "$out"
has 'log.showSignature keeps the commits' '[1 unpushed]' "$out"

r=$WORK/filter/r; mkrepo $r; git -C $r config filter.strip.clean 'sed s/output//'
git -C $r config filter.strip.required true; print '*.nb filter=strip' >| $r/.gitattributes
print 'cell output' >| $r/a.nb; git -C $r add .; git -C $r commit -qm nb; touch -t 203001010000 $r/a.nb
eq 'unchanged file with a clean filter is not modified' 'All repos clean' "$(run dirty $WORK/filter | head -1)"

r=$WORK/control/r; n=$'tab\t-\t1\e[31m'; mkrepo $r/$n; touch $r/$n/wip
out=$(run dirty $WORK/control)
has 'control characters in a folder name: repo is listed' 'tab?-?1?[31m' "$out"
has 'control characters in a folder name: file is listed' 'untracked: wip' "$out"

# U+009B starts an escape sequence like ESC [ does
r=$WORK/c1/r; mkrepo $r; publish $r c1
touch $r/$'n\u009b31m'; git -C $r commit -q --allow-empty -m $'c\u009b31m'
out=$(run dirty $WORK/c1)
has 'C1 control character in a file name' 'untracked: n?31m' "$out"
has 'C1 control character in a commit message' 'c?31m' "$out"

r=$WORK/latin/r; mkrepo $r
blob=$(print x | git -C $r hash-object -w --stdin)
git -C $r update-index --add --cacheinfo 100644,$blob,$'a\xfcb.txt'; git -C $r commit -qm latin; touch $r/wip
has 'file name that is not UTF-8 hides no other file' 'untracked: wip' "$(run dirty $WORK/latin)"

# cherry needs files this clone left out, the upload-pack program would deliver them
s=$WORK/partial/src; mkrepo $s; git -C $s config uploadpack.allowFilter true
for i in 1 2 3; do commit_file $s f $i c$i; done
git clone -q --filter=blob:none file://$s $WORK/partial/r; r=$WORK/partial/r
git -C $r switch -qc topic HEAD~1; commit_file $r f topic topic
for i in 4 5; do commit_file $s f $i c$i; done
git -C $r fetch -q; git -C $r config remote.origin.uploadpack $WORK/program
rm -rf $HITS; mkdir $HITS
has 'partial clone: commit is listed' '(topic) topic' "$(git -C $r switch -q main; run dirty $r)"
no_hits 'partial clone: a scan without -f contacts no remote'

p=$WORK/paths; long=$(printf 'd%.0s' {1..120})
for r in "$p/it's" "$p/a b" "$p/$long/$long/deep" "$p/zz"; do mkrepo $r; touch $r/wip; done
out=$(run dirty $p)
eq 'quote, space and long paths hide no repo' 4 "$(print -r -- "$out" | grep -c 'untracked: wip')"
first=$out
for i in {1..5}; do [[ "$(run dirty $p)" == "$first" ]] || { first=; break }; done
[[ -n $first ]] && ok 'order is stable' || no 'order is stable' 'output changed between runs'

mkrepo $WORK/broken/outer; mkrepo $WORK/broken/outer/inner
print garbage >| $WORK/broken/outer/inner/.git/HEAD
out=$(run dirty $WORK/broken/outer/inner)
has 'broken repo is named' "broken/outer/inner [git status failed]" "$out"
lacks 'broken repo is not clean' 'All repos clean' "$out"

r=$WORK/badref/r; mkrepo $r; publish $r badref; touch $r/wip
printf '%040d\n' 1 >| $r/.git/refs/heads/broken
out=$(run dirty $WORK/badref)
has 'repo with a broken branch is named' 'badref/r [git log failed]' "$out"
has 'repo with a broken branch: file' 'untracked: wip' "$out"
lacks 'repo with a broken branch is not pushed' 'No unpushed' "$(run dirty -p $WORK/badref)"

mkrepo $WORK/shut/ok; mkrepo $WORK/shut/no/r; chmod 000 $WORK/shut/no
if [[ -r $WORK/shut/no ]]; then
  skip 'unreadable folder' 'running as root'
else
  out=$(run dirty $WORK/shut)
  has 'unreadable folder is named' 'shut/no' "$out"
  has 'unreadable folder is marked' '[not scanned]' "$out"
  lacks 'unreadable folder is not clean' 'All repos clean' "$out"
fi
chmod 755 $WORK/shut/no

r=$WORK/conflict/r; mkrepo $r; git -C $r switch -qc x; commit_file $r both one x
git -C $r switch -q main; commit_file $r both two y; git -C $r merge x >/dev/null 2>&1
has 'both-added conflict is not shown as added' '  AA both' "$(run dirty $WORK/conflict)"

r=$WORK/many/r; mkrepo $r; touch $r/f{1..20}
lacks '20 files: no remainder' 'more' "$(run dirty $WORK/many)"
touch $r/f21
has '21 files: remainder shown' '... and 1 more' "$(run dirty $WORK/many)"

r=$WORK/branches/r; mkrepo $r; publish $r branches
eq 'published repo is clean' 'All repos clean' "$(run dirty $WORK/branches | head -1)"
git -C $r switch -qc side; git -C $r commit -q --allow-empty -m 'side work'
git -C $r switch -q main; git -C $r commit -q --allow-empty -m 'main work'
out=$(run dirty -p $WORK/branches)
has 'other branch without upstream is named' '(side) side work' "$out"
has 'checked-out branch has no label' 'main work' "$out"
lacks 'checked-out branch has no label (2)' '(main)' "$out"
has 'count covers both branches' '[2 unpushed]' "$out"

git -C $r switch -q --orphan fresh
has 'branch without a commit hides no other branch' '(side) side work' "$(run dirty -p $WORK/branches)"

r=$WORK/long/r; mkrepo $r; publish $r long
for i in {1..21}; do git -C $r commit -q --allow-empty -m "c$i"; done
out=$(run dirty -p $WORK/long)
has '21 commits: count' '[21 unpushed]' "$out"
has '21 commits: remainder shown' '... and 1 more' "$out"
eq '21 commits: newest 20 listed' 20 "$(print -r -- "$out" | grep -c ' c[0-9]')"

r=$WORK/detached/r; mkrepo $r; publish $r detached
git -C $r switch -q --detach; git -C $r commit -q --allow-empty -m 'loose work'
has 'detached HEAD counts' 'loose work' "$(run dirty $WORK/detached)"

r=$WORK/merged/r; mkrepo $r; publish $r merged
git -C $r switch -qc topic; commit_file $r a.txt one 'topic commit'
git -C $r switch -q main; commit_file $r b.txt two 'other commit'
git -C $r cherry-pick topic >/dev/null; git -C $r push -q
eq 'patch already in the default branch is left out' 'All repos clean' "$(run dirty $WORK/merged | head -1)"

# Long git cherry output of several branches at once must not get mixed up. With 300
# commits per branch instead of 800 this passed on code that mixes it up.
r=$WORK/parallel/r; git init -q $r
awk 'function commit(ref, from, path) {
    printf "commit refs/heads/%s\nmark :%d\ncommitter t <t@example.invalid> %d +0000\ndata 1\nc\n", ref, ++n, 1800000000 + n
    if (from) printf "from :%d\n", from
    printf "M 100644 inline %s\ndata 1\nx\n", path; return n
  }
  BEGIN {
    root = commit("main", 0, "root"); p = root
    for (i = 1; i <= 800; i++) p = commit("main", p, "f" i)
    for (b = 1; b <= 16; b++) { p = commit("b" b, root, "own" b); for (i = 1; i <= 800; i++) p = commit("b" b, p, "f" i) }
  }' | git -C $r fast-import --quiet
git -C $r reset -q --hard main; publish $r parallel
has 'merged patches of many branches are all left out' '[16 unpushed]' "$(run dirty -p $WORK/parallel)"

# Nor may the results of several repos. The pause stands for a line too long for a pipe
# to take in one piece: real long lists only get mixed up in some of the runs.
eq 'lines of parallel workers stay whole' '11 22 33 44' \
  "$(print -rN -- 1 2 3 4 | run _dirty_parallel 1 'printf "$1"; sleep 0.2; echo "$1"' | paste -sd ' ' -)"
out=$(TMPDIR=$WORK/none run dirty $WORK/names); rc=$?
eq 'no temp folder is an error, not a clean result' '1 0' "$rc $(grep -c 'scanned\|clean' <<< "$out")"

mkrepo $WORK/local/r
eq 'repo without remote has nothing to push' 'No unpushed commits' "$(run dirty -p $WORK/local | head -1)"

note='may be pushed: this clone does not fetch the branch'
r=$WORK/hub/r; mkrepo $r; publish $r hub
git clone -q --single-branch $WORK/remotes/hub.git $WORK/single/r; r=$WORK/single/r
git -C $r commit -q --allow-empty -m 'main work'
lacks 'single-branch clone: its own branch is certain' "$note" "$(run dirty $WORK/single)"
git -C $r switch -qc topic origin/main; git -C $r commit -q --allow-empty -m 'pushed work'; git -C $r push -q origin topic
has 'single-branch clone: other branch is marked, checked out' "1 of 2 $note" "$(run dirty $WORK/single)"
git -C $r switch -q main
has 'single-branch clone: other branch is marked, not checked out' "1 of 2 $note" "$(run dirty $WORK/single)"
git -C $r remote add fork $WORK/remotes/folder.git
has 'single-branch clone: a second, complete remote changes nothing' "1 of 2 $note" "$(run dirty $WORK/single)"
git -C $r remote remove fork; git -C $r remote set-branches origin '*'
lacks 'clone that fetches every branch: no mark' "$note" "$(run dirty $WORK/single)"
for kind in bare mirror; do
  mkdir $WORK/$kind-clone; git clone -q --$kind $WORK/remotes/hub.git $WORK/$kind-clone/r.git
  git -C $WORK/$kind-clone/r.git worktree add -q $WORK/$kind-clone/wt main
  has "$kind clone: all commits are marked" "2 of 2 $note" "$(run dirty $WORK/$kind-clone)"
done

r=$WORK/trees/main; mkrepo $r; publish $r trees
git -C $r worktree add -q $WORK/trees/.cache/wt -b wt
touch $WORK/trees/.cache/wt/wip; git -C $WORK/trees/.cache/wt commit -q --allow-empty -m 'wt work'
out=$(run dirty $WORK/trees)
has 'worktree below an excluded folder is listed' 'trees/.cache/wt' "$out"
eq 'its branch commit is listed once' 1 "$(print -r -- "$out" | grep -c 'wt work')"
has 'worktrees do not count as repos' '(1 repos scanned)' "$out"
out=$(run dirty $WORK/trees/.cache)
has 'folder holding only linked worktrees: file' 'untracked: wip' "$out"
has 'folder holding only linked worktrees: commit' 'wt work' "$out"
has 'scan from inside a linked worktree' 'untracked: wip' "$(run dirty $WORK/trees/.cache/wt)"

mkdir -p $WORK/bare/p; git clone -q --bare $WORK/names/r $WORK/bare/p/.bare; print 'gitdir: ./.bare' >| $WORK/bare/p/.git
git -C $WORK/bare/p worktree add -q $WORK/bare/p/main main; touch $WORK/bare/p/main/wip
out=$(run dirty $WORK/bare)
has 'bare repo with worktrees: file' 'untracked: wip' "$out"
lacks 'bare repo with worktrees: no error' 'Unreadable' "$out"

git -C $WORK/bare/p worktree add -q $WORK/bare/p/.claude/worktrees/side -b side; touch $WORK/bare/p/.claude/worktrees/side/hidden
has 'bare repo: worktree below an excluded folder is listed' 'untracked: hidden' "$(run dirty $WORK/bare)"
git -C $WORK/bare/p worktree add -q $WORK/outside -b outside; git -C $WORK/bare/p worktree remove $WORK/bare/p/main --force
touch $WORK/outside/away
has 'bare repo: worktree outside PATH is listed' 'untracked: away' "$(run dirty $WORK/bare)"

p2=$WORK/baredir/p; git clone -q --bare $WORK/names/r $p2/.git
git -C $p2 config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'; git -C $p2 fetch -q
git -C $p2 worktree add -q $p2/main main; touch $p2/main/wip
git -C $p2/main commit -q --allow-empty -m 'bare work'
out=$(run dirty $WORK/baredir)
has 'bare .git folder with worktrees: file' 'untracked: wip' "$out"
has 'bare .git folder with worktrees: commit' 'bare work' "$out"
lacks 'bare .git folder with worktrees: no error' 'Unreadable' "$out"

r=$WORK/super/r; mkrepo $r; mkrepo $WORK/sub
git -C $r -c protocol.file.allow=always submodule --quiet add $WORK/sub sub; git -C $r commit -qm sub
eq 'submodule is no repo of its own' '(1 repos scanned)' "$(run dirty $WORK/super | tail -1)"
r2=$WORK/below/worktrees/r; mkrepo $r2
git -C $r2 -c protocol.file.allow=always submodule --quiet add $WORK/sub sub; git -C $r2 commit -qm sub
eq 'submodule below a folder named worktrees is no repo of its own' '(1 repos scanned)' "$(run dirty $WORK/below | tail -1)"
# A scan that rewrites an index holds its lock, and a commit made meanwhile fails.
# The old time stamps are what makes a plain git status rewrite both.
commit_file $r/sub f one f; git -C $r commit -qam sub; commit_file $r f one f
indexes=($r/.git/index $r/.git/modules/sub/index)
touch -t 202001010000 $r/f $r/sub/f; before=$(cksum $indexes)
run dirty $WORK/super >/dev/null
eq 'the index of a repo and its submodule stay as they are' "$before" "$(cksum $indexes)"
touch $r/sub/wip
has 'scan from inside a submodule' 'untracked: wip' "$(run dirty $r/sub)"

r=$WORK/behind/r; mkrepo $r; publish $r behind
git clone -q $WORK/remotes/behind.git $WORK/other
git -C $WORK/other commit -q --allow-empty -m theirs; git -C $WORK/other push -q
has '-u: behind' '[1 behind]' "$(run dirty -u $WORK/behind)"
r=$WORK/left/r; mkrepo $r; publish $r left; git -C $r switch -qc left-behind; git -C $r push -qu origin left-behind
eq '-u: branch named left-behind is up to date' 'All repos up to date' "$(run dirty -u $WORK/left | head -1)"
git -C $r commit -q --allow-empty -m mine
eq '-u: branch named left-behind is ahead' 'All repos up to date' "$(run dirty -u $WORK/left | head -1)"
git clone -q -b left-behind $WORK/remotes/left.git $WORK/other-left
git -C $WORK/other-left commit -q --allow-empty -m theirs; git -C $WORK/other-left push -q
has '-u: branch named left-behind is behind' '[1 behind]' "$(run dirty -u $WORK/left)"
r=$WORK/gone/r; mkrepo $r; publish $r gone; git -C $r remote set-url origin $WORK/none.git
for flag in -u -fp -f; do
  out=$(run dirty $flag $WORK/gone)
  has "$flag: failed fetch is named" 'gone/r [failed]' "$out"
  lacks "$flag: failed fetch is not reported as fine" 'All repos' "$out"
  lacks "$flag: failed fetch is not reported as pushed" 'No unpushed' "$out"
done

has 'removed flag is rejected' 'Unknown option: -va' "$(run dirty -va)"
eq 'nothing found' 'No git repositories found' "$(run dirty $HITS)"
mkrepo $HOME/a/b/c/deep; touch $HOME/a/b/c/deep/wip
has 'default is home at any depth' 'a/b/c/deep' "$(run dirty)"
eq '-d limits the depth' 'No git repositories found' "$(run dirty -d 3)"
leaks() {
  # zsh itself sets the MATCH group on every =~
  local -a before after
  before=(${(k)parameters} ${(k)functions} MATCH MBEGIN MEND)
  dirty $WORK/branches >/dev/null
  after=(${(k)parameters} ${(k)functions})
  print -r -- "leaked: ${(@)after:|before}"
}
print -r -- "WORK=$WORK; $(functions leaks)" >| $WORK/leaks.zsh
eq 'no variables or functions left behind' 'leaked: ' \
  "$(zsh -fc "source $CONFIG/helpers.zsh; source $MODULE; source $WORK/leaks.zsh; leaks")"

NOFD=$WORK/nofd; mkdir $NOFD
for tool in git sh sed sort head tr grep xargs find zsh awk cut mktemp rm; do ln -s ${commands[$tool]} $NOFD/$tool; done
mkrepo $HOME/node_modules/skipped; mkrepo $WORK/.cache/inside
for args in "$WORK/names" "$p" "-d 5 $HOME" "$HOME" "$WORK/trees" "$WORK/.cache"; do
  eq "find matches fd: ${args//$WORK/}" "$(run dirty ${=args})" "$(PATH=$NOFD run dirty ${=args})"
done

# Without BARE_GLOB_QUAL, which Claude Code turns off, *(N) is no qualifier: the scan fails,
# or with NULL_GLOB on every repo looks clean
eq 'dirty: same result with the options Claude Code sets' "$(run dirty $WORK/names)" \
  "$(cd $HITS && zsh -f -o NO_BARE_GLOB_QUAL -o NO_NOMATCH $RUNNER $CONFIG $MODULE dirty $WORK/names 2>&1)"

# The lost answer itself is a race in macOS that a throwaway repo does not trigger
if [[ $OSTYPE == darwin* ]] && (( $+commands[fd] )); then
  mkdir $WORK/fdlog
  print -r -- "#!/bin/sh
echo \"\$*\" >> $WORK/fdlog/args
exec ${commands[fd]} \"\$@\"" >| $WORK/fdlog/fd
  chmod +x $WORK/fdlog/fd
  PATH=$WORK/fdlog:$PATH run dirty $WORK/names >/dev/null
  has 'macOS: fd scans with one thread' '--threads 1 ' "$(<$WORK/fdlog/args)"
else
  skip 'macOS: fd scans with one thread' 'not macOS or no fd'
fi

r=$WORK/open/r; mkrepo $r; touch "$r/a b.txt" "$r/Übung.txt" "$r/it's.txt"; git -C $r add .
mkdir $WORK/stub
print -r -- '#!/bin/sh
cat' >| $WORK/stub/fzf
print -r -- '#!/bin/sh
printf "[%s]" "$@"' >| $WORK/stub/ed
chmod +x $WORK/stub/*
eq 'fgf opens names with spaces, quotes and umlauts' "[./a b.txt][./it's.txt][./Übung.txt]" \
  "$(cd $r && PATH=$WORK/stub:$PATH EDITOR=ed zsh -fc "source $CONFIG/helpers.zsh; source $MODULE; fgf" 2>&1)"

mkdir $WORK/notes
for name in a b; do print -r -- $'---\nfileClass: Lecture\n---' >| $WORK/notes/$name.md; done
print -r -- $'---\nfileClass: $(touch NOTE)\n---' >| $WORK/notes/c.md
awk '/^    _yt2note_detect_fileclass\(\) \{/ { on = 1 } on { print } on && /^    \}/ { exit }' $KNOWLEDGE >| $WORK/fileclass.zsh
eq 'yt2note: most frequent fileClass wins' 'Lecture' "$(MODULE=$WORK/fileclass.zsh run _yt2note_detect_fileclass $WORK/notes)"
no_hits 'yt2note: no code from a note runs'

print -r -- $'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<v Speaker 1>Q&amp;A: a &lt; b &gt; c, &amp;lt; stays</v>' >| $WORK/captions.vtt
awk '/^    _yt2note_fetch_transcript\(\) \{/ { on = 1 } on { print } on && /^    \}/ { exit }' $KNOWLEDGE >| $WORK/transcript.zsh
print -r -- "_yt2note_download_vtt() { print -r -- $WORK/captions.vtt }" >> $WORK/transcript.zsh
eq 'yt2note: caption text is unescaped' 'Q&A: a < b > c, &lt; stays' \
  "$(MODULE=$WORK/transcript.zsh run _yt2note_fetch_transcript url 0)"
eq 'yt2note: timestamped caption text is unescaped' '[00:00:01] Q&A: a < b > c, &lt; stays' \
  "$(MODULE=$WORK/transcript.zsh run _yt2note_fetch_transcript url 1)"

print -r -- $'WEBVTT\nKind: captions\n\nNOTE by the uploader\nof this video\n\n1\n00:01.000 --> 00:02.000\nSafe?\nNo.\n
2\n00:02.000 --> 00:03.000\nCheap?\n\n3\n00:03.000 --> 00:04.000\nNo.\nWe meet at\n10:30 in the hall.\n
00:04.000 --> 00:05.000\nNOTE that it costs\n500' >| $WORK/captions.vtt
eq 'yt2note: uploader captions keep repeated answers, times, numbers and NOTE' \
  'Safe? No. Cheap? No. We meet at 10:30 in the hall. NOTE that it costs 500' \
  "$(MODULE=$WORK/transcript.zsh run _yt2note_fetch_transcript url 0)"
print -r -- $'WEBVTT\n\n00:00:01.000 --> 00:00:02.000 align:start\n \nhello<00:00:01.500><c> you</c>\n
00:00:02.000 --> 00:00:02.010 align:start\nhello you\n \n\n00:00:02.010 --> 00:00:04.000 align:start\nhello you\nout<c> there</c>' >| $WORK/captions.vtt
eq 'yt2note: lines that auto captions repeat are dropped' $'[00:00:01] hello you\n[00:00:02] out there' \
  "$(MODULE=$WORK/transcript.zsh run _yt2note_fetch_transcript url 1)"

mkdir $WORK/yt $WORK/vault $WORK/vault/{d,e}
touch $WORK/vault/d/{a,b}.md $WORK/vault/e/c.md
print -r -- '#!/bin/sh
[ -z "${YT_PID-}" ] || kill -INT "$YT_PID"
case " $* " in
  *" -j "*) printf "%s\n" "$YT_JSON"; exit ;;
  *"%(title)s"*)
    case " $* " in *" --no-playlist "*) ;; *) echo "first of the list" ;; esac
    printf "%s\n" "$YT_TITLE" "$YT_CHANNEL" 1:00; exit ;;
esac
wanted= dir= langs=
while [ $# -gt 0 ]; do
  case $1 in --write-subs) wanted="$wanted manual" ;; --write-auto-subs) wanted="$wanted auto" ;;
    -o) dir=${2%/*} ;; --sub-langs) langs=$2 ;; esac
  shift
done
case "$wanted," in *" ${YT_SUBS%%:*}"*) ;; *) exit 0 ;; esac
case ",$langs," in *",${YT_SUBS#*:},"*) printf "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n%s\n" "$YT_TEXT" >"$dir/id.vtt" ;; esac' >| $WORK/yt/yt-dlp
print -r -- '#!/bin/sh
input=$(cat)
[ "$AI_TEXT" != INPUT ] || AI_TEXT=$input
case " $* " in *" --tools  --strict-mcp-config "*) printf "%s\n" "$AI_TEXT" ;; *) echo "has tools" ;; esac
exit ${AI_EXIT:-0}' >| $WORK/yt/claude
print -r -- prompt >| $WORK/yt/prompt
chmod +x $WORK/yt/*
# $1: zsh code, run after 75-knowledge.zsh is loaded
yt() {
  (cd $HITS && PATH=$WORK/yt:$PATH OBSIDIAN_VAULT=$WORK/vault YT_TITLE=${YT_TITLE-Title} YT_CHANNEL=${YT_CHANNEL-Channel} \
    YT_TEXT=${YT_TEXT-text} YT_SUBS=${YT_SUBS-auto:en} YT_JSON=${YT_JSON-'{"automatic_captions":{"en":[]}}'} \
    YT2NOTE_PROMPT=$WORK/yt/prompt AI_TEXT=${AI_TEXT-} \
    zsh -fc "source $CONFIG/helpers.zsh; ${YT_BEFORE-}; source $KNOWLEDGE; $1" 2>&1 </dev/null)
}
url=https://www.youtube.com/watch
if (( $+commands[jq] )); then
  out=$(YT_CHANNEL='<% channel %>' YT_TITLE='$= title' YT_TEXT='&lt;%* text %&gt; `$= inline` &lt;CODE&gt;&#36;=' yt "yt2note -rn -d d '$url?<%url%>'")
  has 'yt2note: the note has the text' '* text %>' "$out"
  for code in '<%' '$=' '<CODE'; do lacks "yt2note: no $code from outside in a note" $code "$out"; done
  lacks 'yt2note: no dataviewjs block from captions in a note' dataviewjs "$(YT_TEXT='```dataviewjs' yt "yt2note -rn -d d $url")"

  summary=$'## Points\n\n- one  *two*\n    - R&D\n\n| a | b |\n|---|---|\n\n```js\nx && y\n```'
  out=$(AI_TEXT=$summary yt "yt2note -n --raw-title -d d $url")
  eq 'yt2note: a summary keeps its lines and spaces' $summary "${out#*$'# Title\n\n'}"
  for fence in '```' '~~~'; do
    lacks "yt2note: no dataviewjs spelled with an entity after $fence" 'dataview&#106;s' \
      "$(AI_TEXT="$fence dataview&#106;s"$'\ncode\n'$fence yt "yt2note -n --raw-title -d d $url")"
  done

  tick=$'\x60'
  out=$(YT_TITLE="Talk $tick\${{content}}" YT_CHANNEL='<{{content}}' YT_TEXT="= x() $tick %* y() %&gt;" yt "yt2note -rn -d d '$url?<{{content}}'")
  has 'yt2note: a placeholder in a title stays text' $'\n# Talk '$tick$'${{content}}\n' "$out"
  for code in '<%' '<=' '$='; do lacks "yt2note: no $code joined from two fields" $code "$out"; done
  has 'yt2note: fills the template whatever regex option the shell has' $'\n# Title\n' \
    "$(YT_BEFORE='setopt bash_rematch' yt "yt2note -rn -d d $url")"
  YT_TITLE='$= dataviewjs' yt "yt2note -r -d e $url" >/dev/null
  eq 'yt2note: heading and file name are the same' '# $ = dataviewjs' "$(command grep '^# ' "$WORK/vault/e/\$ = dataviewjs.md")"
  rm $WORK/vault/e/*dataview*
  for block in dataview base tasks; do
    lacks "yt2note: no $block query from outside in a note" "$tick$tick$tick$block" \
      "$(AI_TEXT="$tick$tick$tick$block"$'\nx\n'$tick$tick$tick yt "yt2note -n --raw-title -d d $url")"
  done
  out=$(YT_CHANNEL='AC\x24= "D' yt "yt2note -rn -d d '$url?\x24='")
  has 'yt2note: a backslash in a channel name stays one' 'channel: "AC\\x24= \"D"' "$out"
  has 'yt2note: and in the address' 'source: "'$url'?\\x24="' "$out"
  for text in 'a[href$=".pdf"] is $=x$' 'Energy: $=mc^2$ or ($=x$)' "Use $tick$tick${tick}a && b$tick$tick$tick based on it" $'```base64\nx\n```'; do
    has "yt2note: harmless text stays: ${text%%$'\n'*}" "$text" "$(YT_BEFORE= AI_TEXT=$text yt "yt2note -n --raw-title -d d $url")"
  done
  for marker in '' '> ' '- [x]' '[^note]:' '> [!note]-'; do
    lacks "yt2note: no indented \$= after [$marker]" '$=' "$(AI_TEXT="$marker     \$=x()" yt "yt2note -n --raw-title -d d $url")"
    lacks "yt2note: no query block after [$marker]" dataview \
      "$(AI_TEXT="$marker $tick$tick${tick}dataviewjs"$'\nLIST\n'$tick$tick$tick yt "yt2note -n --raw-title -d d $url")"
  done
  lacks 'yt2note: no indented $= after any other text' '$=' "$(AI_TEXT='Term:     $=x()' yt "yt2note -n --raw-title -d d $url")"
  out=$(AI_TEXT='Not logged in' AI_EXIT=1 yt "yt2note -n --raw-title -d d $url")
  has 'yt2note: the transcript when claude fails' $'# Title\n\ntext' "$out"
  lacks 'yt2note: an error of claude is no summary' 'Not logged in' "$out"
  eq 'ytc: an error of claude is a failure' $'Not logged in\n1' "$(AI_TEXT='Not logged in' AI_EXIT=1 yt "ytc $url; print \$?")"
  has 'yt2note: the video of a playlist link, not the first of its list' $'\n# Title\n' "$(yt "yt2note -rn -d d '$url?v=x&list=y'")"
  eq 'ytc: the video of a playlist link, not the first of its list' $'Title\nChannel\n1:00\n\ntext' "$(AI_TEXT=INPUT yt "ytc '$url?v=x&list=y'")"
  has 'yt2note: a playlist is no video' 'not a YouTube video URL' "$(yt "yt2note -rn -d d 'https://www.youtube.com/playlist?list=y'")"
  has 'yt2note: a tag with an umlaut' $'  - youtube\n  - gesprächsführung\n  - ki\n' \
    "$(AI_TEXT=$'text\n\n#Gesprächsführung #ki' yt "yt2note -n --raw-title -d d $url")"
  lacks 'yt2note: a title sends no control codes to the terminal' $'\e]52' \
    "$(YT_TITLE='\e]52;c;eA==\a' AI_TEXT=text yt "ZDOTFILES_LOG_LEVEL=2; yt2note -n --raw-title -d d $url")"
  has 'yt2note: a name that links can reach' $'\n# C Sharp in 10 minutes [2026] shorts\n' "$(YT_TITLE='C# in 10 minutes [2026] #shorts' yt "yt2note -rn -d d $url")"
  out=$(YT_TITLE=${(l:100::語:)${:-}} yt "yt2note -rn -d d $url" | command grep '^# ')
  eq 'yt2note: a file name Linux accepts' '80 240' "${#out#\# } $(print -rn -- ${out#\# } | wc -c | tr -d ' ')"
  mkdir $WORK/int
  for call in 'yt2note -rn -d d' 'ytt -r'; do
    eq "$call: an interrupt also ends a loop around it" '' "$(YT_BEFORE='export YT_PID=$$' yt "TMPDIR=$WORK/int; for i in 1 2; do $call $url 2>/dev/null; print next; done")"
  done
  YT_SUBS= YT_JSON='{}' yt "zmodload zsh/system; _yt2note_asr_vtt() { touch \$2/id.opus; kill -INT \$sysparams[ppid] }; TMPDIR=$WORK/int; ytt $url" >/dev/null
  eq 'yt2note, ytt: an interrupt leaves no temp files' '' "$(ls $WORK/int)"
  eq 'ytt: entities in captions' 'a [ __ ] b & c' "$(YT_TEXT='a [&nbsp;__&nbsp;] b&lrm; &amp; c' yt "ytt $url")"
  eq 'yt2note: no progress line is left when there is no temp folder' '' \
    "$(yt "_yt2note_timer_start() { print timer }; TMPDIR=$WORK/none; yt2note -rn -d d $url 2>/dev/null")"

  print -r -- mine >| $WORK/vault/d/Title.md
  yt "yt2note -r -d d $url" >/dev/null
  eq 'yt2note: a note stays when nobody can answer' mine "$(<$WORK/vault/d/Title.md)"

  YT_TITLE='???' yt "yt2note -r -d e $url" >/dev/null
  YT_TITLE='.NET 9' yt "yt2note -r -d e $url" >/dev/null
  eq 'yt2note: no hidden notes' $'NET 9.md\nUntitled.md\nc.md' "$(LC_ALL=C ls -A $WORK/vault/e)"

  eq 'ytt: captions made by the uploader only' text "$(YT_SUBS=manual:en YT_JSON='{"subtitles":{"en":[]}}' yt "ytt $url")"
  out=$(YT_SUBS=manual:de YT_JSON='{"subtitles":{"de":[]}}' yt "ytt -l en $url")
  has 'ytt: other languages only are not a failed download' 'no transcript available' "$out"
  lacks 'ytt: other languages only are not blamed on cookies' cookies "$out"
  eq 'ytt: uploader captions in another language, video language unknown' text \
    "$(YT_SUBS=manual:zh YT_JSON='{"language":null,"subtitles":{"live_chat":[],"zh":[]}}' yt "ytt $url")"
  eq 'ytt: the exact language before a shorter one' text \
    "$(YT_SUBS=manual:zh-Hans YT_JSON='{"language":"zh-Hans","subtitles":{"zh-TW":[],"zh-Hans":[]}}' yt "ytt $url")"
  has 'ytt: not in another language when the video has one' 'no transcript available' \
    "$(YT_SUBS=manual:de YT_JSON='{"language":"fr","subtitles":{"de":[]}}' yt "ytt $url")"
  eq 'yt2note: a failure does not end the loop of its caller' $'1\n1' \
    "$(YT_SUBS= YT_JSON='{}' yt "for i in 1 2; do yt2note -r -d d $url 2>/dev/null; print \$?; done")"
  has 'yt2note: needs a YouTube address' 'not a YouTube video URL' "$(yt 'yt2note -rn https://youtubexcom/watch')"
  lacks 'yt2note: repeated option bundles print nothing' 'i=' "$(yt "yt2note -rn -rn -d d $url")"
  eq 'yt2note loads again when an alias has its name' 0 "$(YT_BEFORE='alias yt2note="noglob yt2note" ytt="noglob ytt" ytc="noglob ytc"' yt 'print $?')"
else
  skip 'yt2note on a stub video' 'no jq'
fi

mkdir -p $HOME/.config/fabric/patterns/p
print -r -- prompt >| $HOME/.config/fabric/patterns/p/system.md
eq 'cfab: claude has no tools for piped text' answer \
  "$(print text | PATH=$WORK/yt:$PATH AI_TEXT=answer zsh -fc "source $CONFIG/helpers.zsh; source $CONFIG/aliases.zsh; cfab p" 2>&1)"

mkdir $WORK/net
print -r -- '#!/bin/sh
for ip; do :; done
case $ip in *.7) [ -z "${SCAN_PID-}" ] || kill -INT "$SCAN_PID"; exit 0 ;; esac
exit 1' >| $WORK/net/ping
print -r -- '#!/bin/sh
[ "$1" != neigh ] || echo "192.0.2.7 dev en0 lladdr fe:ff:ff:00:00:01 REACHABLE"
case " $* " in *" addr show dev "*) printf "2: en0 inet %s/24\n" 192.0.2.5 198.51.100.9 ;; esac' >| $WORK/net/ip
chmod +x $WORK/net/*
lan() { PATH=$WORK/net:$PATH MODULE=$CONFIG/modules/functions/15-network.zsh run lan-scan "$@" }
has 'lan-scan: a three-part prefix is scanned as given' '192.0.2.7 ' "$(lan 192.0.2)"
has 'lan-scan: a full address loses its last part' '192.0.2.7 ' "$(lan 192.0.2.44)"
has 'lan-scan: a prefix needs dots' 'Could not determine' "$(lan 1x2x3)"
has 'lan-scan: a tag stays out of the vendor column' "fe:ff:ff:00:00:01 ${(l:36:)${:-}}[rand]" "$(lan 192.0.2)"
mkdir "$WORK/net/sp ace;touch SPACE"
has 'lan-scan: a temp folder with a space' '192.0.2.7 ' "$(TMPDIR="$WORK/net/sp ace;touch SPACE" lan 192.0.2)"
no_hits 'lan-scan: no code from the temp folder runs'
has 'lan-scan: the first of two addresses on Linux' '192.0.2.7 ' \
  "$(PATH=$WORK/net:$PATH zsh -fc "OSTYPE=linux-gnu; source $CONFIG/helpers.zsh; source $CONFIG/modules/functions/15-network.zsh; lan-scan -i en0" 2>&1)"
eq 'lan-scan: an interrupt ends the scan and a loop around it without a result' '' \
  "$(PATH=$WORK/net:$PATH zsh -fc "source $CONFIG/helpers.zsh; source $CONFIG/modules/functions/15-network.zsh
    export SCAN_PID=\$\$; for i in 1 2; do lan-scan 192.0.2; print next; done" 2>/dev/null)"

print -r -- '#!/bin/sh
printf "%s\n" "\"GET /\$(a=touch,REQUEST;IFS=,;\$=a) HTTP/1.1\" 200 -" "404 \$(a=touch,ERROR;IFS=,;\$=a)"' >| $WORK/stub/python3
chmod +x $WORK/stub/python3
out=$(PATH=$WORK/stub:$PATH MODULE=$SERVE run serve $WORK -m python)
no_hits 'serve: no code from a request runs'
has 'serve: request line is literal' 'GET /$(a=touch,REQUEST;IFS=,;$=a) HTTP/1.1' "$out"

evil=$WORK/title/'$(touch TITLE)'
mkdir -p $evil
print -r -- "setopt prompt_subst; source $TITLE; cd ${(q)evil}; _tt_precmd; print -r -- DONE" >| $WORK/title.zsh
# exec: a plain child would run this script's EXIT trap and delete $WORK. So does one that is closed
# before its exec (2 of 120 tries, 2026-12-28), hence no probe terminal first.
if zmodload zsh/zpty 2>/dev/null && zpty title "TERM=xterm exec zsh -f -i $WORK/title.zsh" 2>/dev/null; then
  out=; while zpty -r title line; do out+=$line; done
  zpty -d title
  if [[ $out == *DONE* ]]; then
    eq 'title: no code from a folder name runs' '' "$(ls $evil)"
    has 'title: folder name is literal' 'Project: $(touch TITLE)' "$out"
  else
    skip 'title' "shell did not finish: $out"
  fi
else
  skip 'title' 'no pseudo-terminal'
fi

print -r -- "$PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
