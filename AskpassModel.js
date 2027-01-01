// Pure helpers for the askpass service: request normalisation and labels.

var ID_RE = /^[0-9a-f]{12}$/

function str(v) {
  return v === undefined || v === null ? "" : String(v)
}

function titleFor(source, kind, prompt) {
  if (source === "vord") return cleanPrompt(prompt) || "Vord"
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

// How long an approval can last: seconds, or "lock".
function keepOffers(keep) {
  return (Array.isArray(keep) ? keep : []).map(str).filter(function(k) {
    return k === "lock" || /^[1-9][0-9]*$/.test(k)
  }).slice(0, 9)
}

function keepText(keep) {
  if (keep === "lock") return "Until locked"
  var s = parseInt(keep, 10)
  if (s % 3600 === 0) return s === 3600 ? "1 hour" : (s / 3600) + " hours"
  return s % 60 === 0 ? (s / 60) + " min" : s + " s"
}

// What a key press asks for: "approve", "cancel", a choice of how long
// (0 once, 1.. the offers), or null. Enter and Escape work with and without
// Ctrl. `offers` is how many there are.
function keyAction(key, modifiers, offers) {
  var others = Qt.ShiftModifier | Qt.AltModifier | Qt.MetaModifier
  if (key === Qt.Key_Escape) return "cancel"
  if (key === Qt.Key_Return || key === Qt.Key_Enter) return "approve"
  if (!(modifiers & Qt.ControlModifier) || (modifiers & others) || !offers) return null
  var n = key - Qt.Key_0
  return n >= 0 && n <= offers ? n : null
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
    title: r.fake ? "Not the real sudo" : titleFor(source, kind, str(r.prompt)),
    prompt: source === "vord" ? "" : cleanPrompt(r.prompt),
    action: str(r.action),
    keep: keepOffers(r.keep),
    keepLabel: str(r.keepLabel),
    command: str(r.command),
    commandLabel: "Command",
    user: str(r.user),
    reason: str(r.reason),
    agent: str(r.agent),
    fake: !!r.fake,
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
    // Polkit names the program only. Say so, or it would look as if it ran without any.
    if (m) command = m[1] + "  (arguments unknown)"
  }
  return {
    id: "polkit",
    source: "polkit",
    kind: "password",
    title: isExec ? "Administrator authentication" : "Authentication required",
    prompt: isExec ? "" : str(message),
    action: "",
    keep: [],
    keepLabel: "",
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

// The requests other programs are told about, as one line of JSON.
function waitingLine(requests) {
  return JSON.stringify({
    requests: requests.map(function(r) {
      return {
        id: r.id, source: r.source, kind: r.kind, title: r.title, subtitle: subtitle(r), prompt: r.prompt,
        action: r.action, keep: r.keep.map(function(k) { return { value: k, label: keepText(k) } }),
        keepLabel: r.keepLabel, command: r.command, user: r.user, reason: r.reason, agent: r.agent,
        retry: !!r.retry, pid: r.requester || r.pid
      }
    })
  })
}

// An answer from another program: {"id", "ok", "value", "keep"}. The value is
// one line, as the dialog's field is.
function remoteAnswer(line) {
  var a
  try { a = JSON.parse(line) } catch (e) { return null }
  if (!a || !str(a.id) || typeof a.ok !== "boolean" || /[\r\n]/.test(str(a.value))) return null
  return { id: str(a.id), ok: a.ok, value: str(a.value), keep: str(a.keep) }
}

function randomId() {
  var hex = ""
  for (var i = 0; i < 12; i++) hex += Math.floor(Math.random() * 16).toString(16)
  return hex
}

function previewRequest(kind) {
  if (kind === "vord") {
    return Object.assign(previewRequest("password"), {
      source: "vord",
      prompt: "Vord PIN",
      command: "vord --hidden",
      user: "",
      reason: "ssh, from git wants to sign with the SSH key “GitHub”. Unlock Vord (you@example.com) to let it.",
      agent: "",
      action: "Unlock and Allow",
      keep: ["300", "900", "3600", "lock"],
      keepLabel: "Let git use “GitHub” without asking"
    })
  }
  var k = ["password", "confirm", "yesno", "info"].indexOf(kind) >= 0 ? kind : "password"
  return {
    id: randomId(),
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
  if (req.fake) return "A program that calls itself sudo wants your password. It would get the password itself. Cancel unless you know why."
  if (req.source === "vord") return req.kind === "confirm" ? "Nothing leaves the vault until you allow it" : "Your vault asks before it hands anything over"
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
    keepOffers: keepOffers,
    keepText: keepText,
    sourceLabel: sourceLabel,
    cleanPrompt: cleanPrompt,
    titleFor: titleFor,
    waitingLine: waitingLine,
    remoteAnswer: remoteAnswer,
    randomId: randomId
  }
}
