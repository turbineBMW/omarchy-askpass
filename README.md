# turbinebmw.askpass

A fullscreen password dialog with a light blur behind it, used for polkit (`pkexec`), `sudo -A` and
`SSH_ASKPASS`. It shows who is asking, the exact command, and the reason the caller gave. It replaces
`omarchy.polkit`, so add `omarchy.polkit` to `disabledPlugins` in `shell.json`.

## Install

```bash
omarchy plugin add https://github.com/turbineBMW/omarchy-askpass.git --enable
```

Then add `omarchy.polkit` to `disabledPlugins` in `~/.config/omarchy/shell.json` and run
`omarchy restart shell`. Update later with `omarchy plugin update turbinebmw.askpass`.

Once enabled, the plugin edits your shell startup files and the global instruction files of the
coding agents you have installed. See [What happens on startup](#what-happens-on-startup) for the
list and how to undo it.

[Vord](https://github.com/turbineBMW/Vord), a Bitwarden client, uses this dialog to unlock and to
ask before it hands over an SSH key or a login. Neither needs the other.

## Giving a reason

```bash
ASKPASS_REASON="Install ripgrep for code search" sudo -A pacman -S --needed ripgrep
ASKPASS_REASON="Push the fix branch" git push            # ssh prompts when there is no TTY
omarchy-elevate --reason "Restart networkd" -- systemctl restart systemd-networkd
omarchy-elevate --pkexec --reason "..." -- some-command  # the only way to attach a reason to pkexec
```

The dialog detects the agent (Claude Code, Codex, OpenCode, Gemini CLI, Pi, and others) from the
process tree. Set `ASKPASS_AGENT` to override the detected name.

## Keys

Enter or Ctrl+Enter approves; Escape or Ctrl+Escape cancels. When the dialog offers to let an
approval last, Ctrl+1 to Ctrl+4 pick how long (5 minutes, 15 minutes, 1 hour, until locked, for
Vord) and Ctrl+0 goes back to just once. Picking doesn't approve; Enter does.

## For programs that ask

`omarchy-askpass` reads these from its caller's environment, besides `ASKPASS_REASON`:

- `ASKPASS_ACTION`: the button's label.
- `ASKPASS_KEEP`: how long an approval can last, as seconds and `lock`, e.g. `300,900,3600,lock`.
  The choice is printed on a line of its own after the answer (`keep=300`), or not at all for just
  once. Remembering it is up to the program that asked.
- `ASKPASS_KEEP_LABEL`: the sentence above those choices.

## Answering from another program

`$XDG_RUNTIME_DIR/turbinebmw-askpass/answers.sock` lets a program you run show these requests
somewhere else and answer them. [TJ](https://github.com/turbineBMW/TJ) uses it for its phone apps.
The directory is readable only by you, like the FIFOs the dialog's own answers go through.

It speaks JSON, one object per line. On connecting, and whenever it changes, it sends what is
waiting: `{"requests": [...]}`, each with `id`, `kind` (`password`, `yesno`, `confirm` or `info`),
`title`, `subtitle`, `prompt`, `command`, `reason`, `agent`, `user`, `action`, `keep`, `keepLabel`,
`retry` and the `pid` that asked. Answer with `{"id", "ok", "value", "keep"}`: `ok` false cancels,
`value` is the password, or `yes` for `yesno`. It replies `{"answered": true}`, or false when that
request is gone.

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

## What it protects against

The dialog keeps you in charge of what programs and agents do in good faith: nothing gets root without
you seeing the command. It isn't a wall against a hostile program that already runs as you:

- It can answer requests that need no password (`confirm`, `yesno`) through the FIFO or
  `answers.sock`, as you could.
- It can ask for a password with a request of its own, and gets what you type. The reason is always
  the caller's own words.

Run programs you don't trust as another user or in a sandbox. Some tricks are caught: a `sudo` that
isn't the real one is called out, and for `pkexec` the command comes only from a real `pkexec` that
runs the program polkit names. When that isn't certain, the dialog shows the program from polkit and
says its arguments are unknown.

## Tests

```bash
tests/run
```

## IPC

```bash
omarchy-shell askpass preview [password|yesno|confirm|info|vord]   # sample dialog, answer is discarded
omarchy-shell askpass cancel                                  # same as Escape
omarchy-shell askpass status
```

Code changes need `omarchy restart shell`. The plugin is `keepLoaded`, so a hot reload keeps the
running instance and the polkit agent is never dropped mid-request.

## License

MIT. Based on Omarchy's built-in `omarchy.polkit` plugin.
