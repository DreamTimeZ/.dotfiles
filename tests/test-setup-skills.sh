#!/usr/bin/env bash
# setup.sh runs under the bash that runs this suite (run it with /bin/bash on
# macOS to cover bash 3.2).
set -uo pipefail

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SETUP=${SETUP:-"$DIR/../setup.sh"}
BASH_BIN=$BASH
# The fixture commits must not run hooks from the developer's own git config.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_CONFIG_COUNT
# Some checks read git's messages.
export LC_ALL=C
PASS=0
FAIL=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tskills.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

ok()     { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"; }
no()     { FAIL=$((FAIL + 1)); printf 'FAIL  %s (%s)\n' "$1" "$2"; }
eq()     { if [[ "$2" == "$3" ]]; then ok "$1"; else no "$1" "expected [$2] got [$3]"; fi; }
has()    { if [[ "$3" == *"$2"* ]]; then ok "$1"; else no "$1" "[$2] not in output: $3"; fi; }
lacks()  { if [[ "$3" != *"$2"* ]]; then ok "$1"; else no "$1" "[$2] in output: $3"; fi; }
absent() { if [[ ! -e "$2" && ! -L "$2" ]]; then ok "$1"; else no "$1" "$2 exists"; fi; }

commit_staged() {
    git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm "$2"
}
commit() { git -C "$1" add -A && commit_staged "$1" "$2"; }
skill() { mkdir -p "$1" && echo "$2" >"$1/SKILL.md"; }

new_case() {
    CASE=$WORK/$1
    HOME_DIR=$CASE/home
    MANY=$CASE/github/ann/many
    SOLO=$CASE/github/bob/solo.git
    CLAUDE=$HOME_DIR/.claude/skills
    AGENTS=$HOME_DIR/.agents/skills
    CLONES=$HOME_DIR/.agents/vendor/github.com
    CONF=$HOME_DIR/.dotfiles-private/shared/skills.conf
    mkdir -p "$CLAUDE" "${CONF%/*}"
    skill "$MANY/skills/code/one" "v1 one"
    skill "$MANY/skills/code/two" "v1 two"
    skill "$MANY/skills/code/unlisted" "v1 unlisted"
    skill "$SOLO" "v1 solo"
    git -C "$MANY" init -q -b main
    git -C "$SOLO" init -q -b main
    commit "$MANY" v1
    commit "$SOLO" v1
    printf '[url "file://%s/"]\n\tinsteadOf = https://github.com/\n\tinsteadOf = git@github.com:\n' \
        "$CASE/github" >"$CASE/gitconfig"
    conf 'ann/many one claude' 'ann/many two claude,agents' 'https://github.com/bob/solo.git solo agents'
}
conf() { printf '%s\n' '# comment' '' "$@" >"$CONF"; }

setup() {
    OUT=$(env HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
        GIT_CONFIG_GLOBAL="$CASE/gitconfig" GIT_CONFIG_NOSYSTEM=1 \
        "$BASH_BIN" "$SETUP" "$@" 2>&1 </dev/null)
    RC=$?
}
run() { setup --update "$@"; }
text() { cat "$1/SKILL.md" 2>/dev/null || echo "no skill at $1"; }
links() { find "$CLAUDE" "$AGENTS" -mindepth 1 -maxdepth 1 -type l 2>/dev/null | sed "s#$HOME_DIR/##" | sort | tr '\n' ' '; }

ALL='.agents/skills/solo .agents/skills/two .claude/skills/one .claude/skills/two '

new_case fresh
run
eq "fresh: exit code" 0 "$RC"
eq "fresh: exactly the listed links" "$ALL" "$(links)"
eq "fresh: skill in a folder" "v1 one" "$(text "$CLAUDE/one")"
eq "fresh: repo that is one skill" "v1 solo" "$(text "$AGENTS/solo")"
run
eq "second run: exit code" 0 "$RC"
has "second run: nothing to do" "2 current" "$OUT"

skill "$MANY/skills/code/one" "v2 one"
commit "$MANY" v2
run --dry-run
eq "dry run: old text stays" "v1 one" "$(text "$CLAUDE/one")"
run
eq "changed upstream: exit code" 0 "$RC"
eq "changed upstream: new text" "v2 one" "$(text "$CLAUDE/one")"

mkdir -p "$MANY/skills/other"
mv "$MANY/skills/code/one" "$MANY/skills/other/one"
commit "$MANY" moved
run
eq "moved upstream: exit code" 0 "$RC"
eq "moved upstream: link follows" "$CLONES/ann/many/skills/other/one" "$(readlink "$CLAUDE/one")"

rm -r "$MANY/skills/other/one" "$MANY/skills/code/two"
commit "$MANY" dropped
run
eq "dropped upstream: exit code" 1 "$RC"
has "dropped upstream: names both" "upstream: one two" "$OUT"
eq "dropped upstream: old version kept" "v2 one" "$(text "$CLAUDE/one")"
eq "dropped upstream: links kept" "$ALL" "$(links)"

new_case dropped-solo
conf 'bob/solo solo claude'
git clone -q "$MANY" "$CASE/own"
ln -s "$CASE/own" "$CLAUDE/own"
run
git -C "$SOLO" mv SKILL.md OLD.md
commit "$SOLO" dropped
echo own >"$MANY/new-file"
commit "$MANY" v2
run
eq "dropped repo that is one skill: exit code" 1 "$RC"
eq "dropped repo that is one skill: old version kept" "v1 solo" "$(text "$CLAUDE/solo")"
eq "own linked clone: updated" own "$(cat "$CASE/own/new-file" 2>/dev/null)"
echo mine >"$CASE/own/new-file"
rm "$CASE/own/skills/code/two/SKILL.md"
skill "$MANY/skills/code/one" "v3 one"
commit "$MANY" v3
run
has "own clone, local changes: skipped" "own: uncommitted local changes, skipping" "$OUT"
eq "own clone, local changes: not updated" "v1 one" "$(text "$CASE/own/skills/code/one")"
lacks "own clone, local changes: no advice to delete it" "files are missing" "$OUT"

new_case default-branch
run
git -C "$MANY" branch -m trunk
skill "$MANY/skills/code/one" "v2 one"
commit "$MANY" v2
run
eq "renamed upstream branch: updated" "v2 one" "$(text "$CLAUDE/one")"
git -C "$MANY" switch -q -c next
skill "$MANY/skills/code/one" "v3 one"
commit "$MANY" v3
run
eq "new default branch beside the old one: exit code" 0 "$RC"
eq "new default branch beside the old one: updated" "v3 one" "$(text "$CLAUDE/one")"
GIT_CONFIG_GLOBAL="$CASE/gitconfig" git -C "$CLONES/ann/many" fetch -q
git -C "$CLONES/ann/many" switch -q trunk
git -C "$MANY" switch -q trunk
skill "$MANY/skills/code/one" "trunk one"
commit "$MANY" trunk
git -C "$MANY" switch -q next
echo mine >"$CLONES/ann/many/skills/code/unlisted/SKILL.md"
run
eq "clone switched to another branch, other file changed: follows that one" "trunk one" "$(text "$CLAUDE/one")"
git clone -q "$MANY" "$CASE/own"
ln -s "$CASE/own" "$CLAUDE/own"
git -C "$MANY" branch -m last
run
eq "own clone, renamed upstream branch: exit code" 1 "$RC"
has "own clone, renamed upstream branch: says so" "own: fetch failed" "$OUT"

# Git calls some of these files changed or deleted in every fresh clone, on macOS most of them.
new_case awkward-repo
printf '*.bat text eol=crlf\n' >"$MANY/.gitattributes"
git -C "$MANY" add .gitattributes
blob=$(printf 'x\r\n' | git -C "$MANY" hash-object -w --stdin)
for path in run.bat A.md a.md Build build/x; do
    git -C "$MANY" update-index --add --cacheinfo "100644,$blob,$path"
done
commit_staged "$MANY" awkward
git -C "$MANY" tag main
git -C "$SOLO" tag main
git clone -q "$SOLO" "$CASE/own"
ln -s "$CASE/own" "$CLAUDE/own"
run
eq "awkward repo: exit code" 0 "$RC"
skill "$MANY/skills/code/one" "v2 one"
git -C "$MANY" add skills
commit_staged "$MANY" v2
skill "$SOLO" "v2 solo"
commit "$SOLO" v2
run
eq "awkward repo, changed upstream: exit code" 0 "$RC"
eq "awkward repo, changed upstream: updated" "v2 one" "$(text "$CLAUDE/one")"
eq "own clone, tag named like its branch: updated" "v2 solo" "$(text "$CLAUDE/own")"

new_case file-in-the-way
run
echo mine >"$CLONES/ann/many/skills/code/unlisted/SKILL.md"
skill "$MANY/skills/code/one" "v2 one"
commit "$MANY" v2
run
eq "other file changed in the clone: exit code" 0 "$RC"
eq "other file changed in the clone: updated" "v2 one" "$(text "$CLAUDE/one")"
eq "other file changed in the clone: kept" mine "$(text "$CLONES/ann/many/skills/code/unlisted")"
echo mine >"$CLONES/ann/many/new"
echo theirs >"$MANY/new"
commit "$MANY" new
run
eq "untracked file in the way: exit code" 1 "$RC"
has "untracked file in the way: says why" "untracked working tree files would be overwritten" "$OUT"
eq "untracked file in the way: kept" mine "$(cat "$CLONES/ann/many/new")"

new_case unwritable
run
skill "$MANY/skills/extra/one" "other one"
commit "$MANY" twice
chmod 555 "$AGENTS" "$CLAUDE"
conf 'bob/solo solo agents' 'ann/many code/one claude' 'ann/many two claude'
run
eq "unwritable skill folders, deleted line: exit code" 1 "$RC"
lacks "unwritable skill folders, deleted line: not reported as removed" "Removed link" "$OUT"
conf 'bob/solo solo agents' 'ann/many extra/one claude' 'ann/many two claude,agents' 'ann/many unlisted agents'
run
eq "unwritable skill folders: exit code" 1 "$RC"
lacks "unwritable skill folders: changed link not reported as done" "/.claude/skills/one -> " "$OUT"
lacks "unwritable skill folders: new link not reported as done" "/.agents/skills/unlisted -> " "$OUT"
setup --unlink
chmod 755 "$AGENTS" "$CLAUDE"
eq "unwritable skill folders, unlink: exit code" 1 "$RC"
absent "unwritable skill folders: no link inside the clone" "$CLONES/ann/many/skills/code/one/one"

new_case damaged-clone
run
touch "$CLONES/ann/many/.git/config.lock"
run
eq "config cannot be written: exit code" 1 "$RC"
has "config cannot be written: names the clone" "ann/many: cannot write .git/config" "$OUT"
rm "$CLONES/ann/many/.git/config.lock"
printf x >"$CLONES/ann/many/.git/index"
run
eq "damaged index: exit code" 1 "$RC"
has "damaged index: names the way out" "files are missing (delete ~/.agents/vendor/github.com/ann/many" "$OUT"

new_case deleted-folder
mkdir "$CASE/gone"
cd "$CASE/gone" || exit 1
rmdir "$CASE/gone"
run
lacks "started from a deleted folder: cloned" "Clone failed" "$OUT"
run
cd "$WORK" || exit 1
lacks "started from a deleted folder: clones not called broken" "no commit" "$OUT"

new_case broken-git
run
mkdir "$CASE/bin"
printf '#!/bin/sh\nexit 134\n' >"$CASE/bin/git"
chmod +x "$CASE/bin/git"
PATH="$CASE/bin:$PATH" run
eq "git does not run: exit code" 1 "$RC"
has "git does not run: says so" "git does not run" "$OUT"
eq "git does not run: links kept" "$ALL" "$(links)"

new_case interrupted
run
has "interrupted: installed first" "0 failed" "$OUT"
rm "$CLONES/ann/many/skills/code/one/SKILL.md"
run
eq "interrupted update: exit code" 1 "$RC"
has "interrupted update: names the way out" "delete ~/.agents/vendor/github.com/ann/many" "$OUT"
git -C "$CLONES/ann/many" checkout -q --detach
run
eq "interrupted update of a held clone: exit code" 1 "$RC"
rm -rf "$CLONES/ann/many"
git clone -q --no-checkout "$MANY" "$CLONES/ann/many"
mkdir -p "$CLONES/ann/many/skills/code/unlisted"
printf 'ann/many unlisted claude\n' >>"$CONF"
run
eq "clone cut off during checkout: exit code" 1 "$RC"
absent "clone cut off during checkout: no new link into it" "$CLAUDE/unlisted"
has "clone cut off during checkout: names the way out" "files are missing (delete ~/.agents/vendor/github.com/ann/many" "$OUT"
PATH=/usr/bin:/bin setup --dry-run core
has "clone cut off during checkout, full setup: names the way out" "files are missing (delete" "$OUT"
has "clone cut off during checkout, full setup: says so at the end" "Listed skills: not all installed" "$OUT"
rm -rf "$CLONES/ann/many" "$CLONES/bob/solo"
git init -q "$HOME_DIR"
git -C "$HOME_DIR" remote add origin https://example.invalid/home
commit "$HOME_DIR" home
mkdir -p "$CLONES/bob/solo/.git"
run
eq "interrupted clone: exit code" 1 "$RC"
has "interrupted clone: names the way out" "or incomplete clone (delete it" "$OUT"
lacks "interrupted clone: does not blame the list" "Fix skills.conf" "$OUT"
lacks "interrupted clone: no second message" "solo: no commit or a broken .git" "$OUT"
eq "interrupted clone: a repo above it stays as it is" "https://example.invalid/home" \
    "$(git -C "$HOME_DIR" config remote.origin.url)"
rm -rf "$CLONES/ann/many" "$CLONES/bob/solo"
run --dry-run
lacks "deleted clones, dry run: no link to remove" "Would remove" "$OUT"
lacks "deleted clones, dry run: no contradiction" "No git-backed skills" "$OUT"
skill "$CLAUDE/draft" draft
git init -q -b main "$CLAUDE/draft"
mkdir -p "$CLAUDE/broken/.git"
run
has "own skill with a broken .git: not taken for the repo above it" "broken: no commit or a broken .git" "$OUT"
eq "deleted clones, own skill without a commit: exit code" 0 "$RC"
eq "deleted clones: links work" "v1 one" "$(text "$CLAUDE/one")"

new_case lines
run
conf 'ann/many one claude' 'ann/many two agents'
run --dry-run
eq "deleted lines, dry run: links stay" "$ALL" "$(links)"
run
eq "deleted lines: exit code" 0 "$RC"
eq "deleted lines: their links are gone" '.agents/skills/two .claude/skills/one ' "$(links)"
eq "deleted lines: unused clone stays" "v1 solo" "$(text "$CLONES/bob/solo")"
conf 'ann/many one claude' 'ann/many unlisted claude'
run
eq "added line: linked" '.claude/skills/one .claude/skills/unlisted ' "$(links)"
skill "$MANY/skills/code/new" "v2 new"
commit "$MANY" v2
conf 'ann/many new claude'
run --dry-run
eq "added line, not pulled yet, dry run: exit code" 0 "$RC"
git -C "$CLONES/ann/many" checkout -q --detach
run
has "added line, clone held at an older commit: says so" "update the clone if it is older" "$OUT"
git -C "$CLONES/ann/many" switch -q main
run
eq "added line, not pulled yet: linked" '.claude/skills/new ' "$(links)"
printf 'ann/many one claude' >"$CONF"
run
eq "last line without a newline: linked" '.claude/skills/one ' "$(links)"
skill "$MANY/.dot" dot
commit "$MANY" dot
conf 'ann/many .dot claude'
run
eq "name with a dot in front: linked" '.claude/skills/.dot ' "$(links)"
conf 'ann/many skills/code/one/ claude'
run
has "skill with a trailing slash: linked" '.claude/skills/one ' "$(links)"
absent "deleted line, name with a dot in front: link gone" "$CLAUDE/.dot"
conf 'ann/many one// claude'
run
eq "skill with two trailing slashes: link stays" '.claude/skills/one ' "$(links)"

new_case sources
printf '[clone]\n\tdefaultRemoteName = other\n' >>"$CASE/gitconfig"
conf 'https://github.com/ann/many/ one claude' 'git@github.com:ann/many.git two claude'
run
eq "trailing slash: linked" "$CLONES/ann/many/skills/code/one" "$(readlink "$CLAUDE/one")"
eq "ssh form: the same clone" "$CLONES/ann/many/skills/code/two" "$(readlink "$CLAUDE/two")"
skill "$MANY/skills/code/one" "v2 one"
commit "$MANY" v2
run
eq "trailing slash: updated" "v2 one" "$(text "$CLAUDE/one")"
for repo in @ann/many flat.git; do
    skill "$CASE/github/$repo" "at the top"
    git -C "$CASE/github/$repo" init -q -b main
    commit "$CASE/github/$repo" v1
done
conf 'https://github.com/@ann/many many claude' 'git@github.com:flat.git flat claude'
run
eq "owner with an @: the host stays in the path" "$CLONES/@ann/many" "$(readlink "$CLAUDE/many")"
eq "url without a slash: linked" "$CLONES/flat" "$(readlink "$CLAUDE/flat")"
skill "$CASE/elsewhere/ann/many/one" "elsewhere one"
git -C "$CASE/elsewhere/ann/many" init -q -b main
commit "$CASE/elsewhere/ann/many" v1
conf "file://$CASE/elsewhere/ann/many one claude"
run
eq "same owner and repo on another host: relinked" "elsewhere one" "$(text "$CLAUDE/one")"
mkdir "$CASE/bin"
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\necho "$@ askpass=[${GIT_ASKPASS-unset}]" >"%s/ssh-args"\nexit 1\n' "$CASE" >"$CASE/bin/ssh"
chmod +x "$CASE/bin/ssh"
conf 'git@ssh.invalid:ann/many one claude'
PATH="$CASE/bin:$PATH" run
eq "ssh clone fails: exit code" 1 "$RC"
has "ssh clone: cannot prompt" "BatchMode=yes" "$(cat "$CASE/ssh-args")"
has "ssh clone: cannot stall" "ConnectTimeout=" "$(cat "$CASE/ssh-args")"
has "ssh clone: no password dialog" "askpass=[]" "$(cat "$CASE/ssh-args")"
eq "failed clone of a changed repo: the old link stays" "elsewhere one" "$(text "$CLAUDE/one")"
conf 'ann/many one claude'
run
conf 'git@github.com:ann/many.git one claude'
run
eq "changed form of the url: used from now on" "git@github.com:ann/many.git" \
    "$(git -C "$CLONES/ann/many" config "remote.$(git -C "$CLONES/ann/many" remote).url")"

new_case no-claude-folder
rm -r "$HOME_DIR/.claude"
conf 'bob/solo solo agents'
run
eq "no ~/.claude/skills: linked for the other agents" "v1 solo" "$(text "$AGENTS/solo")"

new_case typo
run
conf 'ann/many one cluade' 'ann/many two claude,agents'
run
eq "typo: exit code" 1 "$RC"
has "typo: names the line" "skills.conf line 3" "$OUT"
eq "typo: removes nothing" "$ALL" "$(links)"
conf 'ann/many one claude agents'
run
eq "extra column: exit code" 1 "$RC"
conf 'ann/many one ,'
run
eq "only a comma as agents: exit code" 1 "$RC"
conf 'ann/many one claude,agents' 'bob/one One agents'
run
eq "same name from two repos: exit code" 1 "$RC"
has "same name from two repos: names the line" "line 4: One is already listed for agents" "$OUT"
rm -r "$MANY/skills/code/one"
commit "$MANY" dropped
conf 'ann/many one cluade' 'ann/many two claude'
run
eq "typo in the line of a dropped skill: the skill stays" "v1 one" "$(text "$CLAUDE/one")"
chmod 000 "$CONF"
run
eq "unreadable skills.conf: exit code" 1 "$RC"
eq "unreadable skills.conf: removes nothing" "$ALL" "$(links)"
chmod 644 "$CONF"
rm "$CONF"
run
eq "no skills.conf: exit code" 0 "$RC"
eq "no skills.conf: removes nothing" "$ALL" "$(links)"
printf 'bob/solo solo claude\r\n\r\n' >"$CONF"
run
eq "Windows line endings: linked" '.claude/skills/solo ' "$(links)"

new_case twice
skill "$MANY/skills/extra/one" "other one"
commit "$MANY" twice
run
eq "same name twice: exit code" 1 "$RC"
absent "same name twice: not linked" "$CLAUDE/one"
conf 'ann/many extra/one claude'
run
eq "same name twice: a longer path picks one" "other one" "$(text "$CLAUDE/one")"
skill "$MANY/.claude/skills/extra/one" "hidden one"
commit "$MANY" hidden
run
eq "same path end twice: exit code" 1 "$RC"
conf 'ann/many many/skills/extra/one claude'
run
eq "same path end twice: the repo name in front picks one" "other one" "$(text "$CLAUDE/one")"
skill "$SOLO/examples/demo" demo
skill "$SOLO/Übung/übung" "v1 übung"
commit "$SOLO" more
conf 'bob/solo solo claude'
run
eq "repo that is one skill, with others in it: exit code" 0 "$RC"
eq "repo that is one skill, with others in it: linked" "v1 solo" "$(text "$CLAUDE/solo")"
conf 'bob/solo übung claude'
run
eq "folder that is not ASCII: linked" "v1 übung" "$(text "$CLAUDE/übung")"
conf 'bob/solo missing claude'
run
absent "missing skill: the one at the top of the repo is no stand-in" "$CLAUDE/missing"

new_case mine
skill "$CASE/mine" mine
skill "$CLAUDE/one" mine
ln -s "$CASE/mine" "$CLAUDE/two"
ln -s "$CASE/mine" "$CLAUDE/other"
run
eq "own skill: exit code" 1 "$RC"
eq "own skill: folder of the same name kept" mine "$(text "$CLAUDE/one")"
eq "own skill: link of the same name kept" "$CASE/mine" "$(readlink "$CLAUDE/two")"
eq "own skill: other link kept" "$CASE/mine" "$(readlink "$CLAUDE/other")"
run --force
eq "own skill, --force: folder of the same name kept" mine "$(text "$CLAUDE/one")"
eq "own skill, --force: link of the same name replaced" "v1 two" "$(text "$CLAUDE/two")"
ln -sfn "$CASE/mine" "$CLAUDE/two"
setup --unlink
eq "unlink: only own links stay" '.claude/skills/other .claude/skills/two ' "$(links)"

new_case pinned
run
git -C "$CLONES/ann/many" checkout -q --detach
skill "$MANY/skills/code/one" "v2 one"
commit "$MANY" v2
run
eq "checked out commit: exit code" 0 "$RC"
eq "checked out commit: not updated" "v1 one" "$(text "$CLAUDE/one")"

new_case skill-deps
mkdir -p "$SOLO/references" "$CASE/bin"
echo v1 >"$SOLO/references/pyproject.toml"
commit "$SOLO" "v1 deps"
run
mkdir "$CLONES/bob/solo/references/.venv"
printf '#!/bin/sh\necho "$*" >>"%s/uv.log"\n' "$CASE" >"$CASE/bin/uv"
chmod +x "$CASE/bin/uv"
echo v2 >"$SOLO/references/pyproject.toml"
commit "$SOLO" "v2 deps"
PATH="$CASE/bin:$PATH" run
eq "changed dependencies: exit code" 0 "$RC"
eq "changed dependencies: synced, uv.lock left alone" "sync --quiet --locked" "$(cat "$CASE/uv.log" 2>&1)"

new_case offline
rm -rf "$MANY"
run
eq "one clone fails: exit code" 1 "$RC"
has "one clone fails: says why" "'$MANY' does not appear to be a git repository" "$OUT"
eq "one clone fails: the other is linked" "v1 solo" "$(text "$AGENTS/solo")"
git init -q "$MANY"
run
eq "empty repo: exit code" 1 "$RC"
has "empty repo: says so" "ann/many: no commit: empty repo" "$OUT"

new_case dry-fresh
run --dry-run
eq "dry run without clones: exit code" 0 "$RC"
absent "dry run without clones: nothing cloned" "$CLONES"
PATH=/usr/bin:/bin setup --dry-run core
has "full setup: installs the listed skills" "Would clone https://github.com/ann/many" "$OUT"
lacks "full setup: no failure at the end" "Listed skills: not all installed" "$OUT"
conf 'ann/many one cluade'
PATH=/usr/bin:/bin setup --dry-run core
has "full setup, typo in the list: says so at the end" "Listed skills: not all installed" "$OUT"

# A copy, because the repo's own local/ folders may be filled.
new_case no-private-repo
conf 'ann/many one claude'
mkdir "$CASE/dotfiles"
cp "$SETUP" "$CASE/dotfiles/setup.sh"
printf 'git/local/.gitconfig.local ~/.gitconfig.local\n' >"$CASE/dotfiles/symlinks.conf"
SETUP="$CASE/dotfiles/setup.sh" setup --link-only
eq "only skills.conf, no private repo: exit code" 0 "$RC"
has "only skills.conf, no private repo: file skipped" "Needs private repo: /git/local/.gitconfig.local" "$OUT"
lacks "only skills.conf, no private repo: not asked for a link.sh" "link.sh not found" "$OUT"
setup --doctor
has "only skills.conf, no private repo: doctor calls it optional" "Private repo not found (optional)" "$OUT"
git init -q "$HOME_DIR/.dotfiles-private"
SETUP="$CASE/dotfiles/setup.sh" setup --link-only
eq "private repo without its link.sh: exit code" 1 "$RC"
setup --doctor
has "private repo without its link.sh: doctor says so" "link.sh missing" "$OUT"
printf 'exit 0\n' >"$HOME_DIR/.dotfiles-private/link.sh"
SETUP="$CASE/dotfiles/setup.sh" setup --link-only
eq "private repo lacks the file: exit code" 1 "$RC"

printf -- '---\n%s passed, %s failed\n' "$PASS" "$FAIL"
exit $((FAIL > 0))
