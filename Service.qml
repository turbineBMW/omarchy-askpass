import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Polkit
import qs.Commons
import "AskpassModel.js" as Model

// One fullscreen dialog for every password prompt on the desktop:
//   - polkit (pkexec, systemctl, GUI apps) through Quickshell's PolkitAgent,
//     replacing omarchy.polkit
//   - sudo -A and ssh/ssh-add/git through bin/omarchy-askpass, which reaches
//     this service over `omarchy-shell askpass request <json>` and gets the
//     answer back on a private FIFO
// Each request shows who asked, the exact command, and the caller's reason
// (ASKPASS_REASON, or `omarchy-elevate --reason`).
Item {
  id: root

  property var shell: null

  readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "")
  readonly property string askpassBin: pluginDir + "bin/omarchy-askpass"
  readonly property string runtimeDir: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/" + Quickshell.env("UID")) + "/turbinebmw-askpass"

  // Pending sudo/ssh requests, oldest first. Polkit preempts them.
  property var queue: []
  // Requester PIDs we have already answered "ok" for: a second request from
  // the same sudo means the password was wrong.
  property var answered: ({})

  property var polkitContext: ({})
  property bool polkitSubmitted: false
  property int failures: 0
  // New for each polkit request and never the same twice, so an answer from
  // another program can't land on a later one, even after the shell restarts.
  property string polkitId: ""

  readonly property bool polkitActive: polkitAgent.isActive && !!polkitAgent.flow
  readonly property var flow: polkitAgent.flow

  readonly property var current: {
    if (polkitActive) {
      var f = polkitAgent.flow
      return Model.polkitRequest(f.message, f.actionId, f.iconName, polkitContext, Quickshell.env("USER"))
    }
    return queue.length > 0 ? queue[0] : null
  }
  readonly property bool active: current !== null

  // Snapshot the monitor at open time so the card does not jump with focus.
  property string screenName: ""

  function focusedScreen() {
    var m = Hyprland.focusedMonitor
    return m ? String(m.name) : (Quickshell.screens.length ? String(Quickshell.screens[0].name) : "")
  }

  onActiveChanged: {
    if (active) {
      screenName = focusedScreen()
      Model.applyLayerRule(hyprEval)
    }
  }
  onCurrentChanged: failures = current && current.retry ? 1 : 0

  // ---- askpass (sudo -A / ssh) ------------------------------------------

  function enqueue(raw) {
    var req = Model.askpassRequest(raw)
    if (!req) return "error: bad request"
    req.retry = !!answered[req.requester]
    var q = queue.slice()
    q.push(req)
    queue = q
    return "ok"
  }

  function drop(id) {
    var q = queue.filter(function(r) { return r.id !== id })
    if (q.length !== queue.length) queue = q
  }

  // `keep` is how long the approval lasts, one of req.keep, or "" for once.
  function reply(req, status, value, keep) {
    if (!req || req.preview) { drop(req ? req.id : ""); return }
    if (status === "ok") {
      var a = Object.assign({}, answered)
      a[req.requester] = true
      answered = a
    }
    // dd: conv=nocreat never turns a vanished FIFO into a file holding the
    // password; oflag=nonblock fails at once instead of hanging if nobody reads.
    writer.createObject(root, {
      command: ["dd", "of=" + runtimeDir + "/" + req.id + ".fifo", "conv=nocreat,notrunc", "oflag=nonblock", "status=none"],
      payload: status + "\n" + (value || "") + "\n" + (keep || "") + "\n"
    })
    drop(req.id)
  }

  Component {
    id: writer
    Process {
      property string payload: ""
      stdinEnabled: true
      running: true
      onStarted: {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
      onExited: destroy()
    }
  }

  // Requests whose askpass process died (sudo timed out, ssh finished a
  // touch prompt) are swept so their dialog does not linger.
  Timer {
    interval: 1500
    repeat: true
    running: root.queue.length > 0
    onTriggered: if (!liveness.running) {
      liveness.command = ["sh", "-c", "for p; do [ -d /proc/$p ] || echo $p; done", "sh"].concat(root.queue.map(function(r) { return String(r.pid) }))
      liveness.running = true
    }
  }

  Process {
    id: liveness
    stdout: StdioCollector {
      onStreamFinished: {
        var dead = String(text || "").split("\n").filter(function(s) { return s.length > 0 })
        if (!dead.length) return
        root.queue = root.queue.filter(function(r) { return dead.indexOf(String(r.pid)) < 0 || r.preview })
      }
    }
  }

  // ---- polkit ---------------------------------------------------------------

  PolkitAgent {
    id: polkitAgent
    path: "/org/turbinebmw/AskpassPolkitAgent"

    onAuthenticationRequestStarted: {
      root.polkitContext = ({})
      root.polkitSubmitted = false
      root.failures = 0
      root.polkitId = Model.randomId()
      if (!pkexecContext.running) root.lookUpCommand()
    }
    onIsRegisteredChanged: {
      if (isRegistered) console.log("turbinebmw.askpass polkit agent registered")
      else console.warn("turbinebmw.askpass polkit agent is not registered; is omarchy.polkit still enabled?")
    }
  }

  Connections {
    target: polkitAgent.flow
    function onAuthenticationFailed() {
      root.polkitSubmitted = false
      root.failures += 1
    }
    function onIsResponseRequiredChanged() {
      if (polkitAgent.flow && polkitAgent.flow.isResponseRequired) root.polkitSubmitted = false
    }
  }

  // Finds the command behind the current polkit request.
  function lookUpCommand() {
    if (!flow || flow.actionId !== "org.freedesktop.policykit.exec") return
    pkexecContext.request = polkitId
    pkexecContext.command = [askpassBin, "--pkexec-context", String(flow.message)]
    pkexecContext.running = true
  }

  Process {
    id: pkexecContext
    // The request it was started for. What it finds says nothing about a later one.
    property string request: ""
    onExited: if (request !== root.polkitId) Qt.callLater(root.lookUpCommand)
    stdout: StdioCollector {
      onStreamFinished: {
        if (pkexecContext.request !== root.polkitId) return
        try { root.polkitContext = JSON.parse(text) || ({}) } catch (e) { root.polkitContext = ({}) }
      }
    }
  }

  // ---- actions from the view ------------------------------------------------

  function submit(value, keep) {
    var req = current
    if (!req) return
    if (req.source === "polkit") {
      if (!flow || !flow.isResponseRequired) return
      polkitSubmitted = true
      flow.submit(value)
      return
    }
    reply(req, "ok", value, keep)
  }

  function cancel() {
    var req = current
    if (!req) return
    if (req.source === "polkit") {
      if (flow) flow.cancelAuthenticationRequest()
      return
    }
    reply(req, "cancel", "")
  }

  // ---- answers from other programs (TJ on the phone) -------------------------

  // What is waiting, for programs on the socket. A polkit request is left out
  // while its command is being looked up and while an answer is checked.
  readonly property var waiting: {
    var list = queue.slice()
    if (polkitActive && !polkitSubmitted && !pkexecContext.running)
      list.unshift(Object.assign({}, current, { id: "polkit-" + polkitId, retry: failures > 0 }))
    return list
  }
  readonly property string waitingLine: Model.waitingLine(waiting)
  onWaitingLineChanged: listeners.forEach(function(socket) { tell(socket, waitingLine) })

  property var listeners: []

  function tell(socket, line) {
    socket.write(line + "\n")
    socket.flush()
  }

  // Answers the request with this id, and only that one.
  function answerFrom(line) {
    var a = Model.remoteAnswer(line)
    var req = a ? waiting.find(function(r) { return r.id === a.id }) : null
    if (!req) return false
    if (req.source === "polkit") {
      if (!a.ok) { flow.cancelAuthenticationRequest(); return true }
      if (!flow.isResponseRequired) return false
      polkitSubmitted = true
      flow.submit(a.value)
      return true
    }
    reply(req, a.ok ? "ok" : "cancel", a.value, req.keep.indexOf(a.keep) >= 0 ? a.keep : "")
    return true
  }

  // The socket's directory must exist, and be ours alone, before it does.
  Process {
    running: true
    command: ["install", "-d", "-m", "700", root.runtimeDir]
    onExited: function(code) { if (code === 0) answers.active = true }
  }

  SocketServer {
    id: answers
    path: root.runtimeDir + "/answers.sock"
    handler: Socket {
      id: peer
      onConnectedChanged: {
        root.listeners = root.listeners.filter(function(s) { return s !== peer })
        if (!connected) return
        root.listeners = root.listeners.concat([peer])
        root.tell(peer, root.waitingLine)
      }
      parser: SplitParser {
        onRead: function(line) { root.tell(peer, JSON.stringify({ answered: root.answerFrom(line) })) }
      }
    }
  }

  // ---- startup: shell rc + agent instructions --------------------------------

  Process {
    id: installEnv
    command: [root.pluginDir + "bin/askpass-install-env"]
    stdout: StdioCollector {
      onStreamFinished: if (String(text).trim().length) console.log("turbinebmw.askpass:", String(text).trim().replace(/\n/g, "; "))
    }
    stderr: StdioCollector {
      onStreamFinished: if (String(text).trim().length) console.warn("turbinebmw.askpass install-env:", String(text).trim())
    }
  }

  Process { id: hyprEval }

  Component.onCompleted: {
    installEnv.running = true
    Model.applyLayerRule(hyprEval)
  }

  // ---- view ------------------------------------------------------------------

  Variants {
    model: Quickshell.screens
    AuthView {
      required property var modelData
      screen: modelData
      service: root
      primary: String(modelData.name) === root.screenName || Quickshell.screens.length === 1
    }
  }

  IpcHandler {
    target: "askpass"

    function request(json: string): string { return root.enqueue(json) }
    function dismiss(id: string): string { root.drop(id); return "ok" }
    // Cancel whatever the dialog is showing (same as Escape).
    function cancel(): string { root.cancel(); return "ok" }
    function status(): string {
      return JSON.stringify({ polkit: root.polkitActive, pending: root.queue.length, registered: polkitAgent.isRegistered })
    }
    // `omarchy-shell askpass preview [kind]` shows the dialog with sample data;
    // the kind "vord" has the choice of how long.
    function preview(kind: string): string {
      return root.enqueue(JSON.stringify(Model.previewRequest(kind)))
    }
  }
}
