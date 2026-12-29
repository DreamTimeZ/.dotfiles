- `zsh -i -c 'whence -w <function>'` - Confirm that a function loads. Aliases: see the header of `zsh/config/aliases.zsh`. In the Claude Code sandbox, `nice(5) failed` and `can't change option: zle` are expected noise.

## Architecture
- Karabiner-Elements rewrites `karabiner.json` in its own formatting on every settings change, so a GUI change can produce a formatting-only diff.
- Never commit machine-specific paths to the main configuration.
