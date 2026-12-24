// Pure helpers for the askpass service: request normalisation and labels.

var ID_RE = /^[0-9a-f]{12}$/

function str(v) {
  return v === undefined || v === null ? "" : String(v)
}

function titleFor(source, kind, prompt) {
  if (source === "polkit") return "Administrator authentication"
  if (source === "sudo") return "sudo password"
  if (kind === "yesno") return "Unknown SSH host"
  if (kind === "confirm") return "Allow use of SSH key"
  if (kind === "info") return "Security key"
  if (/passphrase/i.test(prompt)) return "SSH key passphrase"
  if (source === "ssh") return "SSH password"
  return "Password required"
}

function sourceLabel(source) {
  if (source === "polkit") return "pkexec / polkit"
  if (source === "preview") return "preview"
  return source
}

// Strip the noise sudo and ssh put around the actual question.
function cleanPrompt(prompt) {
  return str(prompt).replace(/\s+$/, "").replace(/^Sorry, try again\.\s*/i, "")
}

function askpassRequest(raw) {
  var r
  try { r = JSON.parse(raw) } catch (e) { return null }
  if (!r || !ID_RE.test(str(r.id))) return null
  var kind = ["password", "confirm", "yesno", "info"].indexOf(r.kind) >= 0 ? r.kind : "password"
  var source = str(r.source) || "askpass"
  return {
    id: str(r.id),
    source: source,
    kind: kind,
    title: titleFor(source, kind, str(r.prompt)),
    prompt: cleanPrompt(r.prompt),
    command: str(r.command),
    commandLabel: "Command",
    user: str(r.user),
    reason: str(r.reason),
    agent: str(r.agent),
    pid: parseInt(r.pid, 10) || 0,
    requester: parseInt(r.requester, 10) || 0,
    preview: !!r.preview,
    retry: false
  }
}

function polkitRequest(message, actionId, iconName, context, userName) {
  var isExec = actionId === "org.freedesktop.policykit.exec"
  var ctx = context || {}
  var command = isExec ? str(ctx.command) : ""
  if (isExec && !command) {
    var m = str(message).match(/to run [`']([^`']+)[`']/)
    if (m) command = m[1]
  }
  return {
    id: "polkit",
    source: "polkit",
    kind: "password",
    title: isExec ? "Administrator authentication" : "Authentication required",
    prompt: isExec ? "" : str(message),
    command: command || str(actionId),
    commandLabel: command ? "Command" : "Action",
    user: isExec ? (str(ctx.user) || "root") : "",
    reason: str(ctx.reason),
    agent: str(ctx.agent),
    pid: parseInt(ctx.pid, 10) || 0,
    requester: 0,
    retry: false
  }
}

function previewRequest(kind) {
  var k = ["password", "confirm", "yesno", "info"].indexOf(kind) >= 0 ? kind : "password"
  var hex = ""
  for (var i = 0; i < 12; i++) hex += Math.floor(Math.random() * 16).toString(16)
  return {
    id: hex,
    source: k === "password" ? "sudo" : "ssh",
    kind: k,
    prompt: k === "yesno"
      ? "The authenticity of host 'example.com' can't be established.\nED25519 key fingerprint is SHA256:abc123.\nAre you sure you want to continue connecting (yes/no/[fingerprint])?"
      : (k === "password" ? "[sudo] password for you:" : "Confirm user presence for key ED25519 SHA256:abc123"),
    command: k === "password" ? "pacman -S --needed ripgrep" : "ssh -T git@github.com",
    user: k === "password" ? "root" : "",
    reason: "Install ripgrep so I can search the repository quickly.",
    agent: "Claude Code",
    pid: 0,
    requester: 0,
    preview: true
  }
}

function subtitle(req) {
  if (!req) return ""
  var who = req.agent ? req.agent : "A program"
  if (req.kind === "yesno") return who + " is connecting to a host it has not seen before"
  if (req.kind === "confirm") return who + " wants to use a key from your SSH agent"
  if (req.kind === "info") return who + " is waiting on your security key"
  if (req.user) return who + " wants to run a command as " + req.user
  return who + " is asking for your password"
}

// Fullscreen overlay: no compositor slide/pop, the view fades itself.
function applyLayerRule(proc) {
  if (!proc || proc.running) return
  proc.command = ["hyprctl", "eval",
    'hl.layer_rule({ name = "turbinebmw-askpass", match = { namespace = "^turbinebmw-askpass$" }, no_anim = true, animation = "none" })']
  proc.running = true
}

if (typeof module !== "undefined") {
  module.exports = {
    askpassRequest: askpassRequest,
    polkitRequest: polkitRequest,
    previewRequest: previewRequest,
    subtitle: subtitle,
    sourceLabel: sourceLabel,
    cleanPrompt: cleanPrompt,
    titleFor: titleFor
  }
}
