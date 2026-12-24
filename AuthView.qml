import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "AskpassModel.js" as Model

// Fullscreen, lightly blurred authentication surface for one screen. Every
// screen dims; only the primary one (focused monitor at open time) carries
// the card and takes the keyboard.
PanelWindow {
  id: win

  property var service: null
  property bool primary: false

  readonly property var req: service ? service.current : null
  readonly property bool wanted: req !== null
  readonly property var flow: service ? service.flow : null
  readonly property bool isPolkit: !!req && req.source === "polkit"
  readonly property bool isPassword: !!req && req.kind === "password"
  readonly property bool waiting: isPolkit && (!flow || !flow.isResponseRequired)
  readonly property bool checking: isPolkit && service.polkitSubmitted && waiting
  readonly property bool failed: !!service && service.failures > 0

  // How long the approval lasts: 0 for this once, or one of the offers.
  readonly property var offers: req ? req.keep : []
  property int choice: 0
  property string shownId: ""

  readonly property color fg: Commons.Color.polkit.text
  readonly property color bg: Commons.Color.polkit.background
  readonly property color accent: Commons.Color.polkit.accent
  readonly property color errorColor: Commons.Color.polkit.textError
  readonly property color muted: Util.alpha(fg, 0.55)
  readonly property int pad: Style.spacing.panelPadding
  readonly property int gap: Style.spacing.panelGap

  // 0 → hidden, 1 → shown. The surface maps transparent, the screen is
  // captured, then the blurred capture and card fade in.
  property real reveal: 0
  property bool captured: false
  property int shake: 0

  visible: wanted || reveal > 0
  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "turbinebmw-askpass"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: primary && wanted ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

  Behavior on reveal { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

  onWantedChanged: {
    if (wanted) {
      captured = false
      shot.captureSource = win.screen
      shot.captureFrame()
      revealFallback.restart()
    } else {
      reveal = 0
    }
  }

  onReqChanged: {
    // Another request joining the queue also lands here: leave what's typed
    // and picked for this one alone. Polkit's share one id, so never for them.
    var id = req ? req.id : ""
    if (id && id === shownId && !isPolkit) return
    shownId = id
    field.text = ""
    choice = 0
    if (wanted) Qt.callLater(refocus)
  }

  Connections {
    target: win.service
    function onFailuresChanged() { if (win.service.failures > 0) { field.text = ""; shakeAnim.restart() } }
  }

  onRevealChanged: if (reveal === 0 && !wanted) { shot.captureSource = null; captured = false }

  function show() {
    captured = true
    reveal = 1
    Qt.callLater(refocus)
  }

  function refocus() {
    if (!primary || !wanted) return
    if (isPassword && !waiting) field.forceActiveFocus()
    else keys.forceActiveFocus()
  }

  function primaryAction() {
    if (!req || !service) return
    var keep = choice > 0 && choice <= offers.length ? offers[choice - 1] : ""
    if (req.kind === "password") { if (!waiting) service.submit(field.text, keep); field.text = ""; return }
    if (req.kind === "yesno") { service.submit("yes", ""); return }
    if (req.kind === "confirm") { service.submit("", keep); return }
    service.cancel()
  }

  function handleKey(event) {
    var action = Model.keyAction(event.key, event.modifiers, offers.length)
    if (action === null) return
    event.accepted = true
    if (action === "cancel") service.cancel()
    else if (action === "approve") primaryAction()
    else choice = action
  }

  Timer {
    id: revealFallback
    interval: 300
    onTriggered: if (win.wanted && !win.captured) win.show()
  }

  SequentialAnimation {
    id: shakeAnim
    NumberAnimation { target: win; property: "shake"; to: -10; duration: 40; easing.type: Easing.OutQuad }
    NumberAnimation { target: win; property: "shake"; to: 10; duration: 60; easing.type: Easing.InOutQuad }
    NumberAnimation { target: win; property: "shake"; to: -5; duration: 50; easing.type: Easing.InOutQuad }
    NumberAnimation { target: win; property: "shake"; to: 0; duration: 50; easing.type: Easing.OutQuad }
  }

  // ---- backdrop ------------------------------------------------------------

  Item {
    anchors.fill: parent
    opacity: win.reveal

    ScreencopyView {
      id: shot
      anchors.fill: parent
      live: false
      paintCursor: false
      visible: false
      onHasContentChanged: if (hasContent && win.wanted && !win.captured) win.show()
    }

    MultiEffect {
      anchors.fill: parent
      source: shot
      visible: shot.hasContent
      blurEnabled: true
      blur: 0.45
      blurMax: 24
      saturation: -0.1
    }

    Rectangle {
      anchors.fill: parent
      color: Util.alpha(win.bg, 0.35)
    }
  }

  MouseArea {
    anchors.fill: parent
    enabled: win.wanted
    onClicked: win.refocus()
  }

  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) { win.handleKey(event) }
  }

  // ---- card ------------------------------------------------------------------

  BorderSurface {
    id: card
    visible: win.primary && win.req !== null
    opacity: win.reveal
    scale: 0.97 + 0.03 * win.reveal
    width: Math.min(Style.space(620), win.width - Style.gapsOut * 4)
    height: body.implicitHeight + contentTopInset + contentBottomInset
    anchors.centerIn: parent
    anchors.horizontalCenterOffset: win.shake
    radius: Style.cornerRadius
    color: win.bg
    padding: win.pad
    borderSpec: Border.surfaceSpec("polkit", win.failed ? "border-error" : "border", win.failed ? Commons.Color.polkit.borderError : Commons.Color.polkit.border, Math.max(1, Style.space(2)), "border-alpha")

    MouseArea { anchors.fill: parent; onClicked: win.refocus() }

    Column {
      id: body
      x: card.contentLeftInset
      y: card.contentTopInset
      width: card.width - card.contentLeftInset - card.contentRightInset
      spacing: win.gap

      // header
      Row {
        width: parent.width
        spacing: Style.space(14)

        Text {
          id: glyph
          text: win.req && (win.req.source === "ssh" || win.req.source === "vord") ? "󰌆" : ""
          color: win.failed ? win.errorColor : win.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.displayLarge
          width: Style.space(36)
          horizontalAlignment: Text.AlignHCenter
          anchors.verticalCenter: parent.verticalCenter
        }

        Column {
          width: parent.width - glyph.width - parent.spacing
          spacing: Style.space(3)
          anchors.verticalCenter: parent.verticalCenter

          Row {
            spacing: Style.space(8)
            Text {
              text: win.req ? win.req.title : ""
              color: win.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Rectangle {
              visible: !!win.req && win.req.agent.length > 0
              anchors.verticalCenter: parent.verticalCenter
              height: agentText.implicitHeight + Style.space(4)
              width: agentText.implicitWidth + Style.space(12)
              radius: Style.cornerRadius
              color: Util.alpha(win.accent, 0.16)
              border.width: 1
              border.color: Util.alpha(win.accent, 0.5)
              Text {
                id: agentText
                anchors.centerIn: parent
                text: win.req ? win.req.agent : ""
                color: win.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
            }
          }

          Text {
            width: parent.width
            text: Model.subtitle(win.req)
            color: win.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            wrapMode: Text.Wrap
          }
        }
      }

      // reason
      Column {
        width: parent.width
        spacing: Style.space(6)

        SectionLabel { text: "Reason" }

        Rectangle {
          width: parent.width
          height: reasonText.implicitHeight + Style.space(16)
          radius: Style.cornerRadius
          color: Util.alpha(win.fg, 0.04)

          Rectangle {
            width: Math.max(2, Style.space(3))
            height: parent.height
            color: win.req && win.req.reason ? win.accent : Util.alpha(win.fg, 0.2)
          }

          Text {
            id: reasonText
            x: Style.space(14)
            width: parent.width - Style.space(24)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: win.req && win.req.reason ? win.req.reason : "No reason was given. Set ASKPASS_REASON or use omarchy-elevate --reason."
            color: win.req && win.req.reason ? win.fg : win.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.italic: !(win.req && win.req.reason)
            wrapMode: Text.Wrap
          }
        }
      }

      // command
      Column {
        width: parent.width
        spacing: Style.space(6)

        SectionLabel { text: win.req ? win.req.commandLabel : "Command" }

        Rectangle {
          width: parent.width
          height: Math.min(cmdText.implicitHeight, Style.space(160)) + Style.space(18)
          radius: Style.cornerRadius
          color: Util.alpha(win.fg, 0.07)
          border.width: 1
          border.color: Util.alpha(win.fg, 0.12)
          clip: true

          Flickable {
            anchors.fill: parent
            anchors.margins: Style.space(9)
            contentHeight: cmdText.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            TextEdit {
              id: cmdText
              width: parent.width
              readOnly: true
              selectByMouse: true
              textFormat: TextEdit.PlainText
              text: (win.req && win.req.user && win.req.user !== "root" ? "(as " + win.req.user + ")  " : "") + (win.req ? win.req.command : "")
              color: win.fg
              selectionColor: Util.alpha(win.accent, 0.4)
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              wrapMode: TextEdit.WrapAnywhere
            }
          }
        }
      }

      // prompt (ssh host-key text, polkit message for non-exec actions, sudo prompt)
      Text {
        width: parent.width
        visible: text.length > 0
        textFormat: Text.PlainText
        text: {
          if (!win.req) return ""
          if (win.isPolkit && win.flow && win.flow.supplementaryMessage) return win.flow.supplementaryMessage
          if (win.isPolkit && win.flow && win.flow.inputPrompt && win.req.prompt.length === 0) return win.flow.inputPrompt.replace(/:\s*$/, "")
          return win.req.prompt
        }
        color: win.isPolkit && win.flow && win.flow.supplementaryIsError ? win.errorColor : win.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.Wrap
      }

      TextField {
        id: field
        width: parent.width
        visible: win.isPassword
        password: !(win.isPolkit && win.flow && win.flow.responseVisible)
        enabled: win.wanted && !win.waiting
        font.pixelSize: Style.font.subtitle
        verticalPadding: Style.space(9)
        foreground: win.failed ? win.errorColor : win.fg
        accent: win.failed ? Commons.Color.polkit.borderError : win.accent
        placeholderText: win.checking ? "Checking…" : (win.waiting ? "Waiting for authentication…" : (win.failed ? "Wrong password, try again" : "Password"))
        placeholderTextColor: win.failed ? win.errorColor : win.muted
        Keys.onPressed: function(event) { win.handleKey(event) }
      }

      // how long the approval lasts
      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: win.offers.length > 0

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: win.req ? win.req.keepLabel : ""
          color: win.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.Wrap
        }

        Row {
          id: keepRow
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: ["Just once"].concat(win.offers.map(Model.keepText))

            Column {
              id: option
              required property int index
              required property string modelData
              width: (keepRow.width - keepRow.spacing * win.offers.length) / (win.offers.length + 1)
              spacing: Style.space(3)

              Button {
                width: parent.width
                bordered: true
                selected: win.choice === option.index
                foreground: win.choice === option.index ? win.accent : win.fg
                text: option.modelData
                onClicked: { win.choice = option.index; win.refocus() }
              }

              Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "ctrl+" + option.index
                color: Util.alpha(win.fg, 0.35)
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
            }
          }
        }
      }

      // actions
      Item {
        width: parent.width
        height: buttons.implicitHeight

        Text {
          anchors.left: parent.left
          anchors.right: buttons.left
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideRight
          text: (win.req && win.req.kind === "info" ? "enter dismiss" : "ctrl+esc cancel · ctrl+enter confirm")
            + (win.req ? "   ·   " + Model.sourceLabel(win.req.source) + (win.req.pid ? " pid " + win.req.pid : "") : "")
          color: Util.alpha(win.fg, 0.35)
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Row {
          id: buttons
          anchors.right: parent.right
          spacing: Style.space(8)

          Button {
            visible: !!win.req && win.req.kind !== "info"
            bordered: true
            foreground: win.fg
            text: win.req && win.req.kind === "yesno" ? "No" : (win.req && win.req.kind === "confirm" ? "Deny" : "Cancel")
            onClicked: win.service.cancel()
          }

          Button {
            bordered: true
            selected: true
            foreground: win.accent
            enabled: !(win.isPassword && win.waiting)
            text: {
              if (!win.req) return ""
              if (win.req.action) return win.req.action
              if (win.req.kind === "yesno") return "Trust host"
              if (win.req.kind === "confirm") return "Allow"
              if (win.req.kind === "info") return "Dismiss"
              return "Authorize"
            }
            onClicked: win.primaryAction()
          }
        }
      }
    }
  }

  component SectionLabel: Text {
    color: win.muted
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
    font.capitalization: Font.AllUppercase
    font.letterSpacing: 1.2
  }
}
