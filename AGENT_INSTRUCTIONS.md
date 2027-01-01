## Privileged commands: sudo, pkexec, ssh

This machine sends every password prompt to a fullscreen dialog. The dialog shows
the user the exact command and the reason you give. The password is for sudo, pkexec or ssh only:
never run `omarchy-askpass` yourself, read its answer, or answer a prompt for the user.

- Do not run plain `sudo`. There is no TTY, so it fails. Use `sudo -A` and give a reason:
  `ASKPASS_REASON="Install ripgrep so I can search the repo" sudo -A pacman -S --needed ripgrep`
- You can also use `omarchy-elevate --reason "..." -- <command>`. Add `--pkexec` when the command
  must go through polkit. pkexec cannot pass environment variables to the dialog, so a reason for
  pkexec only appears when you call it through `omarchy-elevate --pkexec`.
- Write the reason as one specific sentence that says what the command does and why it is needed
  now. "Needed for the task" is not a reason.
- Elevate one command per prompt. Do not wrap unrelated work in `sudo -A sh -c '...'`. The user
  approves exactly what the dialog shows.
- Give a command that may prompt a long timeout, such as 10 minutes. The user may be away from the
  computer and answer from a phone.
- If the command exits non-zero with no password error, the user cancelled or denied it. Do not
  retry and do not look for another way to get the privilege. Ask the user what they want.
- `SSH_ASKPASS` is set too. When there is no TTY, ssh, git-over-ssh and ssh-add show passphrase,
  host-key and confirm prompts in the same dialog. Set `ASKPASS_REASON` on those commands as well,
  for example `ASKPASS_REASON="Push the fix branch" git push`.
- Never edit sudoers or polkit rules, cache credentials, or try to get around the dialog.
