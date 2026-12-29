# ===============================
# ALIASES - Clean & Focused
# ===============================
# .zshrc ("Agent Shells") removes every alias without a tty, so an agent's `zsh -ic 'alias NAME'`
# never finds one. Check with:
#   zsh -ic 'for f in modules aliases local; do source $ZDOTFILES_CONFIG_DIR/$f.zsh; done; alias NAME'
# `ls`, `l`, `ll` and `la` show the fallback there: the eza block below skips without a tty on stdin, as
# it does in a real terminal while the instant prompt is active.

# Security: Proper sudo history exclusion using leading space
alias sudo=' sudo'  # Leading space triggers HIST_IGNORE_SPACE

# ===============================
# VERSION CONTROL (Git)
# ===============================
# Aliases follow oh-my-zsh naming conventions
if zdotfiles_has_command git; then
    # Status and staging
    alias gs='git status'
    alias ga='git add'
    alias gapa='git add --patch'
    alias gaa='git add -A && git status'
    alias gsta='git stash push'
    alias gstp='git stash pop'
    alias grmc='git rm --cached'

    # Repository management
    alias gi='git init'
    alias gcl='git clone'
    alias grao='git remote add origin'

    # Branch management
    alias gb='git branch'
    alias gsw='git switch'
    alias gswc='git switch -c'
    alias gbd='git branch -d'
    alias gbD='git branch -D'
    alias gbrd='git push origin --delete'

    # Commits
    alias gc='git commit'
    alias gcmsg='git commit -m'
    alias gca='git commit --amend'
    alias gundo='git reset --soft HEAD~1'

    # Push/Pull with safety
    alias gpl='git pull'
    alias gps='git push'
    alias gpsf='git push --force-with-lease'

    # Logs and history
    alias glog='git log'
    alias glo='git log --oneline --decorate'
    alias glg='git log --oneline --graph --decorate --all'
    alias ghist='git log --pretty=format:"%h %ad | %s%d [%an]" --graph --date=short'
    alias glast='git log -1 HEAD'
    alias gsh='git show'

    # Diffs and changes
    alias gd='git diff'
    alias gds='git diff --staged'
    alias gdh='git diff HEAD'
    alias gr='git restore'
    alias grs='git restore --staged'

    # Not a global diff.external: that breaks `git add -p` (difftastic cannot be an
    # interactive.diffFilter, Wilfred/difftastic#280) and it emits no appliable patches.
    if zdotfiles_has_command difft; then
        alias gdft='git -c diff.external=difft diff'
        alias gdftl='git -c diff.external=difft log -p --ext-diff'
        alias gdfts='git -c diff.external=difft show --ext-diff'
    fi

    # Advanced operations
    alias gm='git merge'
    alias gcp='git cherry-pick'
    alias grb='git rebase'
    alias grbi='git rebase -i'
    alias grbc='git rebase --continue'
    alias grba='git rebase --abort'
    alias gfa='git fetch --all --prune'

    # Tags
    alias gtags='git tag -l'
    alias gtagd='git tag -d'
fi

# LazyGit
if zdotfiles_has_command lazygit; then
    alias lg='lazygit'
fi

# WSL: Git for Windows (faster on /mnt/c paths due to native NTFS access)
# Note: Avoids glob on /mnt/c which is extremely slow (~100ms+)
if zdotfiles_is_wsl; then
    # A function, because .zshrc removes aliases for agents.
    function gitw {  # Git for Windows
        emulate -L zsh
        if [[ -z "${_GITW_EXE-}" ]]; then
            typeset -g _GITW_EXE="/mnt/c/Program Files/Git/bin/git.exe"
            if [[ ! -x "$_GITW_EXE" ]]; then
                local -a found=(/mnt/c/Users/*/AppData/Local/Programs/Git/bin/git.exe(N*)
                                /mnt/c/Users/*/scoop/apps/git/current/bin/git.exe(N*))
                _GITW_EXE=${found[1]-}
            fi
        fi
        if [[ -z "$_GITW_EXE" ]]; then
            zdotfiles_error "Git for Windows not found"
            return 1
        fi
        "$_GITW_EXE" "$@"
    }
    (( $+functions[compdef] )) && compdef gitw=git
fi

# ===============================
# EDITOR AND DEVELOPMENT TOOLS
# ===============================

# Neovim
if zdotfiles_has_command nvim; then
    alias vi='nvim'
    alias vim='nvim'
fi

# tldr with proper globbing
if zdotfiles_has_command tldr; then
    alias tldr='noglob tldr'
fi

# ===============================
# TERMINAL MULTIPLEXER
# ===============================
if zdotfiles_has_command tmux; then
    alias t='tmux'
    alias ta='tmux attach'
    alias tls='tmux list-sessions'
    alias tkill='tmux kill-session -t'

    # Dev session shortcuts (requires 'dev' script)
    if zdotfiles_has_command dev; then
        alias devc='dev --cmd claude'
        alias dev4='dev 2x2'
        alias dev4c='dev 2x2 --cmd claude'
    fi

    # Cheatsheet (glow → bat → less)
    tmux-help() {
        local file="${ZDOTFILES_DIR:-$HOME/.dotfiles}/tmux/CHEATSHEET.md"
        [[ -f "$file" ]] || { print -u2 "Cheatsheet not found: $file"; return 1; }
        if (( ${+commands[glow]} )); then glow "$file"
        elif (( ${+commands[bat]} )); then bat "$file"
        else ${PAGER:-less} "$file"; fi
    }
    alias tsh='tmux-help'
fi

# ===============================
# NAVIGATION AND FILE OPERATIONS
# ===============================

# Directory navigation
alias ..='builtin cd ..'
alias ...='builtin cd ../..'
alias ....='builtin cd ../../..'
alias .....='builtin cd ../../../..'
alias ......='builtin cd ../../../../..'
alias .......='builtin cd ../../../../../..'
alias ........='builtin cd ../../../../../../..'

# Zoxide integration - enabled by default (non-breaking)
if zdotfiles_has_command zoxide; then
    alias cdi='zi'
    if zdotfiles_has_command fzf; then
        cdf() {
            local dir
            dir=$(zoxide query --interactive) && builtin cd "$dir"
        }
    fi
fi

# eza 0.23.0 reads file names from stdin when given no path operand and a non-tty stdin, and no
# flag disables it (still so in 0.23.5, 2026-08-19).
if zdotfiles_has_command eza && [[ -t 0 ]]; then
    alias ls='eza --color=auto --group-directories-first'
    alias l='eza -l --color=auto --group-directories-first'
    alias ll='eza -l --color=auto --group-directories-first --icons=auto'
    alias la='eza -lA --color=auto --group-directories-first --icons=auto'
    alias ld='eza -lD --color=auto --icons=auto'
    alias lt='eza --tree --level=2 --color=auto --icons=auto'
    alias ltree='eza --tree --level=3 --color=auto --icons=auto'
    # lh: list hidden files only (function required to handle empty case)
    # - .[^.]*(N) matches hidden files excluding . and ..
    # - (N) = null glob: no error if no matches
    # - Function prevents eza from listing all files when no hidden files exist
    lh() { emulate -L zsh; local f=(.[^.]*(N)); (( ${#f} )) && eza -ld --color=auto --icons=auto "${f[@]}"; }
else
    # Fallback: standard ls with color support
    alias l='ls -lh'
    if zdotfiles_is_macos; then
        alias ls='ls -G'
        alias ll='ls -lhG'
        alias la='ls -lAhG'
        lh() { emulate -L zsh; local f=(.[^.]*(N)); (( ${#f} )) && command ls -lhG "${f[@]}"; }
    else
        alias ls='ls --color=auto'
        alias ll='ls -lh --color=auto'
        alias la='ls -lAh --color=auto'
        lh() { emulate -L zsh; local f=(.[^.]*(N)); (( ${#f} )) && command ls -lh --color=auto "${f[@]}"; }
    fi
fi

# Core utilities - keeping standard behavior for predictable output
# Use 'mkdir -pv', 'df -h', 'du -h' manually when needed

# Safe file operations - explicit interactive variants
alias cpi='cp -iv'      # Interactive copy - asks before overwrite
alias mvi='mv -iv'      # Interactive move - asks before overwrite
alias rmi='rm -Iv'      # Interactive remove - asks before delete

# ===============================
# NETWORKING TOOLS
# ===============================
# Show listening ports - runtime detection with fallbacks
# Note: macOS lsof and /proc fallback show TCP only; Linux ss/netstat show TCP and UDP
ports() {
    if zdotfiles_is_macos; then
        lsof -i -P -n | grep LISTEN
    elif (( $+commands[ss] )); then
        # LISTEN=TCP listening, UNCONN=UDP listening (connectionless)
        ss -tuln | grep -E 'LISTEN|UNCONN'
    elif (( $+commands[netstat] )); then
        netstat -tuln | grep -E 'LISTEN|UNCONN'
    elif (( $+commands[lsof] )); then
        lsof -i -P -n | grep LISTEN
    elif [[ -r /proc/net/tcp ]]; then
        # Fallback: parse /proc directly (TCP only)
        print "Proto\tLocal Address"
        awk 'NR>1 && $4=="0A" {
            split($2,a,":"); printf "tcp\t0.0.0.0:%d\n", strtonum("0x"a[2])
        }' /proc/net/tcp | sort -t: -k2 -nu
    else
        print -u2 "ports: no supported tool found"
        return 1
    fi
}

# Flush DNS cache - runtime detection
flushdns() {
    if zdotfiles_is_macos; then
        sudo dscacheutil -flushcache && sudo killall -HUP mDNSResponder
    elif (( $+commands[resolvectl] )); then
        sudo resolvectl flush-caches
    elif (( $+commands[systemd-resolve] )); then
        sudo systemd-resolve --flush-caches
    elif systemctl is-active --quiet nscd 2>/dev/null; then
        sudo nscd -i hosts
    elif systemctl is-active --quiet dnsmasq 2>/dev/null; then
        sudo systemctl restart dnsmasq
    else
        print -u2 "flushdns: no supported DNS cache found"
        return 1
    fi
}

# IP address queries (with timeout to prevent hanging)
alias ipv4='curl -s --connect-timeout 5 --max-time 10 https://ipv4.icanhazip.com'
alias ipv6='curl -s --connect-timeout 5 --max-time 10 https://ipv6.icanhazip.com'

# ===============================
# CONTAINERIZATION (Docker)
# ===============================
if zdotfiles_has_command docker; then
    # Essential docker commands
    alias d='docker'
    alias dps='docker ps'
    alias dpsa='docker ps -a'
    alias di='docker images'
    alias dex='docker exec -it'
    alias dlogs='docker logs -f'

    # Docker Compose - prefer new syntax
    alias dc='docker compose'
    alias dcup='docker compose up -d'
    alias dcupb='docker compose up -d --build'
    alias dcdown='docker compose down'
    alias dcdownrm='docker compose down --remove-orphans'
    alias dclogs='docker compose logs -f'

    # Cleanup operations
    alias dprune='docker system prune'
    alias dprune-all='docker system prune -a'
fi


# ===============================
# KUBERNETES
# ===============================
if zdotfiles_has_command kubectl; then
    alias k='kubectl'
    alias kgp='kubectl get pods'
    alias kgs='kubectl get services'
    alias kgn='kubectl get nodes'
    alias kgd='kubectl get deployments'
    alias kdesc='kubectl describe'
    alias klogs='kubectl logs -f'
    alias kexec='kubectl exec -it'
fi

# ===============================
# PYTHON PACKAGE MANAGEMENT (uv)
# ===============================
if zdotfiles_has_command uv; then
    # Core commands
    alias uvr='uv run'
    alias uvs='uv sync'

    # Dependency management
    alias uva='uv add'
    alias uvd='uv add --group dev'
    alias uvt='uv add --group test'
    alias uvrm='uv remove'

    # Testing
    alias pyt='uv run pytest'
fi

# ===============================
# SECURITY & MONITORING TOOLS
# ===============================
if zdotfiles_has_command gitleaks; then
    alias gleak='gitleaks detect --verbose'
    alias gleaks='gitleaks protect --staged --verbose'
fi


# ===============================
# AI TOOLS
# ===============================
if zdotfiles_has_command claude; then
    alias c='claude'

    # Model variants (claude<tab> to discover)
    claudeh() { claude --model haiku "$@"; }
    claudes() { claude --model sonnet "$@"; }
    claudeo() { claude --model opus "$@"; }

    # Mode variants
    claudep() { claude -p "$@"; }
    cbare() { claude --bare "$@"; }

    # Tool-restricted variants
    claudew() { claude --allowedTools "WebFetch,WebSearch" "$@"; }
    claudef() { claude --allowedTools "Glob,Grep,Read" "$@"; }
    claudet() { claude --allowedTools "Edit,Write,Bash,WebFetch,WebSearch" "$@"; }

    # Claude Code + fabric patterns (uses Claude subscription instead of API)
    # Fetch/update fabric patterns from GitHub
    _cfab_fetch_patterns() {
        local patterns_dir="$1"
        local repo_url="https://github.com/danielmiessler/fabric.git"

        (( ${+commands[git]} )) || { print -u2 "cfab: git is required for --fetch"; return 1; }

        local tmp_dir
        tmp_dir="$(mktemp -d)" || return 1

        print "Fetching fabric patterns..."
        local git_output ret=0
        if git_output=$(git clone --depth 1 --filter=blob:none --sparse \
            "$repo_url" "$tmp_dir" 2>&1 &&
           git -C "$tmp_dir" sparse-checkout init --cone 2>&1 &&
           git -C "$tmp_dir" sparse-checkout set data/patterns 2>&1); then
            mkdir -p "${patterns_dir%/*}"
            [[ -d "$patterns_dir" ]] && rm -rf "$patterns_dir"
            mv "$tmp_dir/data/patterns" "$patterns_dir"
            print "Installed $(ls "$patterns_dir" | wc -l) patterns to $patterns_dir"
        else
            print -u2 "cfab: failed to fetch patterns:"
            print -u2 "  $git_output"
            ret=1
        fi
        rm -rf "$tmp_dir"
        return $ret
    }

    # Usage: echo "text" | cfab <pattern>
    #        cfab -l [filter]  | cfab -g <pattern>  | cfab -m sonnet <pattern>
    cfab() {
        local patterns_dir="${HOME}/.config/fabric/patterns"
        local model="" pattern="" use_glow=false

        while [[ $# -gt 0 ]]; do
            case "$1" in
                -l|--list)
                    shift
                    if [[ ! -d "$patterns_dir" ]]; then
                        print -u2 "cfab: no patterns installed (run 'cfab --fetch')"
                        return 1
                    fi
                    if [[ -n "$1" && "$1" != -* ]]; then
                        ls "$patterns_dir" 2>/dev/null | grep -i "$1"
                    else
                        ls "$patterns_dir" 2>/dev/null
                    fi
                    return ;;
                --fetch)
                    _cfab_fetch_patterns "$patterns_dir"
                    return ;;
                -m|--model) model="$2"; shift 2 ;;
                -g|--glow)  use_glow=true; shift ;;
                -h|--help)
                    print "Usage: echo 'text' | cfab [-m model] [-g] <pattern>"
                    print "       cfab -l [filter]    List available patterns"
                    print "       cfab --fetch        Download/update patterns from GitHub"
                    print "Options: -m model  Claude model (haiku/sonnet/opus)"
                    print "         -g        Render output with glow"
                    return 0 ;;
                -*) print -u2 "cfab: unknown option: $1"; return 1 ;;
                *)  pattern="$1"; shift ;;
            esac
        done

        if [[ ! -d "$patterns_dir" ]]; then
            print -u2 "cfab: no patterns installed (run 'cfab --fetch')"
            return 1
        fi

        if [[ -z "$pattern" ]]; then
            print -u2 "Usage: echo 'text' | cfab [-m model] [-g] <pattern>"
            return 1
        fi

        local pattern_dir="${patterns_dir}/${pattern}"
        if [[ ! -f "${pattern_dir}/system.md" ]]; then
            print -u2 "cfab: pattern not found: $pattern"
            return 1
        fi

        local system_prompt
        system_prompt=$(<"${pattern_dir}/system.md") || return 1

        local cmd=(claude -p --no-session-persistence --system-prompt "$system_prompt")
        [[ -n "$model" ]] && cmd+=(--model "$model")

        local input=""
        [[ -f "${pattern_dir}/user.md" ]] && input=$(<"${pattern_dir}/user.md")$'\n'
        [[ ! -t 0 ]] && input+=$(cat)

        if $use_glow && (( ${+commands[glow]} )); then
            if [[ -n "$input" ]]; then
                print -r -- "$input" | "${cmd[@]}" | glow
            else
                "${cmd[@]}" | glow
            fi
        else
            if [[ -n "$input" ]]; then
                print -r -- "$input" | "${cmd[@]}"
            else
                "${cmd[@]}"
            fi
        fi
    }

fi

# ===============================
# ARCHIVE TOOLS
# ===============================
# sevenzip installs as 7zz. A function, because .zshrc removes aliases for agents.
if zdotfiles_has_command 7zz && ! zdotfiles_has_command 7z; then
    function 7z { 7zz "$@"; }
fi

# ===============================
# SYSTEM AND UTILITY
# ===============================
# his='history' - removed, conflicts with atuin
alias cls='clear'
alias reload='exec zsh'              # Restart shell (fresh state)
alias src='source "${ZDOTFILES_DIR:-$HOME/.dotfiles}/zsh/.zshrc"'  # Reload config
alias '?'='print $?'
alias path='print -l ${(s/:/)PATH}'
alias env-grep='env | grep -i'

# Process management
alias psg='ps aux | grep -v grep | grep'

# Disk usage helpers
# ducks: show directory sizes sorted by size (usage: ducks [count])
# - ./*(N) matches regular files/dirs, ./.[!.]*(N) matches hidden (excluding . and ..)
# - (N) = null glob qualifier: no error if pattern matches nothing
ducks() {
    emulate -L zsh
    du -cks ./*(N) ./.[!.]*(N) 2>/dev/null | sort -rn | head -n "${1:-15}"
}

# biggest: find largest files in current directory (usage: biggest [count])
biggest() {
    local count="${1:-5}"
    local awk_fmt='{
        size=$1; $1=""
        if (size >= 1073741824) printf "%.1fG\t%s\n", size/1073741824, $0
        else if (size >= 1048576) printf "%.1fM\t%s\n", size/1048576, $0
        else if (size >= 1024) printf "%.1fK\t%s\n", size/1024, $0
        else printf "%dB\t%s\n", size, $0
    }'
    if zdotfiles_is_macos; then
        find . -type f -print0 2>/dev/null |
            xargs -0 stat -f "%z %N" 2>/dev/null |
            sort -nr | head -n "$count" | awk "$awk_fmt"
    else
        find . -type f -printf "%s %p\n" 2>/dev/null |
            sort -nr | head -n "$count" | awk "$awk_fmt"
    fi
}

# ===============================
# OVERRIDE FUNCTIONS
# ===============================
# These functions allow users to opt-in to command overrides
# Usage: Call these functions in your local configuration

use_interactive_file_ops() {
    alias cp='cp -iv'
    alias mv='mv -iv'
    alias rm='rm -Iv'
    print "File operations are now interactive by default for the session."
    print "Use 'command cp/mv/rm' for original behavior in scripts."
}
