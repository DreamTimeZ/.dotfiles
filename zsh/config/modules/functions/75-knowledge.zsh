if zdotfiles_has_command yt-dlp; then
    _yt2note_fmt_words() {
        if (( $1 >= 1000 )); then printf '%.1fk' $(( $1 / 1000.0 ))
        else print -rn -- "$1"; fi
    }

    _yt2note_cookies_args() {
        local arr_name="$1"
        if [[ -n "${YT2NOTE_COOKIES_BROWSER:-}" ]]; then
            set -A "$arr_name" --cookies-from-browser "$YT2NOTE_COOKIES_BROWSER"
        else
            set -A "$arr_name"
        fi
    }

    _yt2note_sanitize() {
        local name="$1"
        name="${name//[\/\\\\:*?\"<>|]/}"
        # A link reads what follows # as a heading of the note
        name="${${${name//C\#/C Sharp}//F\#/F Sharp}//\#/}"
        name="${name//  / }"
        while [[ "$name" == *--* ]]; do name="${name//--/-}"; done
        name="${name#"${name%%[^. ]*}"}"   # a leading dot hides the note in Obsidian
        [[ ${#name} -gt 200 ]] && name="${name:0:200}"
        local -ri max_bytes=240   # Linux allows 255, less .md and what _yt2note_defuse adds
        until () { setopt local_options no_multibyte; (( ${#1} <= max_bytes )) } "$name"; do name="${name%?}"; done
        print -r -- "${name:-Untitled}"
    }

    # Titles and captions are foreign text: without tools, instructions hidden in them can only change the answer
    _yt2note_claude() {
        local answer
        # claude prints its errors on stdout, where they would pass for an answer
        answer=$(claude -p --no-session-persistence --tools "" --strict-mcp-config --system-prompt "$1") || {
            print -ru2 -- "$answer"
            return 1
        }
        print -r -- "$answer"
    }

    _yt2note_has_traversal() {
        local p="$1"
        [[ "$p" == ".." || "$p" == "../"* || "$p" == *"/.." || "$p" == *"/../"* ]]
    }

    _yt2note_vault_tree() {
        emulate -L zsh
        local vault="${1%/}"

        local attach_dir=""
        local app_json="${vault}/.obsidian/app.json"
        if [[ -r "$app_json" ]] && zdotfiles_has_command jq; then
            attach_dir=$(jq -r '.attachmentFolderPath // empty' "$app_json" 2>/dev/null)
        fi

        local -a exclude_patterns=()
        local exclude_file="${vault}/.yt2note-exclude"
        if [[ -r "$exclude_file" ]]; then
            local _line
            while IFS= read -r _line || [[ -n "$_line" ]]; do
                _line="${_line//$'\r'/}"
                _line="${_line%%#*}"
                _line="${_line#"${_line%%[^ ]*}"}"
                _line="${_line%"${_line##*[^ ]}"}"
                _line="${_line%/}"
                [[ -n "$_line" ]] && exclude_patterns+=("$_line")
            done < "$exclude_file"
        fi

        find "$vault" -mindepth 1 -maxdepth 4 \( -name '.*' -prune \) -o -type d -print 2>/dev/null |
            sort | while IFS= read -r d; do
                local rel="${d#${vault}/}"
                [[ -n "$attach_dir" && ( "$rel" == "$attach_dir" || "$rel" == "$attach_dir/"* ) ]] && continue

                local _excluded=0 _excl=""
                for _excl in "${exclude_patterns[@]}"; do
                    if [[ "$rel" == ${~_excl} || "$rel" == ${~_excl}/* ]]; then
                        _excluded=1
                        break
                    fi
                done
                (( _excluded )) && continue

                print -r -- "${rel}/"

                local -a md_files=("$d"/*.md(N:t))
                local -i total=${#md_files}
                local -i show=$(( total < 3 ? total : 3 ))
                local -i i=1
                for (( i=1; i<=show; i++ )); do
                    print -r -- "  ${md_files[$i]}"
                done
                (( total > 3 )) && print -r -- "  ... (+$(( total - 3 )) more)"
            done
    }

    _yt2note_find_dir() {
        local vault="${1%/}" dir_tree="$2" title="$3" preview="$4" history="${5:-}"

        local placement_rules=""
        [[ -n "${YT2NOTE_PLACEMENT_PROMPT:-}" && -f "$YT2NOTE_PLACEMENT_PROMPT" ]] && \
            placement_rules=$(<"$YT2NOTE_PLACEMENT_PROMPT")

        local system_prompt
        if [[ -n "$placement_rules" ]]; then
            system_prompt="${placement_rules}

Given the vault directory tree and a note's title and preview, respond with exactly one directory path from the list. No other text."
        else
            system_prompt="Respond with exactly one directory path from the provided list. No other text."
        fi

        local user_prompt="Vault tree (directories with sample note names):
${dir_tree}

Note title: \"${title}\"
Content preview: ${preview}${history:+

Refinement history:${history}
Choose a better directory based on the latest feedback.}"

        [[ -z "$dir_tree" ]] && return 1

        local result
        result=$(print -r -- "$user_prompt" | _yt2note_claude "$system_prompt" 2>/dev/null)
        result="${result//$'\r'}"              # WSL line endings
        result="${result//\`}"
        result="${result#"${result%%[^$'\n']*}"}" # blank lines from stripped fences
        result="${result%%$'\n'*}"
        result="${result#"${result%%[^ ]*}"}"
        result="${result%"${result##*[^ ]}"}"
        result="${result#/}"
        result="${result%/}"
        # Reject path traversal early for a better UX in the refinement loop.
        if _yt2note_has_traversal "$result"; then
            zdotfiles_warn "yt2note: AI returned a path containing '..' (rejected): $result"
            return 1
        fi
        if [[ -n "$result" && -d "${vault}/${result}" ]]; then
            print -r -- "$result"
            return 0
        fi
        zdotfiles_warn "yt2note: AI returned '${result:-<empty>}' (not a valid directory)"
        return 1
    }

    _yt2note_suggest_title() {
        local original_title="$1" channel="$2" preview="$3" history="${4:-}"
        # The prompt asks the model for <=60 (soft target), 80 is the
        # enforcement tolerance.
        local -r _title_max=80

        local style_rules=""
        [[ -n "${YT2NOTE_TITLE_PROMPT:-}" && -f "$YT2NOTE_TITLE_PROMPT" ]] && \
            style_rules=$(<"$YT2NOTE_TITLE_PROMPT")

        local system_prompt
        if [[ -n "$style_rules" ]]; then
            system_prompt="${style_rules}

Output exactly the title, one line, no quotes, no commentary."
        else
            system_prompt="Suggest a short, descriptive vault note title from a YouTube video. Max 60 chars. Title Case. No clickbait, no exclamation marks, no all-caps emphasis. Preserve source language by default, but if the latest user feedback requests a different language or a translation, output the title entirely in that language. Output exactly the title, one line, no quotes, no commentary."
        fi

        local user_prompt="YouTube title: \"${original_title}\"
Channel: ${channel}
Content preview: ${preview}${history:+

Refinement history:${history}
Suggest a better title based on the latest feedback.}"

        local result
        result=$(print -r -- "$user_prompt" | _yt2note_claude "$system_prompt" 2>/dev/null)
        result="${result//$'\r'}"
        result="${result//\`}"
        # Models occasionally ignore "one line" and wrap the title in reasoning
        # (e.g. German title, then "Wait, the user wants English.", then the
        # English title). Taking the first line then captures the wrong text.
        # Pick the last line that still looks like a title (a model emits its
        # final answer last).
        local -a _result_lines
        _result_lines=("${(@f)result}")
        local _rl _rl_trim _title_line="" _title_fallback=""
        for _rl in "${_result_lines[@]}"; do
            _rl_trim="${_rl#"${_rl%%[^ ]*}"}"
            _rl_trim="${_rl_trim%"${_rl_trim##*[^ ]}"}"
            [[ -z "$_rl_trim" ]] && continue
            case "$_rl_trim" in
                *[.,:?!]|*\;) continue ;;
                \(*\)) continue ;;
            esac
            _title_fallback="$_rl_trim"
            (( ${#_rl_trim} > _title_max )) && continue
            _title_line="$_rl_trim"
        done
        result="${_title_line:-$_title_fallback}"
        result="${result#"${result%%[^ ]*}"}"
        result="${result%"${result##*[^ ]}"}"
        result="${result#\"}"
        result="${result%\"}"
        result="${result#\'}"
        result="${result%\'}"
        result="${result#"${result%%[^ ]*}"}"
        result="${result%"${result##*[^ ]}"}"

        if (( ${#result} > _title_max )); then
            zdotfiles_warn "yt2note: AI title exceeded ${_title_max} chars, truncating"
            result="${result:0:$_title_max}"
            result="${result% *}"
        fi

        if [[ -n "$result" ]]; then
            print -r -- "$result"
            return 0
        fi
        return 1
    }

    # Obsidian runs code it finds in a note: Templater's <% %> in every new one, Dataview's `$=` code and
    # dataviewjs blocks when it is opened (<code> tags count, with entities decoded). A dataview or base query
    # can load a remote image with vault text in its address. Captions, titles and the summary made from them
    # are foreign text. `&` in a fence line: Obsidian decodes entities in the block's language, so
    # dataview&#106;s runs too (measured 2026-12-29). `$=` runs only at the start of a code element, so it stays
    # after a word: a[href$=".pdf"], or "Energy: $=mc^2$" on a line without a backtick or an indent before it.
    _yt2note_defuse() {
        # What can stand before code at the start of a line: quote and list markers, `- [x]`, `[^note]:`, `[!note]-`
        local markers='(\[[!^][^]]*\]|[^A-Za-z`~]|[A-Za-z][^A-Za-z`~])*' indent=$'([[:blank:]]{4}|\t)[[:blank:]]*'
        print -r -- "${1//$'\r'/}" | LC_ALL=C sed -E -e 's/<%/< %/g' -e 's/<([cC][oO][dD][eE])/< \1/g' \
            -e '/`|(^'$markers'|'$indent')\$=/s/(^|[^A-Za-z0-9_[:blank:]])([[:blank:]]*)\$=/\1\2$ =/g' \
            -e '/^'$markers'(`{3,}[^`]*$|~{3})/{s/&/\&amp;/g;s/dataview/data-view/g;s/([`~]{3}[^A-Za-z0-9]*)(base|tasks)([^A-Za-z0-9]|$)/\1x-\2\3/;}'
    }

    _yt2note_render() {
        emulate -LR zsh   # -R: plain -L leaves bash_rematch set, which empties $match and the loop never ends
        local template="$1" title="$2" date="$3" source="$4" channel="$5" duration="$6" tags="$7" content="$8" links="$9" fileclass="${10}"

        # The caller did the title, its file name needs the same text
        local field
        for field in source channel duration content; do
            : ${(P)field::="$(_yt2note_defuse "${(P)field}")"}
        done

        content="${content#"${content%%[^$'\n']*}"}"

        # In one pass: a title that holds {{content}} would pull the captions in and join both to new code
        local note="" MATCH MBEGIN MEND
        local -a match mbegin mend
        while [[ "$template" =~ '\{\{(title|date|source|channel|duration|tags|links|fileclass|content)\}\}' ]]; do
            field=$match[1]
            note+="${template[1,MBEGIN-1]}${(P)field}"
            template="${template[MEND+1,-1]}"
        done

        print -r -- "$note$template"
    }

    # Each vault folder has a convention (Reference, Lecture, etc.). yt2note
    # must match it so notes show up in folder-scoped Bases.
    # MOCs are almost always Global and would skew the mode.
    _yt2note_detect_fileclass() {
        emulate -L zsh
        local dir="${1%/}"
        [[ -d "$dir" ]] || return 0

        local -a sibling_files=("${dir}"/*.md(N))
        (( ${#sibling_files} )) || return 0

        local -A fc_count=()
        local f fc
        for f in "${sibling_files[@]}"; do
            [[ "${f:t}" == *MOC.md ]] && continue
            fc=$(awk '
                /^---[[:space:]]*$/ {
                    if (in_fm == 0) { in_fm = 1; next }
                    else { exit }
                }
                in_fm && /^fileClass:[[:space:]]+/ {
                    sub(/^fileClass:[[:space:]]+/, "")
                    gsub(/^"|"$/, "")
                    gsub(/[[:space:]]+$/, "")
                    print
                    exit
                }
            ' "$f" 2>/dev/null)
            # Not fc_count[$fc] inside (( )): arithmetic runs a $(...) in the note's text
            [[ -n "$fc" ]] && fc_count[$fc]=$(( ${fc_count[$fc]:-0} + 1 ))
        done

        (( ${#fc_count} )) || return 0

        local key
        local -i max_count=0
        for key in ${(k)fc_count}; do
            (( ${fc_count[$key]} > max_count )) && max_count=$fc_count[$key]
        done

        local best_fc=""
        for key in ${(ok)fc_count}; do
            (( ${fc_count[$key]} == max_count )) || continue
            if [[ -z "$best_fc" || ( "$best_fc" == "Global" && "$key" != "Global" ) ]]; then
                best_fc=$key
            fi
        done
        print -r -- "$best_fc"
    }

    # yt-dlp uses "-orig" suffix for some videos (en-orig) but not others
    # (de-DE, pt-BR). It knows no language for many videos that only have the
    # uploader's captions: then any of those, if none is English.
    _yt2note_resolve_sub_lang() {
        local url="$1" lang="${2:-}"
        zdotfiles_has_command jq || {
            zdotfiles_warn "yt2note: jq not found, subtitle language detection may fail"
            return 1
        }
        local -a cookies_args
        _yt2note_cookies_args cookies_args
        if [[ -n "$lang" ]]; then
            yt-dlp "${cookies_args[@]}" -j --no-download --no-playlist "$url" 2>/dev/null | \
                jq -r --arg l "$lang" \
                '[(.automatic_captions // {}) + (.subtitles // {}) | keys[] | select(startswith($l))] | sort_by(length) | .[0] // empty' 2>/dev/null
        else
            yt-dlp "${cookies_args[@]}" -j --no-download --no-playlist "$url" 2>/dev/null | \
                jq -r '((.language | strings) // "") as $full | ($full | split("-")[0] // "") as $l |
                    (.subtitles // {}) as $own | ((.automatic_captions // {}) + $own | keys) as $all |
                    [$all[] | select(. == $full)] +
                    ([$all[] | select(startswith(if $l == "" then "en" else $l end))] | sort_by(length)) +
                    (if $l == "" then $own | keys - ["live_chat"] else [] end) | .[0] // empty' 2>/dev/null
        fi
    }

    _yt2note_download_vtt() {
        emulate -L zsh
        local url="$1" tmpdir="$2" lang="${3:-}"
        local sub_langs
        [[ -n "$lang" ]] && sub_langs="${lang}-orig,${lang}" || sub_langs='.*-orig'

        local -a cookies_args
        _yt2note_cookies_args cookies_args

        yt-dlp "${cookies_args[@]}" --write-subs --write-auto-subs --skip-download --no-playlist --sub-format vtt \
            --sub-langs "$sub_langs" -o "${tmpdir}/%(id)s.%(ext)s" "$url" >/dev/null 2>&1 || true

        local -a vtt_files=("${tmpdir}"/*.vtt(N))

        if (( ! ${#vtt_files} )); then
            local orig_key
            orig_key=$(_yt2note_resolve_sub_lang "$url" "$lang")
            if [[ -n "$orig_key" ]]; then
                yt-dlp "${cookies_args[@]}" --write-subs --write-auto-subs --skip-download --no-playlist --sub-format vtt \
                    --sub-langs "$orig_key" -o "${tmpdir}/%(id)s.%(ext)s" "$url" >/dev/null 2>&1 || true
                vtt_files=("${tmpdir}"/*.vtt(N))
            fi
        fi

        (( ${#vtt_files} )) || return 1
        local vtt=${vtt_files[1]}
        for f in "${vtt_files[@]}"; do [[ $f == *-orig.vtt ]] && { vtt=$f; break }; done
        print -r -- "$vtt"
    }

    # Separates "no captions exist" from "caption download failed": the VTT
    # helper swallows yt-dlp errors and returns only an empty result. Asks the
    # download's own language lookup, or a language miss reads as a fetch failure.
    _yt2note_has_captions() {
        zdotfiles_has_command jq || return 1
        [[ -n $(_yt2note_resolve_sub_lang "$1" "${2:-}") ]]
    }

    _yt2note_fetch_transcript() {
        emulate -L zsh
        local url="$1" lang="${3:-}"
        local -i timestamps="${2:-0}"
        local tmpdir
        tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/yt2note-vtt.XXXXXX") || return 1
        trap "rm -rf -- ${(q)tmpdir}" EXIT
        # Ctrl-C skips the EXIT trap. Not `trap ... INT` with a return: a loop around the call would go on.
        TRAPINT() { rm -rf -- "$tmpdir"; return $(( 128 + $1 )) }

        local vtt
        vtt=$(_yt2note_download_vtt "$url" "$tmpdir" "$lang") || {
            local -i asr_status
            _yt2note_timer_stop
            # Without this, the fallback below spends minutes transcribing what
            # is really an auth or network failure.
            if _yt2note_has_captions "$url" "$lang"; then
                zdotfiles_warn "yt2note: captions exist but could not be downloaded (check cookies)"
                return 1
            fi
            # Provider lives in a machine-local module, not in this repo.
            (( $+functions[_yt2note_asr_vtt] )) || return 1
            _yt2note_timer_start "yt2note: no captions, transcribing audio..."
            vtt=$(_yt2note_asr_vtt "$url" "$tmpdir")
            asr_status=$?
            _yt2note_timer_stop
            (( asr_status == 0 )) || return 1
        }

        # By cue: a line like `NOTE that`, `500` or `10:30` can be caption text. Auto captions repeat the lines
        # of the cue before, so only those are dropped, not every line that occurred before.
        awk -v timestamps=$timestamps '
            /-->/ { before = cue; cue = "\n"; in_cue = 1; split($1, start, "."); next }
            /^$/ { in_cue = 0 }
            !in_cue { next }
            {
                gsub(/<[^>]+>/, ""); gsub(/&lt;/, "<"); gsub(/&gt;/, ">")
                gsub(/&nbsp;/, " "); gsub(/&(lrm|rlm);/, ""); gsub(/&amp;/, "\\&"); gsub(/^ +| +$/, "")
                if ($0 != "" && !index(before, "\n" $0 "\n")) {
                    printf "%s", (timestamps ? "[" start[1] "] " $0 "\n" : (n ? " " : "") $0)
                    n++
                }
                cue = cue $0 "\n"
            }
            END { if (n && !timestamps) print ""; exit (n == 0) }' "$vtt"
    }

    _yt2note_timer_start() {
        _YT2NOTE_TIMER_PID=""
        [[ ${ZDOTFILES_LOG_LEVEL:-0} -lt 3 ]] && return 0
        local msg="$1"
        zmodload zsh/datetime 2>/dev/null
        _YT2NOTE_TIMER_START=$EPOCHREALTIME
        stty -echo 2>/dev/null
        printf '\033[1;34m==>\033[0m \033[1m%s %.1fs\033[0m' "$msg" $(( EPOCHREALTIME - _YT2NOTE_TIMER_START )) >&2
        {
            trap 'printf "\r\033[2K\033[1;34m==>\033[0m \033[1m%s %.1fs\033[0m\n" "$msg" $(( EPOCHREALTIME - _YT2NOTE_TIMER_START )) >&2; exit 0' TERM INT
            local _use_zselect=0
            zmodload zsh/zselect 2>/dev/null && _use_zselect=1
            while true; do
                if (( _use_zselect )); then zselect -t 10; else sleep 0.1; fi
                printf '\r\033[2K\033[1;34m==>\033[0m \033[1m%s %.1fs\033[0m' "$msg" $(( EPOCHREALTIME - _YT2NOTE_TIMER_START )) >&2
            done
        } &
        _YT2NOTE_TIMER_PID=$!
    }

    _yt2note_timer_stop() {
        [[ -z "${_YT2NOTE_TIMER_PID:-}" ]] && return 0
        kill $_YT2NOTE_TIMER_PID 2>/dev/null
        wait $_YT2NOTE_TIMER_PID 2>/dev/null
        stty echo 2>/dev/null
        _YT2NOTE_TIMER_PID=""
    }

    # `function NAME`: a reload would expand an alias of the same name (`noglob ytt`) in `ytt() {`, and that
    # syntax error drops the rest of this file.

    # Extract YouTube transcript to stdout or clipboard
    function ytt {
        local lang="" raw=0 copy=0 cookies_browser="" timestamps=0
        while [[ $# -gt 0 ]]; do
            case "$1" in
                -h|--help)
                    cat <<'EOF'
Usage: ytt [OPTIONS] URL

Extract YouTube transcript to stdout.

Options:
  -l, --lang LANG       Subtitle language (default: original)
  -r, --raw             Output raw VTT (no cleanup)
  -T, --timestamps      Prefix each line with [HH:MM:SS] (no effect with --raw)
  -c, --copy            Copy to clipboard instead of printing
  -b, --browser BROWSER Read cookies from BROWSER (firefox, chrome, brave,
                        chromium, edge, safari). Overrides YT2NOTE_COOKIES_BROWSER.
  -h, --help            Show help
EOF
                    return 0 ;;
                -l|--lang) [[ $# -lt 2 ]] && { print -u2 "ytt: $1 requires an argument"; return 1; }; lang="$2"; shift 2 ;;
                -b|--browser) [[ $# -lt 2 ]] && { print -u2 "ytt: $1 requires an argument"; return 1; }; cookies_browser="$2"; shift 2 ;;
                -r|--raw) raw=1; shift ;;
                -c|--copy) copy=1; shift ;;
                -T|--timestamps) timestamps=1; shift ;;
                -[rcT]*)
                    local flags="${1#-}"; shift
                    local i=0
                    for (( i=0; i<${#flags}; i++ )); do
                        case "${flags:$i:1}" in
                            r) set -- "-r" "$@" ;;
                            c) set -- "-c" "$@" ;;
                            T) set -- "-T" "$@" ;;
                            *) print -u2 "ytt: -${flags:$i:1} cannot be bundled (takes a value or is unknown)"; return 1 ;;
                        esac
                    done
                    ;;
                -*) print -u2 "ytt: unknown option: $1"; return 1 ;;
                *) break ;;
            esac
        done

        [[ -z "$1" ]] && { print -u2 "Usage: ytt [-l lang] [-r] [-c] [-T] [-b browser] URL"; return 1; }
        local url="$1"
        [[ -n "$cookies_browser" ]] && local YT2NOTE_COOKIES_BROWSER="$cookies_browser"

        local output
        if (( raw )); then
            local tmpdir
            tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/ytt-vtt.XXXXXX") || return 1
            trap "rm -rf -- ${(q)tmpdir}" EXIT
            setopt local_options local_traps
            TRAPINT() { rm -rf -- "$tmpdir"; return $(( 128 + $1 )) }
            local vtt
            vtt=$(_yt2note_download_vtt "$url" "$tmpdir" "$lang") || { print -u2 "ytt: no subtitles found"; return 1; }
            output=$(<"$vtt")
        else
            output=$(_yt2note_fetch_transcript "$url" "$timestamps" "$lang") || {
                print -u2 "ytt: no transcript available"; return 1
            }
        fi

        if (( copy )); then
            if ! zdotfiles_has_clipboard; then
                print -u2 "ytt: no clipboard available"
                return 1
            fi
            print -rn -- "$output" | pbcopy
            print -u2 "ytt: transcript copied to clipboard"
        else
            print -r -- "$output"
        fi
    }

    if zdotfiles_has_command claude; then

    # YouTube transcript → Claude summary to stdout
    function ytc {
        local cookies_browser="" timestamps=0
        while [[ $# -gt 0 ]]; do
            case "$1" in
                -h|--help)
                    cat <<'EOF'
Usage: ytc [OPTIONS] URL [PROMPT_FILE]

Send YouTube transcript with metadata to Claude for summarization.

Options:
  -T, --timestamps      Prefix each transcript line with [HH:MM:SS]
  -b, --browser BROWSER Read cookies from BROWSER (firefox, chrome, brave,
                        chromium, edge, safari). Overrides YT2NOTE_COOKIES_BROWSER.
  -h, --help            Show help
EOF
                    return 0 ;;
                -b|--browser) [[ $# -lt 2 ]] && { print -u2 "ytc: $1 requires an argument"; return 1; }; cookies_browser="$2"; shift 2 ;;
                -T|--timestamps) timestamps=1; shift ;;
                -*) print -u2 "ytc: unknown option: $1"; return 1 ;;
                *) break ;;
            esac
        done

        [[ -z "$1" ]] && { print -u2 "Usage: ytc [-T] [-b browser] \"URL\" [prompt_file]"; return 1; }

        local url="$1"
        local prompt_file="${2:-${YT2NOTE_PROMPT:-}}"
        [[ -n "$prompt_file" && -f "$prompt_file" ]] || {
            print -u2 "ytc: prompt file required (pass as arg or set YT2NOTE_PROMPT)"
            return 1
        }

        [[ -n "$cookies_browser" ]] && local YT2NOTE_COOKIES_BROWSER="$cookies_browser"
        local -a cookies_args
        _yt2note_cookies_args cookies_args

        local transcript
        transcript=$(_yt2note_fetch_transcript "$url" "$timestamps")
        if [[ -z "$transcript" ]]; then
            print -u2 "ytc: no transcript available"
            return 1
        fi

        local meta_err
        meta_err=$(mktemp "${TMPDIR:-/tmp}/ytc-err.XXXXXX") || return 1
        setopt local_options local_traps
        TRAPINT() { rm -f -- "$meta_err"; return $(( 128 + $1 )) }
        {
            yt-dlp "${cookies_args[@]}" --print "Title: %(title)s" --print "Channel: %(channel)s" \
                   --print "Duration: %(duration_string)s" \
                   --print "Description: %(description).300s" \
                   --no-download --no-playlist "$url" 2>"$meta_err"
            print ""
            print -r -- "$transcript"
        } | _yt2note_claude "$(<"$prompt_file")"
        local -ri claude_status=$?
        [[ -s "$meta_err" ]] && grep -E '^ERROR:' "$meta_err" >&2
        rm -f "$meta_err"
        return $claude_status
    }

    function yt2note {
        emulate -L zsh
        local -i raw=0 dry_run=0 open_after=0 title_overridden=0 raw_title=0 timestamps=0
        local dir="${YT2NOTE_DIR:-}" title="" url="" cookies_browser=""

        while [[ $# -gt 0 ]]; do
            case "$1" in
                -h|--help)
                    cat <<'EOF'
Usage: yt2note [OPTIONS] URL

Create an Obsidian note from a YouTube video with optional AI summary.

Options:
  -r, --raw                Save raw transcript, skip AI summary
  -T, --timestamps         Prefix transcript lines with [HH:MM:SS] (passed to AI in summary mode, saved verbatim with --raw)
  -d, --dir SUBDIR         Target subdirectory in vault (skip AI placement)
  -t, --title TITLE        Override note title (skip AI title suggestion)
      --raw-title          Use YouTube title verbatim (skip AI title suggestion)
  -b, --browser BROWSER    Read cookies from BROWSER (firefox, chrome, brave,
                           chromium, edge, safari). Overrides YT2NOTE_COOKIES_BROWSER.
  -n, --dry-run            Print to stdout instead of saving
  -o, --open               Open note in $EDITOR after creation
  -h, --help               Show help

Directory placement:
  Without -d, AI suggests a directory and prompts for confirmation.
  Enter to accept, 'n' to cancel, or type feedback to refine the suggestion.

fileClass:
  Detected from sibling notes in the target directory (mode, excluding *MOC.md).
  Falls back to Global if the directory has no non-MOC notes.

Environment variables:
  OBSIDIAN_VAULT           Path to vault root (required)
  YT2NOTE_PROMPT           Path to system prompt for AI summary (required unless --raw)
  YT2NOTE_PLACEMENT_PROMPT Path to placement rules for AI directory selection
  YT2NOTE_TITLE_PROMPT     Path to style rules for AI title suggestion
  YT2NOTE_TEMPLATE         Path to custom note template file
  YT2NOTE_DIR              Default subdirectory (skips AI placement)
  YT2NOTE_COOKIES_BROWSER  Browser to read cookies from (firefox, chrome, brave,
                           chromium, edge, safari). Required when YouTube serves
                           a bot challenge for unauthenticated requests.

Files:
  $OBSIDIAN_VAULT/.yt2note-exclude   Directories to hide from AI placement
                                      (one prefix per line, supports globs)
EOF
                    return 0
                    ;;
                -r|--raw) raw=1; shift ;;
                -T|--timestamps) timestamps=1; shift ;;
                -d|--dir) [[ $# -lt 2 ]] && { zdotfiles_error "yt2note: $1 requires an argument"; return 1; }; dir="$2"; shift 2 ;;
                -t|--title) [[ $# -lt 2 ]] && { zdotfiles_error "yt2note: $1 requires an argument"; return 1; }; title="$2"; title_overridden=1; shift 2 ;;
                -b|--browser) [[ $# -lt 2 ]] && { zdotfiles_error "yt2note: $1 requires an argument"; return 1; }; cookies_browser="$2"; shift 2 ;;
                -n|--dry-run) dry_run=1; shift ;;
                -o|--open) open_after=1; shift ;;
                --raw-title) raw_title=1; shift ;;
                -[rnohT]*)
                    local flags="${1#-}"; shift
                    local i=0
                    for (( i=0; i<${#flags}; i++ )); do
                        case "${flags:$i:1}" in
                            r) set -- "-r" "$@" ;;
                            n) set -- "-n" "$@" ;;
                            o) set -- "-o" "$@" ;;
                            h) set -- "-h" "$@" ;;
                            T) set -- "-T" "$@" ;;
                            *) zdotfiles_error "yt2note: -${flags:$i:1} cannot be bundled (takes a value or is unknown)"; return 1 ;;
                        esac
                    done
                    ;;
                -*) zdotfiles_error "yt2note: unknown option: $1"; return 1 ;;
                *) url="$1"; shift ;;
            esac
        done

        if [[ -z "$url" ]]; then
            zdotfiles_error "yt2note: URL required"
            return 1
        fi

        if [[ ! "$url" =~ '^https?://([a-zA-Z0-9-]+\.)?(youtube\.com|youtu\.be)/' || "$url" == */playlist\?* ]]; then
            zdotfiles_error "yt2note: not a YouTube video URL: $url"
            return 1
        fi

        if [[ -z "${OBSIDIAN_VAULT:-}" ]]; then
            zdotfiles_error "yt2note: OBSIDIAN_VAULT not set"
            return 1
        fi

        if [[ ! -d "$OBSIDIAN_VAULT" ]]; then
            zdotfiles_error "yt2note: vault not found: $OBSIDIAN_VAULT"
            return 1
        fi

        if [[ -n "$dir" ]] && _yt2note_has_traversal "$dir"; then
            zdotfiles_error "yt2note: -d/\$YT2NOTE_DIR contains '..' (refusing to write outside vault): $dir"
            return 1
        fi

        if (( ! dry_run )) && [[ -n "$dir" && ! -d "${OBSIDIAN_VAULT%/}/${dir}" ]]; then
            zdotfiles_error "yt2note: target directory not found: ${OBSIDIAN_VAULT%/}/${dir}"
            return 1
        fi

        if (( ! raw )) && [[ -z "${YT2NOTE_PROMPT:-}" || ! -f "${YT2NOTE_PROMPT:-}" ]]; then
            zdotfiles_error "yt2note: YT2NOTE_PROMPT not set or file not found (required for AI summary)"
            return 1
        fi

        setopt local_options no_monitor
        # Here, not when the file loads: a snapshot of the functions carries no modules
        zmodload zsh/datetime 2>/dev/null
        local _t0=$EPOCHREALTIME _YT2NOTE_TIMER_PID="" _YT2NOTE_TIMER_START=""
        # Not TRAPEXIT: returning a failure from it also ends the caller's loop
        trap 'stty echo 2>/dev/null' EXIT
        [[ -n "$cookies_browser" ]] && local YT2NOTE_COOKIES_BROWSER="$cookies_browser"
        local meta_raw meta_err
        meta_err=$(mktemp "${TMPDIR:-/tmp}/yt2note-err.XXXXXX") || return 1
        TRAPINT() { _yt2note_timer_stop; rm -f -- "$meta_err"; return $(( 128 + $1 )) }
        _yt2note_timer_start "yt2note: fetching metadata..."
        local -a cookies_args
        _yt2note_cookies_args cookies_args
        meta_raw=$(yt-dlp "${cookies_args[@]}" --print "%(title)s" --print "%(channel)s" --print "%(duration_string)s" --no-download --no-playlist "$url" 2>"$meta_err")
        trap - INT
        if [[ -z "$meta_raw" ]]; then
            _yt2note_timer_stop
            zdotfiles_error "yt2note: failed to fetch video metadata"
            grep -E '^ERROR:' "$meta_err" >&2
            rm -f "$meta_err"
            return 1
        fi
        rm -f "$meta_err"

        local vid_title channel duration
        { IFS= read -r vid_title; IFS= read -r channel; IFS= read -r duration; } <<< "$meta_raw"

        [[ -n "$title" ]] && vid_title="$title"
        title="$vid_title"
        _yt2note_timer_stop

        _yt2note_timer_start "yt2note: downloading transcript..."
        local transcript
        transcript=$(_yt2note_fetch_transcript "$url" "$timestamps")
        if [[ -z "$transcript" ]]; then
            _yt2note_timer_stop
            zdotfiles_warn "yt2note: no transcript available for this video"
            return 1
        fi
        _yt2note_timer_stop

        local content
        local -i _ai_ok=0
        if (( raw )); then
            content="$transcript"
        else
            local llm_input="Title: ${title}
Channel: ${channel}
Duration: ${duration}

${transcript}"
            local _sys_prompt
            _sys_prompt=$(<"$YT2NOTE_PROMPT")
            local -a _words=(${=llm_input})
            local -a _sys_words=(${=_sys_prompt})
            local -i _total_words=$(( ${#_words} + ${#_sys_words} ))
            _yt2note_timer_start "yt2note: generating summary (~$(_yt2note_fmt_words $_total_words) words)..."
            content=$(print -r -- "$llm_input" | _yt2note_claude "$_sys_prompt" 2>/dev/null)
            _yt2note_timer_stop
            if [[ -z "$content" ]]; then
                zdotfiles_warn "yt2note: AI summary failed, falling back to raw transcript"
                content="$transcript"
            else
                _ai_ok=1
            fi
        fi

        local -a _ai_tags=()
        if (( _ai_ok )); then
            local _c="$content"
            while [[ "$_c" == *$'\n' ]]; do _c="${_c%$'\n'}"; done
            local _last="${_c##*$'\n'}"
            local -a _tokens=(${=_last})
            local -i _is_tags=${#_tokens} _ti
            for (( _ti=1; _ti<=${#_tokens}; _ti++ )); do
                [[ "${_tokens[$_ti]}" =~ '^#[[:alpha:]][[:alnum:]_/.-]*$' ]] || { _is_tags=0; break }
            done
            if (( _is_tags )); then
                for (( _ti=1; _ti<=${#_tokens}; _ti++ )); do
                    _ai_tags+=("${(L)${_tokens[$_ti]#\#}}")
                done
                content="${_c%$'\n'*}"
            fi
        fi

        if (( _ai_ok && ${#_ai_tags} == 0 )); then
            zdotfiles_warn "yt2note: AI did not emit valid tags for \"${title}\", note will have only #youtube tag"
        fi

        if (( _ai_ok && ! title_overridden && ! raw_title )); then
            _yt2note_timer_start "yt2note: suggesting title..."
            local suggested_title
            suggested_title=$(_yt2note_suggest_title "$title" "$channel" "${content:0:500}") || suggested_title=""
            _yt2note_timer_stop
            [[ -n "$suggested_title" ]] && title="$suggested_title"

            if (( ! dry_run )); then
                local title_history="" title_reply manual_title new_title
                while true; do
                    printf "\n  Title: %s\n\n" "$title"
                    title_reply=""
                    while read -t 0 -k 1 2>/dev/null; do :; done
                    vared -p "  [Enter=accept / e=edit / n=cancel / feedback to refine] " title_reply
                    title_reply="${title_reply#"${title_reply%%[^ ]*}"}"
                    title_reply="${title_reply%"${title_reply##*[^ ]}"}"
                    case "$title_reply" in
                        ""|[yY]) break ;;
                        [nN]) zdotfiles_info "yt2note: cancelled"; return 0 ;;
                        e|E)
                            manual_title=""
                            vared -p "  Title: " manual_title
                            manual_title="${manual_title#"${manual_title%%[^ ]*}"}"
                            manual_title="${manual_title%"${manual_title##*[^ ]}"}"
                            if [[ -n "$manual_title" ]]; then
                                title="$manual_title"
                                break
                            fi
                            ;;
                        *)
                            title_history+="
Previously suggested: ${title}. User feedback: ${title_reply}"
                            zdotfiles_info "yt2note: refining title..."
                            new_title=$(_yt2note_suggest_title "$title" "$channel" "${content:0:500}" "$title_history") || new_title=""
                            if [[ -n "$new_title" ]]; then
                                title="$new_title"
                            else
                                zdotfiles_warn "yt2note: title refinement failed, try again"
                            fi
                            ;;
                    esac
                done
            fi
        fi

        local target_dir=""
        if [[ -n "$dir" ]]; then
            target_dir="$dir"
        elif (( ! dry_run )); then
            local vault_tree
            vault_tree=$(_yt2note_vault_tree "$OBSIDIAN_VAULT")
            if [[ -n "$vault_tree" ]]; then
                local -a _dir_words=(${=vault_tree} ${=title} ${=content:0:200})
                _yt2note_timer_start "yt2note: selecting directory (~$(_yt2note_fmt_words ${#_dir_words}) words)..."
                target_dir=$(_yt2note_find_dir "$OBSIDIAN_VAULT" "$vault_tree" "$title" "${content:0:200}") || target_dir=""
            fi
            _yt2note_timer_stop

            local refinement_history="" confirm_dir reply new_dir
            while true; do
                confirm_dir="${target_dir:-(vault root)}"
                printf "\n  Directory: %s\n\n" "$confirm_dir"
                reply=""
                while read -t 0 -k 1 2>/dev/null; do :; done
                vared -p "  [Enter=accept / n=cancel / feedback to refine] " reply
                case "$reply" in
                    "") break ;;
                    [yY]) break ;;
                    [nN]) zdotfiles_info "yt2note: cancelled"; return 0 ;;
                    *)
                        if [[ -z "$vault_tree" ]]; then
                            zdotfiles_warn "yt2note: no vault directories found, cannot refine"
                            continue
                        fi
                        refinement_history+="
Previously suggested: ${target_dir}. User feedback: ${reply}"
                        zdotfiles_info "yt2note: refining directory..."
                        new_dir=$(_yt2note_find_dir "$OBSIDIAN_VAULT" "$vault_tree" "$title" "${content:0:200}" "$refinement_history")
                        if [[ -n "$new_dir" ]]; then
                            target_dir="$new_dir"
                        else
                            zdotfiles_warn "yt2note: could not find a matching directory, try again"
                        fi
                        ;;
                esac
            done
        fi

        # Traversal backstop at the chokepoint: target_dir converges here from
        # the AI path, -d, and $YT2NOTE_DIR (env, e.g. a direnv .envrc); the last
        # two never pass the AI-path check above.
        if _yt2note_has_traversal "$target_dir"; then
            zdotfiles_error "yt2note: target directory contains '..' (refusing to write outside vault): $target_dir"
            return 1
        fi

        local vault_path="${OBSIDIAN_VAULT%/}"
        [[ -n "$target_dir" ]] && vault_path="${vault_path}/${target_dir}"

        local date
        date=$(date +%Y-%m-%d)
        local tags=$'tags:\n  - youtube'
        local _tag
        local -i _tag_count=1
        for _tag in "${_ai_tags[@]}"; do
            [[ "$_tag" == youtube ]] && continue
            (( _tag_count >= 4 )) && break
            tags+=$'\n  - '"$_tag"
            (( _tag_count++ ))
        done

        local links_yaml="links:"
        if [[ -d "$vault_path" ]]; then
            local -a _moc_files=("${vault_path}"/*MOC.md(N:t:r))
            if (( ${#_moc_files} )); then
                local _moc
                for _moc in "${_moc_files[@]}"; do
                    links_yaml+=$'\n  - "[['"$_moc"']]"'
                done
            fi
        fi

        local fileclass
        fileclass=$(_yt2note_detect_fileclass "$vault_path")
        [[ -z "$fileclass" ]] && fileclass="Global"

        local template
        if [[ -n "${YT2NOTE_TEMPLATE:-}" && -f "$YT2NOTE_TEMPLATE" ]]; then
            template=$(<"$YT2NOTE_TEMPLATE")
        else
            template='---
fileClass: {{fileclass}}
created: "{{date}}"
source: "{{source}}"
channel: "{{channel}}"
duration: "{{duration}}"
{{tags}}
{{links}}
status:
---
# {{title}}

{{content}}'
        fi

        # Canonicalize title once so H1, filename, and template all align
        title=$(_yt2note_defuse "$(_yt2note_sanitize "$title")")

        # Backslashes too: YAML turns \x24= into $= again
        local safe_channel="${${channel//\\/\\\\}//\"/\\\"}" safe_url="${${url//\\/\\\\}//\"/\\\"}"

        local note
        note=$(_yt2note_render "$template" "$title" "$date" "$safe_url" "$safe_channel" "$duration" "$tags" "$content" "$links_yaml" "$fileclass")

        if (( dry_run )); then
            print -r -- "$note"
            return 0
        fi

        local filepath="${vault_path}/${title}.md"

        if [[ -f "$filepath" ]]; then
            local _reply=""
            zdotfiles_warn "yt2note: file already exists: ${filepath#${OBSIDIAN_VAULT%/}/}"
            while read -t 0 -k 1 2>/dev/null; do :; done
            vared -p "  [Enter=overwrite / n=cancel] " _reply || { zdotfiles_error "yt2note: no answer, note kept"; return 1; }
            case "$_reply" in
                ""|[yY]) ;;
                *) zdotfiles_info "yt2note: cancelled"; return 0 ;;
            esac
        fi

        if [[ ! -d "$vault_path" ]]; then
            zdotfiles_error "yt2note: target directory not found: $vault_path"
            return 1
        fi

        print -r -- "$note" > "$filepath" || {
            zdotfiles_error "yt2note: failed to write: $filepath"
            return 1
        }

        zdotfiles_info "yt2note: saved to $filepath (total $(printf '%.1f' $(( EPOCHREALTIME - _t0 )))s)"

        if (( open_after )) && [[ -n "${EDITOR:-}" ]]; then
            "$EDITOR" "$filepath"
        fi
    }

    fi
fi
