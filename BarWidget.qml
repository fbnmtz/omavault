import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import qs.Ui as Ui

Panel {
  id: root
  moduleName: "omavault"
  ipcTarget: "omavault"
  property var vaults: []
  property var dependencies: []
  property var settings: ({encryptedRoot: "~/.local/share/omavault", mountRoot: "~/Vaults", keepassDatabase: ""})
  property string sourceDefault: "~/.local/share/omavault"
  property string mountDefault: "~/Vaults"
  property string databaseDefault: ""
  property string page: "dashboard"
  property var selectedVault: null
  property string notice: ""
  property bool busy: false
  property bool confirmRemove: false
  property string promptAction: ""
  property string requestPayload: ""
  property string pendingAction: ""
  property string scriptTitle: ""
  property string scriptPath: ""
  property string scriptContent: ""
  property string pickerTarget: ""
  readonly property color foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color installedColor: "#3f9b62"
  readonly property color missingColor: "#d94f4f"
  readonly property int mountedCount: root.vaults.filter(function(v) { return v.mounted }).length
  readonly property bool hasDependencyError: root.dependencies.some(function(d) { return !d.installed })
  readonly property string helper: {
    var u = String(Qt.resolvedUrl("omavault.py")); return u.indexOf("file://") === 0 ? u.slice(7) : u
  }
  readonly property string ecryptfsInstaller: String(Qt.resolvedUrl("scripts/install-ecryptfs.sh")).replace(/^file:\/\//, "")
  readonly property string keepassInstaller: String(Qt.resolvedUrl("scripts/install-keepassxc.sh")).replace(/^file:\/\//, "")

  function call(req) {
    if (busy) return
    busy = true; notice = "Working…"
    pendingAction = req.action || ""
    requestPayload = JSON.stringify(req)
    backend.command = ["python", helper]
    backend.running = true
  }
  function refresh() { call({action: "list"}) }
  function itemAction(action, item) { selectedVault = item; promptAction = action; page = action === "details" ? "details" : "dashboard" }
  function launch(argv) { Quickshell.execDetached(argv) }
  function inspectInstaller(title, path) {
    root.scriptTitle = title
    root.scriptPath = path
    root.scriptContent = "Loading script…"
    root.page = "script"
    Qt.callLater(function() { installerFile.reload() })
  }
  function installScript(path, label) {
    root.launch(["omarchy-launch-terminal", "bash", path])
    root.notice = label + " installer opened in a terminal"
  }
  function dependencyInstalled(name) {
    var found = root.dependencies.find(function(item) { return item.name === name })
    return found ? found.installed : false
  }
  function choosePath(target, directory, title) {
    if (pathChooser.running) return
    pickerTarget = target
    pathChooser.command = directory
      ? ["omarchy", "file", "select", "--directory", "--title", title]
      : ["omarchy", "file", "select", "--extensions", "kdbx", "--title", title]
    pathChooser.running = true
  }

  Component.onCompleted: refresh()

  FileView {
    id: installerFile
    path: root.scriptPath
    printErrors: false
    onLoaded: root.scriptContent = text()
    onLoadFailed: root.scriptContent = "Unable to read the installer script."
  }

  Process {
    id: pathChooser
    stdout: StdioCollector { id: chooserOutput; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 1) { root.pickerTarget = ""; return }
      var selected = String(chooserOutput.text || "").trim().split(/\r?\n/)[0]
      if (exitCode !== 0 || selected.length === 0 || selected.length > 4096 || selected.charAt(0) !== "/" || selected.indexOf("\u0000") >= 0) {
        root.notice = "Could not read the selected path"
      } else if (root.pickerTarget === "source") root.sourceDefault = selected
      else if (root.pickerTarget === "mount") root.mountDefault = selected
      else if (root.pickerTarget === "database") root.databaseDefault = selected
      root.pickerTarget = ""
    }
  }

  Process {
    id: backend
    stdinEnabled: true
    stdout: StdioCollector { id: resultCollector; waitForEnd: true }
    stderr: StdioCollector { id: errorCollector; waitForEnd: true }
    onStarted: { write(root.requestPayload + "\n"); root.requestPayload = ""; stdinEnabled = false }
    onExited: function(code) {
      root.busy = false
      var raw = resultCollector.text.trim()
      try {
        var result = JSON.parse(raw)
        if (!result.ok) root.notice = result.error || "Operation failed"
        else {
          root.notice = result.message || "Ready"
          if (result.vaults) {
            root.vaults = result.vaults
            if (root.selectedVault) {
              var updated = result.vaults.find(function(x) { return x.id === root.selectedVault.id })
              if (updated) root.selectedVault = updated
            }
          }
          if (result.dependencies) root.dependencies = result.dependencies
          if (result.settings) {
            root.settings = result.settings
            root.sourceDefault = result.settings.encryptedRoot || ""
            root.mountDefault = result.settings.mountRoot || ""
            root.databaseDefault = result.settings.keepassDatabase || ""
          }
        }
      } catch (e) { root.notice = errorCollector.text || "Could not read helper response" }
      if (root.promptAction === "refresh") root.promptAction = ""
      if (root.pendingAction !== "list" && root.pendingAction !== "dependencies") root.refresh()
    }
  }

  function startMount(item) {
    selectedVault = item
    if (item.keepassEntry) page = "unlock"
    else page = "secret"
  }
  function submitSecret() {
    if (!secretField.text) { notice = "Enter the vault passphrase"; return }
    var value = secretField.text; secretField.text = ""; page = "dashboard"
    call({action: "mount", id: selectedVault.id, secret: value})
  }
  function submitKeePass() {
    if (!masterField.text) { notice = "Enter the KeePassXC master password"; return }
    var value = masterField.text; masterField.text = ""; page = "dashboard"
    call({action: "mount_keepass", id: selectedVault.id, database: dbField.text, entry: entryField.text || selectedVault.keepassEntry, masterPassword: value})
  }
  function createVault() {
    var secret = createSecret.text
    createSecret.text = ""
    page = "dashboard"
    call({action: "create", name: nameField.text, source: sourceField.text, mountPoint: mountField.text, keepassEntry: createEntry.text, secret: secret})
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.statusSlot
    text: root.hasDependencyError ? "󰯄" : (root.mountedCount > 0 ? "󰌾" : "󰌿")
    tooltipText: root.vaults.length === 0 ? "OmaVault · no vaults" : "OmaVault · " + root.mountedCount + "/" + root.vaults.length + " mounted · " + root.vaults.filter(function(x) { return x.mounted }).map(function(x) { return x.name }).join(", ")
    onPressed: function(code) { root.toggle(); root.refresh() }
  }

  KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    contentWidth: Style.space(520)
    contentHeight: popup.fittedContentHeight(popup.loadedContentHeight, Style.space(760))
    content: Rectangle {
      color: "transparent"
      implicitWidth: Style.space(520); implicitHeight: Style.space(760)
      Column {
        anchors.fill: parent; anchors.margins: Style.space(18); spacing: Style.space(12)
        RowLayout {
          width: parent.width
          spacing: Style.space(10)
          Text {
            Layout.alignment: Qt.AlignVCenter
            textFormat: Text.PlainText; text: "󰌾"
            color: root.hasDependencyError ? Commons.Color.urgent : Commons.Color.accent
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.title
          }
          ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            Text { text: "OmaVault"; color: root.foreground; font.pixelSize: Style.font.title; font.bold: true }
            Text { text: "LOCAL SHELL PLUGIN · ECRYPTFS"; color: Qt.darker(root.foreground, 1.35); font.pixelSize: Style.font.caption; font.letterSpacing: 0.8 }
          }
          Item { Layout.fillWidth: true; height: 1 }
          Ui.BorderSurface {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: mountedLabel.implicitWidth + Style.space(12)
            implicitHeight: mountedLabel.implicitHeight + Style.space(8)
            radius: Style.cornerRadius; color: "transparent"
            borderSpec: Border.controlSpec("normal", root.foreground, root.mountedCount ? Commons.Color.accent : root.foreground)
            Text { id: mountedLabel; anchors.centerIn: parent; text: root.mountedCount + " MOUNTED"; color: root.mountedCount ? Commons.Color.accent : root.foreground; font.pixelSize: Style.font.caption; font.bold: true }
          }
        }
        RowLayout {
          width: parent.width
          spacing: Style.space(6)
          Ui.Button {
            Layout.preferredWidth: implicitWidth
            text: "Vaults"; iconText: "󰌾"; selected: root.page === "dashboard"
            foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
            fontSize: Style.font.bodySmall; iconSize: Style.font.body
            onClicked: root.page = "dashboard"
          }
          Ui.Button {
            Layout.preferredWidth: implicitWidth
            text: "Settings"; iconText: "󰒓"; selected: root.page === "settings" || root.page === "script"
            foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
            fontSize: Style.font.bodySmall; iconSize: Style.font.body
            onClicked: { root.page = "settings"; root.call({action:"dependencies"}) }
          }
          Item { Layout.fillWidth: true; height: 1 }
          Ui.PanelActionButton {
            Layout.preferredWidth: implicitWidth
            iconText: "󰑐"; tooltipText: "Refresh vault status"
            foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
            onClicked: root.refresh()
          }
        }
        Ui.PanelSeparator { width: parent.width; foreground: root.foreground }
        Ui.BorderSurface {
          visible: root.notice !== "" && root.notice !== "Ready"
          width: parent.width; implicitHeight: statusLabel.implicitHeight + Style.space(12)
          radius: Style.cornerRadius
          color: Style.controlFill(false, false, root.foreground, root.notice.toLowerCase().indexOf("fail") >= 0 ? Commons.Color.urgent : Commons.Color.accent)
          borderSpec: Border.controlSpec("normal", root.foreground, root.notice.toLowerCase().indexOf("fail") >= 0 ? Commons.Color.urgent : Commons.Color.accent)
          Text {
            id: statusLabel; anchors.left: parent.left; anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter; anchors.margins: Style.space(8)
            textFormat: Text.PlainText; text: (root.busy ? "󰑐  " : "󰄬  ") + root.notice
            color: root.foreground; font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.bodySmall; elide: Text.ElideRight
          }
        }
        Flickable {
          width: parent.width; height: parent.height - Style.space(58); contentWidth: width
          contentHeight: root.page === "dashboard" ? body.implicitHeight
            : root.page === "settings" ? settingsBody.implicitHeight
            : root.page === "script" ? scriptBody.implicitHeight
            : root.page === "create" ? createBody.implicitHeight
            : root.page === "secret" ? secretBody.implicitHeight
            : root.page === "unlock" ? unlockBody.implicitHeight : detailsBody.implicitHeight
          clip: true
          Column {
            id: body; width: parent.width; spacing: Style.space(10)
            visible: root.page === "dashboard"
            Ui.PanelSectionHeader { text: "YOUR VAULTS"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Ui.Button {
              text: "Create encrypted folder"; iconText: "󰝰"; foreground: root.foreground
              fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
              bordered: true; active: true
              onClicked: { root.page = "create"; nameField.text = ""; sourceField.text = root.settings.encryptedRoot + "/Personal.enc"; mountField.text = root.settings.mountRoot + "/Personal" }
            }
            Repeater {
              model: root.vaults
              delegate: Ui.BorderSurface {
                required property var modelData
                width: body.width; height: cardCol.implicitHeight + Style.space(24)
                radius: Style.cornerRadius
                color: Style.controlFill(false, false, root.foreground, Commons.Color.accent)
                borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                leftPadding: Style.space(12); rightPadding: Style.space(12)
                topPadding: Style.space(10); bottomPadding: Style.space(10)
                Column {
                  id: cardCol
                  anchors.left: parent.left; anchors.right: parent.right
                  anchors.top: parent.top; anchors.margins: Style.space(12)
                  spacing: Style.space(8)
                  Row {
                    width: parent.width
                    spacing: Style.space(8)
                    Text {
                      textFormat: Text.PlainText; text: modelData.mounted ? "󰌾" : "󰌿"
                      color: modelData.mounted ? Commons.Color.accent : Qt.darker(root.foreground, 1.3)
                      font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.subtitle
                    }
                    Column {
                      width: parent.width - Style.space(156); spacing: Style.space(2)
                      Text { textFormat: Text.PlainText; text: modelData.name; color: root.foreground; font.bold: true; font.pixelSize: Style.font.body }
                      Text { textFormat: Text.PlainText; text: modelData.mountPoint; color: Qt.darker(root.foreground, 1.35); font.pixelSize: Style.font.caption; elide: Text.ElideMiddle; width: parent.width }
                    }
                    Item { width: 1; height: 1 }
                    Ui.BorderSurface {
                      implicitWidth: statusText.implicitWidth + Style.space(14); implicitHeight: statusText.implicitHeight + Style.space(8)
                      radius: Style.cornerRadius; color: "transparent"
                      borderSpec: Border.controlSpec("normal", modelData.mounted ? Commons.Color.accent : root.foreground, modelData.mounted ? Commons.Color.accent : root.foreground)
                      Text { id: statusText; anchors.centerIn: parent; textFormat: Text.PlainText; text: modelData.mounted ? "MOUNTED" : "OFFLINE"; color: modelData.mounted ? Commons.Color.accent : Qt.darker(root.foreground, 1.2); font.pixelSize: Style.font.caption; font.bold: true }
                    }
                  }
                  Text { width: parent.width; text: "󰉋  " + modelData.source; color: Qt.darker(root.foreground, 1.2); textFormat: Text.PlainText; font.pixelSize: Style.font.caption; elide: Text.ElideMiddle }
                  Row {
                    spacing: Style.space(7)
                    Ui.Button {
                      text: modelData.mounted ? "Unmount" : "Mount"; iconText: modelData.mounted ? "󰌿" : "󰌾"
                      foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                      fontSize: Style.font.bodySmall; iconSize: Style.font.body; bordered: true
                      onClicked: modelData.mounted ? root.call({action:"unmount", id:modelData.id}) : root.startMount(modelData)
                    }
                    Ui.Button {
                      visible: modelData.mounted; text: "Open"; iconText: "󰉋"
                      foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                      fontSize: Style.font.bodySmall; iconSize: Style.font.body; bordered: true
                      onClicked: root.launch(["uwsm-app", "--", "nautilus", modelData.mountPoint])
                    }
                    Ui.Button {
                      text: "Details"; iconText: "󰋼"; foreground: root.foreground
                      fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                      fontSize: Style.font.bodySmall; iconSize: Style.font.body; bordered: true
                      onClicked: { root.selectedVault = modelData; root.page = "details" }
                    }
                  }
                }
              }
            }
            Ui.BorderSurface {
              visible: root.vaults.length === 0; width: body.width; height: Style.space(120)
              radius: Style.cornerRadius; color: Style.controlFill(false, false, root.foreground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
              Column {
                anchors.centerIn: parent; spacing: Style.space(6)
                Text { text: "󰌿"; color: Qt.darker(root.foreground, 1.2); font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.display; anchors.horizontalCenter: parent.horizontalCenter }
                Text { text: "No encrypted folders yet"; color: root.foreground; font.bold: true; anchors.horizontalCenter: parent.horizontalCenter }
                Text { text: "Create one to get started"; color: Qt.darker(root.foreground, 1.3); font.pixelSize: Style.font.bodySmall; anchors.horizontalCenter: parent.horizontalCenter }
              }
            }
          }
          Column {
            id: createBody
            visible: root.page === "create"; width: parent.width; spacing: Style.space(9)
            Ui.PanelSectionHeader { text: "NEW ENCRYPTED FOLDER"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { text: "Name"; color: Commons.Color.popups.text }
            Ui.TextField { id: nameField; width: parent.width; placeholderText: "Personal" }
            Text { text: "Encrypted source directory"; color: Commons.Color.popups.text }
            Ui.TextField { id: sourceField; width: parent.width; text: "~/.local/share/omavault/Personal.enc" }
            Text { text: "Mount point"; color: Commons.Color.popups.text }
            Ui.TextField { id: mountField; width: parent.width; text: "~/Vaults/Personal" }
            Text { text: "Choose an eCryptfs passphrase (required; it is not saved here)"; color: Commons.Color.popups.text; wrapMode: Text.Wrap }
            Ui.TextField { id: createSecret; width: parent.width; password: true; placeholderText: "Passphrase" }
            Text { text: "Optional KeePassXC entry title/path (create the entry in KeePassXC first)"; color: Commons.Color.popups.text; wrapMode: Text.Wrap }
            Ui.TextField { id: createEntry; width: parent.width; placeholderText: "Personal/eCryptfs" }
            Row {
              spacing: Style.space(8)
              Ui.Button { text: "Create vault"; iconText: "󰝰"; active: true; bordered: true; foreground: root.foreground; onClicked: root.createVault() }
              Ui.Button { text: "Cancel"; bordered: true; foreground: root.foreground; onClicked: root.page = "dashboard" }
            }
          }
          Column {
            id: secretBody
            visible: root.page === "secret"; width: parent.width; spacing: Style.space(10)
            Ui.PanelSectionHeader { text: "UNLOCK VAULT"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { text: "Enter the passphrase for " + (root.selectedVault ? root.selectedVault.name : "this vault"); color: root.foreground; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            Ui.TextField { id: secretField; width: parent.width; password: true; placeholderText: "eCryptfs passphrase" }
            Row {
              spacing: 8
              Ui.Button { text: "Mount vault"; iconText: "󰌾"; active: true; bordered: true; foreground: root.foreground; onClicked: root.submitSecret() }
              Ui.Button { text: "Cancel"; bordered: true; foreground: root.foreground; onClicked: root.page = "dashboard" }
            }
          }
          Column {
            id: unlockBody
            visible: root.page === "unlock"; width: parent.width; spacing: Style.space(9)
            Ui.PanelSectionHeader { text: "KEEPASSXC RECOVERY"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { text: "Unlock " + (root.selectedVault ? root.selectedVault.name : "vault") + " using its linked entry."; color: root.foreground; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            Ui.TextField { id: dbField; width: parent.width; text: root.settings.keepassDatabase; placeholderText: "Database path" }
            Ui.TextField { id: entryField; width: parent.width; text: root.selectedVault ? root.selectedVault.keepassEntry : ""; placeholderText: "Entry title or group/path" }
            Ui.TextField { id: masterField; width: parent.width; password: true; placeholderText: "KeePassXC master password" }
            Row {
              spacing: 8
              Ui.Button { text: "Unlock and mount"; iconText: "󰌾"; active: true; bordered: true; foreground: root.foreground; onClicked: root.submitKeePass() }
              Ui.Button { text: "Use passphrase"; bordered: true; foreground: root.foreground; onClicked: root.page = "secret" }
            }
          }
          Column {
            id: detailsBody
            visible: root.page === "details" && root.selectedVault !== null; width: parent.width; spacing: Style.space(9)
            Ui.PanelSectionHeader { text: "VAULT DETAILS"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { width: parent.width; text: root.selectedVault ? "Name: " + root.selectedVault.name + "\nEncrypted source: " + root.selectedVault.source + "\nMount point: " + root.selectedVault.mountPoint + "\nStatus: " + (root.selectedVault.mounted ? "Mounted" : "Unmounted") + "\nApproximate use: " + (root.selectedVault.mounted ? (root.selectedVault.usageApprox + " bytes, capped scan") : "Unavailable while unmounted") + "\nOptions: " + root.selectedVault.options + "\nKeePassXC entry: " + (root.selectedVault.keepassEntry || "Not linked") : ""; color: root.foreground; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere }
            Text { text: "eCryptfs encryption initializes on first mount."; color: Commons.Color.popups.text; wrapMode: Text.Wrap }
            Ui.TextField { id: editMount; width: parent.width; text: root.selectedVault ? root.selectedVault.mountPoint : ""; placeholderText: "Mount point" }
            Ui.TextField { id: editEntry; width: parent.width; text: root.selectedVault ? root.selectedVault.keepassEntry : ""; placeholderText: "KeePassXC entry (optional)" }
            Row {
              spacing: 8
              Ui.Button { text: "Save changes"; iconText: "󰆓"; bordered: true; foreground: root.foreground; onClicked: root.call({action:"edit", id:root.selectedVault.id, mountPoint:editMount.text, keepassEntry:editEntry.text}) }
              Ui.Button { text: root.selectedVault && root.selectedVault.mounted ? "Unmount" : "Mount"; iconText: root.selectedVault && root.selectedVault.mounted ? "󰌿" : "󰌾"; active: true; bordered: true; foreground: root.foreground; onClicked: root.selectedVault.mounted ? root.call({action:"unmount", id:root.selectedVault.id}) : root.startMount(root.selectedVault) }
            }
            Text { text: "Removing only forgets this folder in OmaVault. It does not erase encrypted or mounted data."; color: Commons.Color.popups.text; wrapMode: Text.Wrap }
            Row {
              spacing: 8
              Ui.Button { text: root.confirmRemove ? "Confirm removal" : "Forget vault"; iconText: "󰆴"; accent: Commons.Color.urgent; bordered: true; foreground: root.foreground; onClicked: { if (root.confirmRemove) { root.confirmRemove = false; root.call({action:"remove", id:root.selectedVault.id}); root.page = "dashboard" } else root.confirmRemove = true } }
              Ui.Button { text: "Back"; iconText: "󰁍"; bordered: true; foreground: root.foreground; onClicked: { root.confirmRemove = false; root.page = "dashboard" } }
            }
          }
          Column {
            id: settingsBody
            visible: root.page === "settings"; width: parent.width; spacing: Style.space(10)
            Ui.PanelSectionHeader { text: "REQUIREMENTS"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Ui.BorderSurface {
              width: parent.width; implicitHeight: ecryptfsCard.implicitHeight + Style.space(20)
              radius: Style.cornerRadius; color: Style.controlFill(false, false, root.foreground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
              Column {
                id: ecryptfsCard; anchors.left: parent.left; anchors.right: parent.right
                anchors.top: parent.top; anchors.margins: Style.space(10); spacing: Style.space(7)
                RowLayout {
                  width: parent.width; spacing: Style.space(8)
                  Text { Layout.alignment: Qt.AlignVCenter; text: "󰌾"; color: dependencyInstalled("ecryptfs-utils") ? root.installedColor : root.missingColor; font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.subtitle }
                  ColumnLayout {
                    Layout.fillWidth: true; spacing: 1
                    Text { text: "eCryptfs"; color: root.foreground; font.bold: true }
                    Text { text: dependencyInstalled("ecryptfs-utils") ? "Tools installed" : "Tools missing"; color: dependencyInstalled("ecryptfs-utils") ? root.installedColor : root.missingColor; font.pixelSize: Style.font.caption }
                  }
                  RowLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: Style.space(8)
                    Ui.Button {
                      text: "Inspect"; iconText: "󰈙"; bordered: true; foreground: root.foreground
                      fontSize: Style.font.caption; iconSize: Style.font.caption
                      onClicked: root.inspectInstaller("eCryptfs installer", root.ecryptfsInstaller)
                    }
                    Ui.Button {
                      text: "Install"; iconText: "󰏖"; active: true; bordered: true; foreground: root.foreground
                      fontSize: Style.font.caption; iconSize: Style.font.caption
                      onClicked: root.installScript(root.ecryptfsInstaller, "eCryptfs")
                    }
                  }
                }
                Text {
                  width: parent.width; text: "Kernel module: " + (dependencyInstalled("kernel module ecryptfs") ? "available" : "not loaded")
                  color: dependencyInstalled("kernel module ecryptfs") ? root.installedColor : root.missingColor
                  font.pixelSize: Style.font.caption; textFormat: Text.PlainText
                }
              }
            }
            Ui.BorderSurface {
              width: parent.width; implicitHeight: keepassCard.implicitHeight + Style.space(20)
              radius: Style.cornerRadius; color: Style.controlFill(false, false, root.foreground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
              RowLayout {
                id: keepassCard; anchors.left: parent.left; anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter; anchors.margins: Style.space(10)
                spacing: Style.space(8)
                Text { Layout.alignment: Qt.AlignVCenter; text: "󰌋"; color: dependencyInstalled("keepassxc") && dependencyInstalled("keepassxc-cli") ? root.installedColor : root.missingColor; font.family: root.bar ? root.bar.fontFamily : Style.font.family; font.pixelSize: Style.font.subtitle }
                ColumnLayout {
                  Layout.fillWidth: true; spacing: 1
                  Text { text: "KeePassXC"; color: root.foreground; font.bold: true }
                  Text { text: dependencyInstalled("keepassxc") && dependencyInstalled("keepassxc-cli") ? "App and CLI installed" : "App or CLI missing"; color: dependencyInstalled("keepassxc") && dependencyInstalled("keepassxc-cli") ? root.installedColor : root.missingColor; font.pixelSize: Style.font.caption }
                }
                RowLayout {
                  Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                  spacing: Style.space(8)
                  Ui.Button {
                    text: "Inspect"; iconText: "󰈙"; bordered: true; foreground: root.foreground
                    fontSize: Style.font.caption; iconSize: Style.font.caption
                    onClicked: root.inspectInstaller("KeePassXC installer", root.keepassInstaller)
                  }
                  Ui.Button {
                    text: "Install"; iconText: "󰏖"; active: true; bordered: true; foreground: root.foreground
                    fontSize: Style.font.caption; iconSize: Style.font.caption
                    onClicked: root.installScript(root.keepassInstaller, "KeePassXC")
                  }
                }
              }
            }
            Ui.Button { text: "Refresh dependency status"; iconText: "󰑐"; bordered: true; foreground: root.foreground; onClicked: root.call({action:"dependencies"}) }
            Ui.PanelSeparator { width: parent.width; foreground: root.foreground }
            Ui.PanelSectionHeader { text: "DEFAULT LOCATIONS"; foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { text: "Encrypted source directory"; color: root.foreground; font.pixelSize: Style.font.bodySmall }
            RowLayout {
              width: parent.width; spacing: Style.space(8)
              Ui.TextField { Layout.fillWidth: true; text: root.sourceDefault; onTextChanged: root.sourceDefault = text }
              Ui.Button { text: "Browse"; iconText: "󰉋"; bordered: true; foreground: root.foreground; onClicked: root.choosePath("source", true, "Choose encrypted source directory") }
            }
            Text { text: "Mount directory"; color: root.foreground; font.pixelSize: Style.font.bodySmall }
            RowLayout {
              width: parent.width; spacing: Style.space(8)
              Ui.TextField { Layout.fillWidth: true; text: root.mountDefault; onTextChanged: root.mountDefault = text }
              Ui.Button { text: "Browse"; iconText: "󰉋"; bordered: true; foreground: root.foreground; onClicked: root.choosePath("mount", true, "Choose mount directory") }
            }
            Text { text: "KeePassXC database"; color: root.foreground; font.pixelSize: Style.font.bodySmall }
            RowLayout {
              width: parent.width; spacing: Style.space(8)
              Ui.TextField { Layout.fillWidth: true; text: root.databaseDefault; placeholderText: "Optional database path"; onTextChanged: root.databaseDefault = text }
              Ui.Button { text: "Browse"; iconText: "󰆓"; bordered: true; foreground: root.foreground; onClicked: root.choosePath("database", false, "Choose KeePassXC database") }
            }
            Ui.Button { text: "Save defaults"; iconText: "󰆓"; active: true; bordered: true; foreground: root.foreground; onClicked: root.call({action:"save_settings", encryptedRoot:root.sourceDefault, mountRoot:root.mountDefault, keepassDatabase:root.databaseDefault}) }
            Text { text: "No background network access."; width: parent.width; color: Qt.darker(root.foreground, 1.3); font.pixelSize: Style.font.caption }
          }
          Column {
            id: scriptBody
            visible: root.page === "script"; width: parent.width; spacing: Style.space(10)
            Ui.PanelSectionHeader { text: root.scriptTitle.toUpperCase(); foreground: root.foreground; fontFamily: root.bar ? root.bar.fontFamily : Style.font.family }
            Text { text: "Review this installer before running it. The script uses Omarchy's package command."; color: Qt.darker(root.foreground, 1.3); font.pixelSize: Style.font.bodySmall; wrapMode: Text.Wrap; textFormat: Text.PlainText }
            ScrollView {
              width: parent.width; height: Style.space(330); clip: true
              TextArea {
                text: root.scriptContent
                readOnly: true; selectByMouse: true
                wrapMode: TextEdit.NoWrap; textFormat: TextEdit.PlainText
                color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.bodySmall
                background: Ui.BorderSurface {
                  color: Style.controlFill(false, false, root.foreground, Commons.Color.accent)
                  borderSpec: Border.controlSpec("normal", root.foreground, Commons.Color.accent)
                  radius: Style.cornerRadius
                }
              }
            }
            Row {
              spacing: Style.space(8)
              Ui.Button { text: "Back to settings"; iconText: "󰁍"; bordered: true; foreground: root.foreground; onClicked: root.page = "settings" }
              Ui.Button { text: "Run installer"; iconText: "󰏖"; active: true; bordered: true; foreground: root.foreground; onClicked: root.installScript(root.scriptPath, root.scriptTitle) }
            }
          }
        }
      }
    }
  }
}
