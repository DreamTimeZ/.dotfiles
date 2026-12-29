# Zsh

Modular zsh config with Powerlevel10k, Sheldon plugins, Atuin history, and fzf. `setup.sh` links `.zshrc`, `.zprofile`, `sheldon/plugins.toml`, and `config/atuin/config.toml`.

## Load Order

`.zshrc` sources `config/helpers.zsh`, then in order:

1. `exports.zsh`: environment and shell options
2. `plugins.zsh`: Sheldon plugins (`sheldon/plugins.toml`, per-tool setup in `sheldon/*.zsh`)
3. `modules.zsh`: every `modules/functions/NN-*.zsh` in numeric order, then any unprefixed `*.zsh` there
4. `keybindings.zsh`: see [Keybindings](docs/keybindings.md), or run `kb`
5. `aliases.zsh`
6. `local.zsh`: every `modules/local/*.zsh`, last, so it overrides anything above

Without an interactive terminal, which is how AI agents such as Claude Code and Codex load this config, `.zshrc` then removes all aliases and resets all shell options to zsh's defaults. Only unmatched filename patterns and comments behave as in bash. A script that sources `.zshrc` keeps the options it set itself.

## Functions

Run `zh` to browse and search every alias, function, export, and keybinding.

| Module | Commands |
| --- | --- |
| `00-core` | `notify`, `retry`, `confirm`, `mkdirp`, `scratch` |
| `05-clipboard` | `pbcopy` / `pbpaste` on Linux and WSL |
| `10-navigation` | `mkcd`, `dusage`, `ffind`, `fdir` |
| `15-network` | `ip-local`, `lan-scan`, `net-check`, `sniff`, `nscan` |
| `16-websearch` | `google`, `ghs`, `yt`, `so`, `scholar`, `semscholar`, `xarchive`, `pypi`, `npm-search`, `dockerhub` |
| `20-git` | `dirty`, `fbr`, `fgf` |
| `40-python` | `venv` |
| `45-tmux` | `dev` |
| `50-webserver` | `serve` |
| `55-media` | `compress-video` |
| `60-system` | `update`, `poweroff` (macOS), `nightly` (macOS) |
| `65-introspection` | `zh` |
| `70-services` | `ollama-start`, `ollama-stop`, `ollama-restart`, `ollama-status` |
| `75-knowledge` | `yt2note`, `ytt`, `ytc` |
| `80-colorization` | `grc` wrappers for `ping`, `dig`, `ps`, and others |

Functions that need an external tool (fzf, ffmpeg, ollama, yt-dlp, grc) are only defined when it is installed.

## Customization

Put machine-specific `.zsh` files in `config/modules/local/` (supplied by the private repo). See `example.zsh.template` there. `use_interactive_file_ops` makes `cp`, `mv`, and `rm` interactive for the session.

## Tests

Run `tests/test-update.zsh`. It tests `update` against stub tools and never calls the real brew, sudo, or softwareupdate. Its pseudo-terminal cases (color, prompt, Ctrl-C, Ctrl-Z) skip where none can be opened.

Run `tests/test-dirty.zsh` for `dirty` and `fgf`, and to check that `serve`, the terminal title and `yt2note` never run code from a request path, folder name, note or video. It also covers the other `yt2note` and `ytt` cases on a stub video, and `lan-scan` on a stub network. It works on throwaway repos in a temp dir. Its terminal title cases skip where no pseudo-terminal can be opened.

Run `tests/test-init-cache.zsh` for the init cache (`zdotfiles_source_cached`) and the message about a module that an error stopped. It works in a temp dir and never touches `~/.cache`.

Run `tests/test-nightly.zsh` for `nightly` (macOS only). It stubs `caffeinate` and `pkill`, so it never holds the Mac awake.

Run `tests/test-agent-shell.zsh` for what AI agents get from this config: no aliases, no personal options, GNU `cat`, `head` and `mktemp` for Claude Code, and functions that work whatever options the agent sets (only functions that this machine's platform loads at startup). pre-commit runs it when the config changes. Its real-terminal cases skip where no pseudo-terminal can be opened, such as in Claude Code's sandbox, so run it outside.

## Logging and Profiling

- `ZDOTFILES_LOG_LEVEL`: 0 silent, 1 error, 2 warn, 3 info. `.zprofile` sets 0, `.zshrc` sets 3.
- `hyperfine 'zsh -i -c exit' --warmup 3`: total startup time
- `zsh -c 'zmodload zsh/zprof; source ~/.zshrc >/dev/null 2>&1; zprof' | head -15`: which functions take the time
