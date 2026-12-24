# turbinebmw.askpass

A fullscreen password dialog with a light blur behind it, used for polkit (`pkexec`), `sudo -A` and
`SSH_ASKPASS`. It shows who is asking, the exact command, and the reason the caller gave. It replaces
`omarchy.polkit`, so add `omarchy.polkit` to `disabledPlugins` in `shell.json`.

## Giving a reason

```bash
ASKPASS_REASON="Install ripgrep for code search" sudo -A pacman -S --needed ripgrep
ASKPASS_REASON="Push the fix branch" git push            # ssh prompts when there is no TTY
omarchy-elevate --reason "Restart networkd" -- systemctl restart systemd-networkd
omarchy-elevate --pkexec --reason "..." -- some-command  # the only way to attach a reason to pkexec
```

The dialog detects the agent (Claude Code, Codex, OpenCode, Gemini CLI, Pi, and others) from the
process tree. Set `ASKPASS_AGENT` to override the detected name.

## What happens on startup

`bin/askpass-install-env` keeps one managed block (`# >>> turbinebmw.askpass >>>`) in each of these
files. The block exports `SUDO_ASKPASS` and `SSH_ASKPASS` and puts `bin/` on `PATH`:

- `~/.bashrc`, placed above the non-interactive `return`
- `${ZDOTDIR:-~}/.zshrc`
- `~/.config/fish/conf.d/turbinebmw.askpass.fish`, when fish is installed

It also appends `AGENT_INSTRUCTIONS.md` to the global instruction file of each installed agent:
`~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.config/opencode/AGENTS.md`, `~/.gemini/GEMINI.md`,
`~/.pi/agent/AGENTS.md`, `~/.qwen/QWEN.md` and `~/.factory/AGENTS.md`.

The first time it touches a file, it saves a copy as `<file>.bak.askpass`. Run
`askpass-install-env --remove` to take every block back out, or `--dry-run` to preview changes.

## How it works

`omarchy-askpass` sends a JSON request with `omarchy-shell askpass request`. The answer comes back on
a FIFO in `$XDG_RUNTIME_DIR/turbinebmw-askpass/` (mode 0700). The password never appears in argv or in
a file. If the shell is not running, the helper exits 1 immediately. It also exits 1 after
`ASKPASS_TIMEOUT` seconds, which defaults to 600.

## IPC

```bash
omarchy-shell askpass preview [password|yesno|confirm|info]   # sample dialog, answer is discarded
omarchy-shell askpass cancel                                  # same as Escape
omarchy-shell askpass status
```

Code changes need `omarchy restart shell`. The plugin is `keepLoaded`, so a hot reload keeps the
running instance and the polkit agent is never dropped mid-request.
