# ===============================
# ZSH SHELL CONFIGURATION
# ===============================

# Used under "Agent Shells". Must stay above the instant prompt, which points stdin at /dev/null until
# this file has loaded.
_AGENT_SHELL=0
if [[ ! -t 0 || ! -o interactive ]]; then
  _AGENT_SHELL=1
  _CALLER_OPTIONS=(${(f)"$(unsetopt KSH_OPTION_PRINT; setopt)"})
  # Claude Code turns it off, then `source ~/.zshrc` would load no module: the loaders glob with (N).
  setopt BARE_GLOB_QUAL
fi

# ------ Powerlevel10k Instant Prompt ------
# Enable Powerlevel10k instant prompt. Should stay at the top of ~/.zshrc.
# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# ------ Base Configuration ------
# Define configuration directories with fallbacks (export for subprocesses)
export ZDOTFILES_DIR="${ZDOTFILES_DIR:-$HOME/.dotfiles}"
export ZDOTFILES_CONFIG_DIR="${ZDOTFILES_CONFIG_DIR:-$ZDOTFILES_DIR/zsh/config}"
export ZDOTFILES_MODULES_DIR="${ZDOTFILES_MODULES_DIR:-$ZDOTFILES_CONFIG_DIR/modules}"
export ZDOTFILES_LOG_LEVEL=3  # 0=silent, 1=error, 2=warn, 3=info

# ------ Load Core Helper Functions ------
# Load helpers first to make functions available to other files
if [[ -r "$ZDOTFILES_CONFIG_DIR/helpers.zsh" ]]; then
  source "$ZDOTFILES_CONFIG_DIR/helpers.zsh"
else
  echo "Error: Failed to load helper functions" >&2
  return 1
fi

# ------ Configuration Files Management ------
# Static list of configuration files to load in order
_CONFIG_FILES=(
  "exports.zsh"     # Environment variables and options
  "plugins.zsh"     # Plugin initialization
  "modules.zsh"     # Modular function and plugin system
  "keybindings.zsh" # Custom key bindings (after plugins)
  "aliases.zsh"     # Command aliases
  "local.zsh"       # Local overrides (loaded last, can override anything above)
)

# Load each config file silently (logging would break p10k instant prompt)
for _config_file in "${_CONFIG_FILES[@]}"; do
  _full_path="$ZDOTFILES_CONFIG_DIR/$_config_file"
  if [[ -r "$_full_path" ]]; then
    source "$_full_path"
  else
    # Critical errors during startup should still be visible
    echo "Warning: Could not load $_config_file" >&2
  fi
done

# ------ Agent Shells ------
# Applies to every tool that sources this file non-interactively or without a tty on stdin. Claude Code
# runs its commands with the resulting aliases, functions and options. Codex usually keeps only the
# environment (0.180.0). Tested by tests/test-agent-shell.zsh.
# - Aliases: one named `t` makes an agent's helper `t() { ... }` a parse error that stops the whole
#   command.
# - Options: agents write for bash, and the ones in exports.zsh differ from it without an error.
#   NULL_GLOB drops an unquoted `--include=*.md` or `watch?v=` URL that matches no file,
#   GLOBSTAR_SHORT makes `rm **.log` recurse. NO_NOMATCH passes an unmatched pattern on and
#   INTERACTIVE_COMMENTS ignores `# ...` in piped commands, both as bash does.
#   Claude Code then turns BARE_GLOB_QUAL off as well, so a function that uses `*(N)` needs
#   `emulate -L zsh`.
# - HISTFILE: the reset clears EXTENDED_HISTORY, and an interactive shell without it rewrites the whole
#   file without timestamps when it exits.
# - Claude Code (CLAUDECODE=1 at run time, unknown here) gets the GNU coreutils, also in a terminal that
#   inherits the variable: Apple mktemp ignores $TMPDIR and fails in the sandbox on /var/folders, BSD
#   cat and head reject -A and -q. Other terminals keep the commands: zsh cannot `time` a function,
#   and one in the background outlives `kill $!`. PATH may lack the g-tools at run time, and `$commands`
#   would cost 2 ms in every subshell.
if (( _AGENT_SHELL )); then
  unalias -a
  emulate -R zsh
  # A script that sources this file keeps its own options. zsh refuses to set some, such as `interactive`.
  setopt NO_NOMATCH INTERACTIVE_COMMENTS $_CALLER_OPTIONS 2>/dev/null || :
  unset HISTFILE _CALLER_OPTIONS
fi
if [[ $_AGENT_SHELL == 1 || -n ${CLAUDECODE-} ]] && (( $+commands[gcat] && $+commands[ghead] && $+commands[gmktemp] )); then
  function cat { if [[ -n ${CLAUDECODE-} ]] && whence -p gcat >/dev/null; then command gcat "$@"; else command cat "$@"; fi }
  function head { if [[ -n ${CLAUDECODE-} ]] && whence -p ghead >/dev/null; then command ghead "$@"; else command head "$@"; fi }
  function mktemp { if [[ -n ${CLAUDECODE-} ]] && whence -p gmktemp >/dev/null; then command gmktemp "$@"; else command mktemp "$@"; fi }
fi

# ------ WSL Path Cleanup ------
# Aggressively remove Windows paths for faster command lookups
# Windows filesystem access from WSL adds 10-100ms overhead per lookup
# NOTE: Must run AFTER plugins load (plugins might add Windows paths)
if zdotfiles_is_wsl; then
  # Keep only Linux paths, remove all /mnt/c paths
  path=(${path:#/mnt/c*})

  # Optional: Add back specific Windows tools if needed (uncomment as needed)
  # export PATH="$PATH:/mnt/c/Windows/System32"
fi

# ------ Prompt Configuration ------
# Powerlevel10k configuration
if [[ -f ~/.p10k.zsh ]]; then
  source ~/.p10k.zsh
else
  # Fallback prompt if p10k is not configured
  PROMPT='%F{blue}%n@%m:%~%f$ '
  echo "Warning: p10k configuration not found, using fallback prompt" >&2
fi
