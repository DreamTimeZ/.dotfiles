# ===============================
# GIT FUNCTIONS
# ===============================

# Print the .git directories and files below DIR, at most DEPTH levels deep (empty:
# any depth). A folder that cannot be read gives an error line instead of a path.
# Usage: _dirty_scan DIR DEPTH
_dirty_scan() {
    local dir="$1" depth="$2" name
    # Dependency/cache directories that contain many non-user repos
    local -a excluded=(
        node_modules vendor target __pycache__ .cache .cargo .npm .pnpm .nvm .pyenv
        .rustup .local .gradle .m2 .gem .vscode-server .cursor-server .claude Library
        .Trash .var .cpan OneDrive .venv miniconda3
    )
    local -a args=()

    # fd is 5-10x faster than find, about 3x with the one thread it gets on macOS
    if (( $+commands[fd] )); then
        for name in "${excluded[@]}" go/pkg; do args+=(--exclude "$name"); done
        [[ -z "$depth" ]] || args+=(--max-depth "$depth")
        # macOS checks each open below ~/Documents, ~/Pictures etc. with sandboxd. When
        # threads ask at the same time the kernel can lose an answer: the open hangs for 5 s,
        # then fails with EINTR. Scans that failed (macOS 27.3, 2026-12-15): 54 of 178 with 18
        # threads, 1 of 179 with 8 or 12, so a lower limit above 1 only makes it rarer.
        [[ "$OSTYPE" != darwin* ]] || args+=(--threads 1)
        fd --type d --type f --hidden --no-ignore --show-errors --prune "${args[@]}" --glob .git "$dir" 2>&1
    else
        for name in "${excluded[@]}"; do args+=(-name "$name" -o); done
        find "$dir" -mindepth 1 ${depth:+-maxdepth} $depth \
            \( "${args[@]}" -path '*/go/pkg' \) -prune -o \
            -name .git \( -type d -o -type f \) -print -prune 2>&1
    fi
}

# Runs SCRIPT in sh workers in parallel, N arguments from stdin each, and prints their
# lines sorted. Each worker writes to a file of its own: in a shared pipe long output of
# several workers gets mixed up, which loses repos and puts names where numbers belong.
_dirty_parallel() {
    emulate -L zsh
    local out
    local -i rc
    out=$(mktemp -d "${TMPDIR:-/tmp}/dirty.XXXXXX") || return 1
    # INT: the function runs in a pipeline, where Ctrl-C skips EXIT and always blocks
    trap "command rm -rf -- ${(q)out}" EXIT INT TERM
    xargs -0 -P 0 -n "$1" sh -c 'exec >> "$0/$$"'$'\n'"$2" "$out"
    rc=$?
    sort -n /dev/null "$out"/*(N) || rc=1
    return rc
}

# Multi-repo git status scanner
dirty() {
    setopt LOCAL_OPTIONS NO_MONITOR NO_NOTIFY
    set +x  # Ensure xtrace is off

    local depth="" mode="default" target=""
    local -i fetch=0 i
    local -ri max_lines=20  # files and commits listed per repo
    local -ri branch_jobs=8  # branches of one repo compared at the same time
    local timeout_sec="${DIRTY_FETCH_TIMEOUT:-30}"
    local connect_timeout="${DIRTY_CONNECT_TIMEOUT:-5}"
    # Both are interpolated into a sh -c body below; a non-numeric value (e.g.
    # from a malicious direnv .envrc) would inject shell. Enforce numeric.
    [[ "$timeout_sec" =~ ^[0-9]+$ ]] || { zdotfiles_error "DIRTY_FETCH_TIMEOUT must be numeric: $timeout_sec"; return 1; }
    [[ "$connect_timeout" =~ ^[0-9]+$ ]] || { zdotfiles_error "DIRTY_CONNECT_TIMEOUT must be numeric: $connect_timeout"; return 1; }

    # Parse arguments (supports combined short flags like -fp)
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: dirty [OPTIONS] [PATH]

Scan PATH (default: home directory) at any depth for git repos with
uncommitted changes or unpushed commits, and list the files and commits.
Includes linked worktrees wherever they are, and commits of every branch
unless the default branch on origin already has the same patch.
Also scans ~/.claude/skills when it is under PATH and -d is not given.

Options:
  -d, --depth N   Scan N levels deep (default: unlimited)
  -f, --fetch     Fetch remotes first (parallel, but slower)
  -p, --push      Show only repos with unpushed commits
  -u, --pull      Show only repos that need pulling (implies -f)
  -h, --help      Show this help

Examples:
  dirty              Scan all repos from home directory
  dirty .            Scan all repos from current directory
  dirty -d 3 .       Scan current directory 3 levels deep
  dirty -f           Scan all repos from home directory + fetch
  dirty -p           Unpushed commits only

Environment:
  DIRTY_FETCH_TIMEOUT    Hard timeout per fetch (default: 30)
  DIRTY_CONNECT_TIMEOUT  Connection timeout for fast failure (default: 5)
EOF
                return 0
                ;;
            -d|--depth)
                [[ "$2" =~ ^[0-9]+$ ]] || { zdotfiles_error "Depth must be a number: $2"; return 1; }
                depth="$2"; shift 2
                ;;
            -f|--fetch) fetch=1; shift ;;
            -p|--push) mode="push"; shift ;;
            -u|--pull) mode="pull"; fetch=1; shift ;;
            -[fpuh]*)
                local flags="${1#-}"; shift
                for (( i=0; i<${#flags}; i++ )); do
                    case "${flags:$i:1}" in
                        f) set -- "-f" "$@" ;; p) set -- "-p" "$@" ;;
                        u) set -- "-u" "$@" ;; h) set -- "-h" "$@" ;;
                        *) zdotfiles_error "Unknown flag: -${flags:$i:1}"; return 1 ;;
                    esac
                done
                ;;
            -*) zdotfiles_error "Unknown option: $1 (use --help)"; return 1 ;;
            *) target="$1"; shift ;;
        esac
    done

    target="${target:-$HOME}"

    # Validate target
    if [[ ! -d "$target" ]]; then
        if [[ ! -e "$target" ]]; then
            zdotfiles_error "Path not found: $target"
        elif [[ ! -r "$target" ]]; then
            zdotfiles_error "Permission denied: $target"
        else
            zdotfiles_error "Not a directory: $target"
        fi
        return 1
    fi
    # Absolute like the paths git reports, so a worktree found twice counts once
    target="${target:A}"

    # Warn about scanning very broad directories
    case "$target" in
        /|/home|/usr|/mnt) zdotfiles_warn "Scanning '${target}' may take a long time" ;;
    esac

    local -a found=("${(@f)$(_dirty_scan "$target" "$depth")}")
    # ~/.claude is excluded to avoid plugin/cache noise; scan skills explicitly,
    # but only when they fall under the requested target
    local skills_dir="${HOME:A}/.claude/skills"
    if [[ -z "$depth" && -d "$skills_dir" && "$skills_dir/" == "${target%/}"/* ]]; then
        found+=("${(@f)$(_dirty_scan "$skills_dir" "")}")
    fi
    # A scan with no matches gives one empty element, fd ends directories with a slash
    found=("${(@)found:#}")
    local -aU entries=("${(@)${(@M)found:#/*/.git(/|)}%/}")
    entries=("${(@)entries:#}")
    local -a scan_errors=("${(@)found:#/*/.git(/|)}")

    # repos holds one worktree per repository, linked the further ones. A .git file
    # belongs to a linked worktree, whose main one may be outside PATH, to a repo with
    # its git dir elsewhere, such as a bare one next to its worktrees, or to a
    # submodule, which the repo around it reports.
    local -a repos=() worktrees=()
    local -aU linked=()
    local -A seen=()
    local entry repo gitdir
    for entry in "${entries[@]}"; do
        repo="${entry%/.git}" gitdir="$entry"
        if [[ -f "$entry" ]]; then
            gitdir="${$(<"$entry")#gitdir: }"
            [[ "$gitdir" == /* ]] || gitdir="$repo/$gitdir"
            gitdir="${gitdir:A}"
            # Only a linked worktree has a commondir file. The path alone does not tell: a
            # submodule of a repo below a folder named worktrees looks the same.
            if [[ -f "$gitdir/commondir" ]]; then
                worktrees+=("$repo" "${gitdir:h:h}")
                continue
            fi
            [[ "$gitdir" == */modules/* && "$repo" != "$target" ]] && continue
        fi
        repos+=("$repo")
        seen[$gitdir]=1
    done
    local -a main_repos=("${repos[@]}")
    for repo gitdir in "${worktrees[@]}"; do
        if [[ -n "${seen[$gitdir]}" ]]; then
            linked+=("$repo")
        else
            repos+=("$repo")
            seen[$gitdir]=1
        fi
    done

    (( ${#repos} || ${#scan_errors} )) || { echo "No git repositories found"; return 0; }

    # Parallel fetch if requested - connect timeout for fast VPN-off detection
    local -a fetch_failures=()
    if (( fetch && ${#repos} )); then
        local failure_output
        failure_output=$(printf '%s\0' "${repos[@]}" | _dirty_parallel 1 '
            repo="$1"
            # Skip repos without remotes
            git -C "$repo" remote 2>/dev/null | grep -q . || exit 0
            # A password prompt would wait out the timeout, or forever without one
            export GIT_TERMINAL_PROMPT=0
            export GIT_SSH_COMMAND="ssh -o ConnectTimeout='"$connect_timeout"' -o BatchMode=yes"
            if command -v timeout >/dev/null 2>&1; then
                timeout '"$timeout_sec"' git -C "$repo" -c core.fsmonitor=false -c core.hooksPath=/dev/null -c http.connectTimeout='"$connect_timeout"' fetch --quiet 2>/dev/null
                rc=$?
                [ $rc -eq 124 ] && echo "$repo	timeout"
                [ $rc -ne 0 ] && [ $rc -ne 124 ] && echo "$repo	failed"
            else
                git -C "$repo" -c core.fsmonitor=false -c core.hooksPath=/dev/null -c http.connectTimeout='"$connect_timeout"' fetch --quiet 2>/dev/null
                [ $? -ne 0 ] && echo "$repo	failed"
            fi
        ')
        [[ -n "$failure_output" ]] && fetch_failures=("${(@f)failure_output}")
    fi

    # Linked worktrees often live below an excluded directory, so ask git for them.
    # GIT_CEILING_DIRECTORIES keeps a broken repo from resolving to one around it.
    linked+=("${(@f)$(printf '%s\0' "${main_repos[@]}" | _dirty_parallel 1 '
        [ -d "$1/.git/worktrees" ] || [ -f "$1/.git" ] || exit 0
        export GIT_CEILING_DIRECTORIES="${1%/*}"
        git -C "$1" worktree list --porcelain 2>/dev/null | sed -n "1d; s/^worktree //p"
    ')}")
    linked=("${(@)linked:#}")

    local -a trees=("${repos[@]}" "${linked[@]}") worker_args=()
    trees=("${(@o)trees}")
    for (( i = 1; i <= ${#trees}; i++ )); do
        (( ${linked[(Ie)${trees[i]}]} )) && entry=linked || entry=main
        worker_args+=("$i" "${trees[i]}" "$entry")
    done

    # Parallel status checks (all worktrees at once)
    # Output: INDEX<TAB>STATUS<TAB>FILES<TAB>BEHIND<TAB>UNPUSHED<TAB>UNSURE<TAB>COMMITS,
    # where STATUS and COMMITS are lists split by \037, "-" if empty: read collapses
    # adjacent tabs. UNSURE is how many of UNPUSHED may be pushed after all. The index
    # stands for the path, which may contain a tab.
    local results
    results=$(printf '%s\0' "${worker_args[@]}" | _dirty_parallel 3 '
        index="$1" repo="$2" kind="$3"
        [ -d "$repo" ] || exit 0
        # Without GIT_NO_LAZY_FETCH, cherry downloads the missing files of a partial clone,
        # with the programs its config names
        export GIT_CEILING_DIRECTORIES="${repo%/*}" GIT_NO_LAZY_FETCH=1

        # -s=short, -b=branch (first line: ## branch...upstream [ahead N, behind M])
        # A scan must not run programs a repo names: its fsmonitor, its hooks. Its clean
        # filters do run: with nbstripout, git-crypt or LFS switched off, status fails or
        # shows unchanged files as modified. Nor may a scan lock the index: a commit made at
        # that moment in another session would fail.
        if ! output=$(git --no-optional-locks -C "$repo" -c core.fsmonitor=false -c core.hooksPath=/dev/null \
            -c core.quotePath=false -c color.status=false status -sb 2>/dev/null); then
            # A bare repo has no files of its own, but the branches of its worktrees
            if [ "$(git -C "$repo" rev-parse --is-bare-repository 2>/dev/null)" != true ]; then
                printf "%s\t-\terror\t0\t0\t0\t-\n" "$index"
                exit 0
            fi
        fi
        firstline="${output%%
*}"
        behind=0
        case "$firstline" in
            # " [" first: a branch may be named left-behind
            *" ["*"behind "*"]"*)
                tmp="${firstline##*behind }"; behind="${tmp%%]*}" ;;
        esac

        # Extra processes only where there is something to show: most repos are clean
        files=0 status=""
        case "$output" in *"
"*)
            files=$(printf "%s\n" "$output" | sed 1d | grep -c .)
            # LC_ALL: macOS tr stops at a file name that is not UTF-8
            status=$(printf "%s\n" "$output" | sed 1d | head -n '"$max_lines"' | LC_ALL=C tr "\n" "\037") ;;
        esac

        # Worktrees share their branches, so a linked one only adds a detached HEAD.
        # HEAD is an error before the first commit of a branch, then list without it.
        case "$kind" in
            main) set -- --branches --not --remotes ;;
            linked) set -- --not --branches --remotes ;;
        esac
        list() { git -C "$repo" log --no-show-signature --source --format="%H %h %S %s" "$@" 2>/dev/null; }
        unpushed=0 unsure=0 commits="" local_only=""
        [ '"$mode"' = pull ] || local_only=$(list HEAD "$@" || list "$@") ||
            { unpushed=error local_only=""; }
        # Without a remote there is nowhere to push to
        if [ -n "$local_only" ] && remotes=$(git -C "$repo" remote | grep -c .); then
            local_only=$(printf "%s\n" "$local_only" | LC_ALL=C tr "\001-\011\013-\037\177" "?")
            # cherry marks a commit "-" when the default branch on origin has the same
            # patch, as after a squash merge. grep passes whole lines on: the buffers of
            # parallel git processes would cut into each other.
            # A bare, mirror or single-branch clone does not fetch every branch: a commit of
            # one its refspecs leave out looks the same pushed or not, so it counts as unsure.
            commits=$({
                git -C "$repo" config --get-regexp "^remote\..*\.fetch" "^\+?refs/heads/.*:refs/remotes/"
                printf "%s\n" "$local_only" | cut -d " " -f 3 | sort -u | tr "\n" "\0" |
                    xargs -0 -P '"$branch_jobs"' -n 1 sh -c "
                        git -C \"\$1\" cherry origin/HEAD \"\$2\" 2>/dev/null | grep --line-buffered ^-
                    " _ "$repo"
                printf "%s\n" "$local_only"
            } | awk -v remotes="$remotes" -v head="$(git -C "$repo" symbolic-ref -q HEAD)" "
                \$1 ~ /^remote[.]/ {
                    gsub(/^[+]?refs\/heads\/|:.*/, \"\", \$2); fetched[\$2] = 1
                    if (\$2 == \"*\") all++
                    next
                }
                \$1 == \"-\" { merged[\$2] = 1; next }
                \$1 in merged { next }
                {
                    branch = \$3 == \"HEAD\" ? head : \$3; sub(/^refs\/heads\//, \"\", branch)
                    if (all < remotes && !(branch in fetched)) unsure++
                }
                ++n <= '"$max_lines"' { sub(/^[^ ]+ /, \"\"); lines = lines \$0 \"\\037\" }
                END { printf \"%d\\t%d\\t%s\", n, unsure, lines }
            ")
            unpushed="${commits%%	*}" commits="${commits#*	}"
            unsure="${commits%%	*}" commits="${commits#*	}"
        fi

        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
            "$index" "${status:--}" "$files" "$behind" "$unpushed" "$unsure" "${commits:--}"
    ' 2>/dev/null) || { zdotfiles_error "Could not check all repos, is ${TMPDIR:-/tmp} writable?"; return 1; }

    # File names and commit messages are untrusted: print them with print -r, never
    # print -P, which runs $(...) in them under prompt_subst (Powerlevel10k sets it)
    local white="" cyan="" green="" yellow="" red="" magenta="" grey="" reset=""
    if [[ -t 1 ]]; then
        white=$'\e[37m' cyan=$'\e[36m' green=$'\e[32m' yellow=$'\e[33m'
        red=$'\e[31m' magenta=$'\e[35m' grey=$'\e[38;5;242m' reset=$'\e[39m'
    fi

    # Each element is the printed text of one worktree
    local -a dirty_repos=() unpushed_repos=() needs_pull_repos=() unreadable=()
    local index status_raw files behind unpushed unsure commits_raw line label hash ref

    while IFS=$'\t' read -r index status_raw files behind unpushed unsure commits_raw; do
        [[ -z "$index" ]] && continue
        repo="${trees[index]//[[:cntrl:]]/?}"

        if [[ "$files" == error ]]; then
            unreadable+=("$repo ${red}[git status failed]${reset}")
            continue
        fi

        # Check for uncommitted changes
        if (( files > 0 )); then
            entry="$repo"
            for line in "${(@ps:\037:)${status_raw%$'\037'}}"; do
                line="${line//[[:cntrl:]]/?}"
                case "${line:0:2}" in
                    '??')       label="${cyan}untracked:" ;;
                    AA|AU)      label="" ;;  # conflict, shown with its code like UU
                    'A '*|'A'?) label="${green}added:" ;;
                    ' M'|'M '*) label="${yellow}modified:" ;;
                    ' D'|'D '*) label="${red}deleted:" ;;
                    'R '*)      label="${magenta}renamed:" ;;
                    *)          label="" ;;
                esac
                entry+=$'\n'"  "
                [[ -n "$label" ]] && entry+="${label}${reset} ${line:3}" || entry+="$line"
            done
            (( files > max_lines )) && entry+=$'\n'"  ... and $(( files - max_lines )) more"
            dirty_repos+=("$entry")
        fi

        # Check for unpushed commits
        if [[ "$unpushed" == error ]]; then
            unreadable+=("$repo ${red}[git log failed]${reset}")
        elif (( unpushed > 0 )); then
            entry="$repo ${yellow}[${unpushed} unpushed]${reset}"
            (( unsure )) && entry+=$'\n'"  ${unsure} of ${unpushed} may be pushed: this clone does not fetch the branch"
            for line in "${(@ps:\037:)${commits_raw%$'\037'}}"; do
                line="${line//[[:cntrl:]]/?}"
                hash="${line%% *}"; line="${line#* }"
                ref="${line%% *}"; line="${line#* }"
                [[ "$ref" == HEAD ]] && ref="" || ref="(${ref#refs/heads/}) "
                entry+=$'\n'"  ${yellow}${hash}${reset} ${ref}${line}"
            done
            (( unpushed > max_lines )) && entry+=$'\n'"  ... and $(( unpushed - max_lines )) more"
            unpushed_repos+=("$entry")
        fi

        # Check for commits to pull
        if (( fetch && behind > 0 )); then
            needs_pull_repos+=("$repo ${magenta}[${behind} behind]${reset}")
        fi
    done <<< "$results"

    for (( i = 1; i <= ${#scan_errors} && i <= max_lines; i++ )); do
        unreadable+=("${scan_errors[i]//[[:cntrl:]]/?} ${red}[not scanned]${reset}")
    done
    (( ${#scan_errors} > max_lines )) && \
        unreadable+=("... and $(( ${#scan_errors} - max_lines )) more not scanned")

    # "Nothing found" only holds when everything could be checked
    local -i complete=$(( ${#fetch_failures} + ${#unreadable} == 0 ))

    # Output based on mode
    case "$mode" in
        push)
            (( ${#unpushed_repos} || ! complete )) || echo "No unpushed commits"
            for entry in "${unpushed_repos[@]}"; do print -r -- "$entry"$'\n'; done
            ;;
        pull)
            (( ${#needs_pull_repos} || ! complete )) || echo "All repos up to date"
            for entry in "${needs_pull_repos[@]}"; do print -r -- "$entry"; done
            ;;
        *)
            if (( ${#dirty_repos} )); then
                print -r -- "${white}━━━ Uncommitted Changes ━━━${reset}"
                for entry in "${dirty_repos[@]}"; do print -r -- "$entry"$'\n'; done
            fi
            if (( ${#unpushed_repos} )); then
                (( ${#dirty_repos} )) && echo ""
                print -r -- "${white}━━━ Unpushed Commits ━━━${reset}"
                for entry in "${unpushed_repos[@]}"; do print -r -- "$entry"$'\n'; done
            fi
            if (( ${#needs_pull_repos} )); then
                (( ${#dirty_repos} + ${#unpushed_repos} )) && echo ""
                print -r -- "${white}━━━ Needs Pull ━━━${reset}"
                for entry in "${needs_pull_repos[@]}"; do print -r -- "$entry"; done
            fi
            (( ${#dirty_repos} + ${#unpushed_repos} + ${#needs_pull_repos} || ! complete )) || \
                echo "All repos clean"
            ;;
    esac

    if (( ${#unreadable} )); then
        echo ""
        print -r -- "${white}━━━ Unreadable ━━━${reset}"
        for entry in "${unreadable[@]}"; do print -r -- "$entry"; done
    fi

    # Show fetch failures if any
    if (( ${#fetch_failures} )); then
        echo ""
        print -r -- "${white}━━━ Unreachable ━━━${reset}"
        for entry in "${fetch_failures[@]}"; do
            repo="${${entry%$'\t'*}//[[:cntrl:]]/?}"
            if [[ "${entry##*$'\t'}" == "timeout" ]]; then
                print -r -- "$repo ${red}[timeout]${reset}"
            else
                print -r -- "$repo ${yellow}[failed]${reset}"
            fi
        done
        print -r -- "${grey}  check VPN or network if unexpected${reset}"
    fi

    # Summary
    print -r -- "${grey}(${#repos} repos scanned)${reset}"
}

# Only define git fuzzy functions if both git and fzf are available
if zdotfiles_has_command git && zdotfiles_has_command fzf; then
    # Fuzzy Git branch switcher
    fbr() {
        # Check if we're in a git repository
        if ! git rev-parse --git-dir >/dev/null 2>&1; then
            zdotfiles_error "Not in a git repository"
            return 1
        fi

        local branch
        branch=$(git branch --all | fzf --preview "git log --oneline --decorate --graph --color=always {}" | sed 's/^[* ]*//;s#remotes/[^/]*/##')

        if [[ -n "$branch" ]]; then
            git checkout "$branch"
        fi
    }

    # Fuzzy Git file opener
    fgf() {
        # Check if we're in a git repository
        if ! git rev-parse --git-dir >/dev/null 2>&1; then
            zdotfiles_error "Not in a git repository"
            return 1
        fi

        local preview_cmd='cat -- {}'
        if zdotfiles_has_command bat; then
            preview_cmd='bat --style=numbers --color=always -- {}'
        fi

        # NUL-separated: git quotes unusual names in its line output
        local -a files
        files=("${(@0)$(git ls-files -z | fzf --read0 --print0 --multi --preview "$preview_cmd")}")
        files=("${(@)files:#}")

        # ./ because vim runs a name like "+!cmd" as a command
        (( ${#files} )) && "${EDITOR:-vim}" "${(@)files/#/./}"
    }
fi
