pragma ComponentBehavior: Bound
import QtQuick

// Right island: a wallet and the OpenRouter balance, red at or below the warning level. A click opens the panel.
// Coming on screen reads the balance again if the last read is older than 5 minutes.
Item {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property string label: st?.hasData ? (api.vertical ? "$" + Math.round(st.balance) : st.usd(st.balance)) : ""
  readonly property color tint: st?.low ? api.theme.danger : api.theme.fg

  implicitWidth: api.vertical ? 32 : row.implicitWidth + 16
  implicitHeight: api.vertical ? (label ? 40 : 28) : 28

  onVisibleChanged: check()
  Connections {
    target: root.api
    function onActiveChanged() { root.check(); }
  }
  Component.onCompleted: check()
  function check() { if (api?.active && st) st.refresh(5 * 60 * 1000); }

  Rectangle {
    anchors.fill: parent
    radius: 9
    color: root.api.panelOpen ? root.api.theme.ink(0.07) : "transparent"
  }
  Grid {
    id: row
    anchors.centerIn: parent
    columns: root.api.vertical ? 1 : 2
    columnSpacing: 6
    rowSpacing: 2
    horizontalItemAlignment: Grid.AlignHCenter
    verticalItemAlignment: Grid.AlignVCenter
    Text {
      text: String.fromCodePoint(0xF0BDD)   // wallet-outline
      font.family: root.api.theme.mono
      font.pixelSize: root.api.theme.iconMd
      color: root.tint
    }
    Text {
      visible: root.label !== ""
      text: root.label
      font.family: root.api.theme.font
      font.pixelSize: root.api.vertical ? root.api.theme.textXs : root.api.theme.textMd
      font.weight: Font.Medium
      color: root.tint
    }
  }
}
