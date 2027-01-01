pragma ComponentBehavior: Bound
import QtQuick

// The OpenRouter panel under the right island (widget grid 1x4): balance, spending today / this month, the three
// models that cost most this month. The gear opens its page in irori Settings (key, warning level). It exists only
// while open. The host gives it the widget's width and height; the content sits at the top.
Column {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  spacing: 14

  function check() { if (api.active) st?.refresh(60 * 1000, true); }
  Component.onCompleted: check()
  Connections {
    target: root.api
    function onActiveChanged() { root.check(); }
  }

  component Txt: Text {
    font.family: root.t.font
    font.pixelSize: root.t.textMd
    color: root.t.fg
  }
  component Small: Txt {
    font.pixelSize: root.t.textSm
    color: root.t.fgDim
  }
  component Money: Txt { font.family: root.t.mono }
  component IconButton: Rectangle {
    id: ib
    property int code
    property bool usable: true
    property string tip
    signal clicked()
    width: 28; height: 28; radius: root.t.radiusSm ?? 8
    color: root.t.ink(hover.containsMouse && !root.api.feedback ? 0.09 : 0.05)
    opacity: usable ? 1 : 0.4
    Text {
      anchors.centerIn: parent
      text: String.fromCodePoint(ib.code)
      font.family: root.t.mono; font.pixelSize: root.t.iconMd; color: root.t.fg
    }
    MouseArea { id: hover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
      onClicked: if (ib.usable) ib.clicked()
      Component.onCompleted: if (root.api.feedback) root.api.feedback(hover, { tip: ib.tip }) }
  }
  // ---- Header ----
  Item {
    width: parent.width
    height: 28
    Txt {
      anchors.verticalCenter: parent.verticalCenter
      text: "OpenRouter"
      font.pixelSize: root.t.textLg; font.weight: Font.DemiBold
    }
    IconButton {
      anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
      code: 0xF0493   // cog
      tip: "Settings"
      onClicked: root.api.openSettings()
    }
  }

  // ---- Balance ----
  Column {
    visible: (root.st?.hasData ?? false)
    width: parent.width
    spacing: 8
    opacity: root.st?.error ? 0.45 : 1
    Item {
      width: parent.width
      height: balance.implicitHeight
      Txt { anchors.baseline: balance.baseline; text: "Balance"; font.weight: Font.Medium }
      Money {
        id: balance
        anchors.right: parent.right
        text: root.st?.usd(root.st.balance) ?? ""
        font.pixelSize: root.t.textDisplay; font.weight: Font.Medium
        color: root.st?.low ? root.t.danger : root.t.fg
      }
    }
    Repeater {
      model: [{ label: "Purchased", key: "purchased" }, { label: "Used", key: "used" }]
      Item {
        id: line
        required property var modelData
        width: parent.width
        height: lineLabel.implicitHeight
        Small { id: lineLabel; text: line.modelData.label }
        Small { anchors.right: parent.right; font.family: root.t.mono; text: root.st?.usd(root.st[line.modelData.key]) ?? "" }
      }
    }
  }

  // ---- Spending ----
  Column {
    visible: (root.st?.hasData ?? false) && (root.st?.hasSpend ?? false)
    width: parent.width
    spacing: 14
    opacity: root.st?.error || root.st?.spendError ? 0.45 : 1
    Row {
      id: tiles
      width: parent.width
      spacing: 8
      Repeater {
        model: [{ label: "Today", key: "today" }, { label: "This month", key: "month" }]
        Rectangle {
          id: tile
          required property var modelData
          width: (tiles.width - tiles.spacing) / 2
          height: tileCol.implicitHeight + 16
          radius: root.t.radiusMd ?? 10
          color: root.t.ink(0.05)
          Column {
            id: tileCol
            x: 10; y: 8
            spacing: 2
            Small { text: tile.modelData.label }
            Money { text: root.st?.usd(root.st[tile.modelData.key]) ?? ""; font.pixelSize: root.t.textXl; font.weight: Font.Medium }
          }
        }
      }
    }
    Column {
      visible: (root.st?.models.length ?? 0) > 0
      width: parent.width
      spacing: 10
      Txt { text: "Top models this month"; font.weight: Font.Medium }
      Repeater {
        model: root.st?.models ?? []
        Column {
          id: mod
          required property var modelData
          width: parent.width
          spacing: 4
          Item {
            width: parent.width
            height: name.implicitHeight
            Txt { id: name; width: parent.width - cost.implicitWidth - 8; elide: Text.ElideRight; text: mod.modelData.name }
            Money { id: cost; anchors.right: parent.right; text: root.st?.usd(mod.modelData.usd) ?? "" }
          }
          Rectangle {
            width: parent.width; height: 4; radius: 2
            color: root.t.ink(0.08)
            Rectangle {
              width: parent.width * Math.min(1, mod.modelData.usd / Math.max(root.st?.month ?? 0, mod.modelData.usd))
              height: parent.height; radius: 2
              color: root.t.accent
            }
          }
        }
      }
    }
  }

  // ---- Messages ----
  Txt {
    readonly property string err: root.st?.error ?? ""
    readonly property bool stale: err === "failed" && (root.st?.hasData ?? false)
    readonly property string spendErr: err ? "" : root.st?.spendError ?? ""
    visible: text !== ""
    width: parent.width
    wrapMode: Text.Wrap
    lineHeight: 1.2
    color: (err && err !== "nokey") || spendErr === "failed" ? root.t.danger : root.t.fg
    text: stale ? "Couldn't update. Values from " + Qt.formatDateTime(new Date(root.st.updatedAt), "H:mm") + "."
      : err ? root.st.problem()
      : spendErr === "management" ? "Add a management key to see spending and models."
      : spendErr === "failed" ? "Couldn't update the spending."
      : !(root.st?.hasData ?? false) && root.st?.busy ? "Loading…" : ""
  }

  // ---- Footer ----
  Rectangle { width: parent.width; height: 1; color: root.t.ink(0.06) }
  Item {
    width: parent.width
    height: 28
    Small {
      anchors.verticalCenter: parent.verticalCenter
      text: root.st?.updatedAt ? "Updated " + Qt.formatDateTime(new Date(root.st.updatedAt), "H:mm") : ""
    }
    IconButton {
      anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
      code: 0xF0450   // refresh
      tip: "Refresh"
      usable: !(root.st?.busy ?? false)
      onClicked: root.st.refresh(undefined, true)
    }
  }
}
