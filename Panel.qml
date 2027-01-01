pragma ComponentBehavior: Bound
import QtQuick

// The OpenRouter panel under the right island (widget grid 1x7): balance, spending today / this month,
// each workspace with its budget limit and current spend (and the limits on its keys), and the three models
// that cost most this month. The gear opens its page in irori Settings (key, warning level). It exists only
// while open. The host gives it the widget's width and height; the body scrolls inside.
Column {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  readonly property var list: st?.workspaces ?? []
  spacing: 12
  // Height of the visible children other than `skip`, plus one spacing before each.
  function restHeight(skip) {
    let h = 0;
    for (let i = 0; i < children.length; i++) {
      const c = children[i];
      if (c !== skip && c.visible && c.height > 0) h += c.height + spacing;
    }
    return h;
  }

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

  // ---- Messages ----
  Txt {
    readonly property string err: root.st?.error ?? ""
    readonly property bool stale: err === "failed" && (root.st?.hasData ?? false)
    readonly property string spendErr: err ? "" : root.st?.spendError ?? ""
    readonly property string wsErr: err ? "" : root.st?.wsError ?? ""
    visible: text !== ""
    width: parent.width
    wrapMode: Text.Wrap
    lineHeight: 1.2
    color: (err && err !== "nokey") || spendErr === "failed" || wsErr === "failed" || wsErr === "refused" ? root.t.danger : root.t.fg
    text: stale ? "Couldn't update. Values from " + Qt.formatDateTime(new Date(root.st.updatedAt), "H:mm") + "."
      : err ? root.st.problem()
      : spendErr === "management" ? "Add a management key to see spending, models and workspaces."
      : wsErr === "management" ? "Add an organization management key to see workspaces."
      : spendErr === "failed" ? "Couldn't update the spending."
      : wsErr === "failed" ? "Couldn't update the workspaces."
      : wsErr === "refused" ? "OpenRouter refused the key."
      : !(root.st?.hasData ?? false) && root.st?.busy ? "Loading…" : ""
  }

  // ---- Body ----
  Flickable {
    id: body
    width: parent.width
    height: Math.max(0, root.height - root.restHeight(body))
    contentHeight: bodyCol.height
    clip: true
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds

    Column {
      id: bodyCol
      width: body.width
      spacing: 14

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

      // ---- Spending today / this month ----
      Row {
        id: tiles
        visible: (root.st?.hasData ?? false) && (root.st?.hasSpend ?? false)
        width: parent.width
        spacing: 8
        opacity: root.st?.error || root.st?.spendError ? 0.45 : 1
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

      // ---- Workspaces ----
      Column {
        visible: (root.st?.hasWorkspaces ?? false) && root.list.length > 0
        width: parent.width
        spacing: 10
        opacity: root.st?.wsError ? 0.45 : 1
        Txt { text: "Workspaces"; font.weight: Font.Medium }
        Repeater {
          model: root.list
          Column {
            id: ws
            required property var modelData
            readonly property var budget: root.st?.workspaceBudget(modelData) ?? null
            readonly property var limits: (modelData.keys ?? []).filter(k => k.limit !== null && root.st.keyActive(k))
            width: parent.width
            spacing: 4
            Item {
              width: parent.width
              height: Math.max(wsName.implicitHeight, wsAmt.implicitHeight)
              Txt {
                id: wsName
                anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - wsAmt.width - 8
                elide: Text.ElideRight
                text: ws.modelData.name
                font.weight: Font.Medium
              }
              Money {
                id: wsAmt
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: ws.budget ? root.st.usd(ws.budget.spent) + " / " + root.st.usd(ws.budget.limit)
                                : root.st.usd(ws.modelData.today ?? 0) + " today"
                color: ws.budget && ws.budget.remaining <= 0 ? root.t.danger : root.t.fg
              }
            }
            Rectangle {
              visible: ws.budget !== null
              width: parent.width; height: 4; radius: 2
              color: root.t.ink(0.08)
              Rectangle {
                width: parent.width * (ws.budget && ws.budget.limit > 0
                  ? Math.max(0, Math.min(1, ws.budget.spent / ws.budget.limit))
                  : (ws.budget && ws.budget.spent > 0 ? 1 : 0))
                height: parent.height; radius: 2
                color: ws.budget && ws.budget.remaining <= 0 ? root.t.danger : root.t.accent
              }
            }
            Item {
              width: parent.width
              height: Math.max(wsInterval.implicitHeight, wsLeft.implicitHeight)
              Small { id: wsInterval; anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                      text: ws.budget ? ws.budget.interval : "No budget" }
              Small { id: wsLeft; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                      text: ws.budget ? (ws.budget.remaining <= 0 ? "limit reached" : root.st.usd(ws.budget.remaining) + " left") : ""
                      color: ws.budget && ws.budget.remaining <= 0 ? root.t.danger : root.t.fgDim }
            }
            Repeater {
              model: ws.limits
              Item {
                id: keyRow
                required property var modelData
                readonly property var k: modelData
                readonly property real remaining: root.st.keyLeft(k)
                width: ws.width
                height: Math.max(keyName.implicitHeight, keyRight.implicitHeight)
                Text {
                  id: keyName
                  anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - keyRight.implicitWidth - 8
                  elide: Text.ElideRight
                  text: keyRow.k.name
                  font.family: root.t.mono
                  font.pixelSize: root.t.textSm
                  color: root.t.fgDim
                }
                Row {
                  id: keyRight
                  anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                  spacing: 4
                  Small { text: keyRow.remaining <= 0 ? "limit reached" : (keyRow.k.limitReset ? keyRow.k.limitReset : "no reset") }
                  Money {
                    font.pixelSize: root.t.textSm
                    text: root.st.usd(root.st.keySpent(keyRow.k)) + " / " + root.st.usd(keyRow.k.limit)
                    color: keyRow.remaining <= 0 ? root.t.danger : root.t.fg
                  }
                }
              }
            }
          }
        }
      }

      // ---- Top models this month ----
      Column {
        visible: (root.st?.hasSpend ?? false) && (root.st?.models.length ?? 0) > 0
        width: parent.width
        spacing: 10
        opacity: root.st?.error || root.st?.spendError ? 0.45 : 1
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
