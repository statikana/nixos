# Minimal keyboard-only Qt6 SDDM theme, rendered from the same values as Hyprlock
# (lib/lockscreen-theme.nix) so the login and lock screens look identical.
{ pkgs, lockscreen }:
pkgs.runCommand "sddm-catppuccin-glassy" { } ''
    themeDir="$out/share/sddm/themes/catppuccin-glassy"
    mkdir -p "$themeDir/backgrounds"

    cp "${lockscreen.background}" "$themeDir/backgrounds/lockscreen.png"

    cat > "$themeDir/metadata.desktop" <<'EOF'
    [SddmGreeterTheme]
    Name=Catppuccin Glassy
    Description=Minimal keyboard-only lock screen unified with Hyprlock
    Type=sddm-theme
    Version=1.0
    MainScript=Main.qml
    ConfigFile=theme.conf
    Theme-Id=catppuccin-glassy
    Theme-API=2.0
    QtVersion=6
    EOF

    cat > "$themeDir/theme.conf" <<'EOF'
    [General]
    Background="backgrounds/lockscreen.png"
    EOF

    cat > "$themeDir/Main.qml" <<'EOF'
    import QtQuick 2.15
    import QtQuick.Window 2.15
    import QtQuick.Controls 2.15

    Item {
      id: root
      width: Screen.width
      height: Screen.height

      property date now: new Date()
      property string userName: (typeof userModel !== "undefined" && userModel.lastUser !== "") ? userModel.lastUser : "ryan"
      property bool checking: false
      property bool authFailed: false
      property int failedAttempts: 0

      function submitLogin() {
        if (root.checking || passwordField.text.length === 0) return
        root.checking = true
        root.authFailed = false
        var sessionIndex = (typeof sessionModel !== "undefined" && sessionModel.lastIndex >= 0) ? sessionModel.lastIndex : 0
        sddm.login(root.userName, passwordField.text, sessionIndex)
      }

      Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
      }

      Rectangle {
        anchors.fill: parent
        color: "${lockscreen.colors.base.qt}"
        z: 0
      }

      Image {
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        source: "backgrounds/lockscreen.png"
        asynchronous: false
        cache: true
        mipmap: true
        clip: true
        z: 1
      }

      // 12-hour Clock
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: ${toString (-lockscreen.clockOffsetY)}
        renderType: Text.NativeRendering
        color: "${lockscreen.colors.clock.qt}"
        font {
          family: "${lockscreen.fontFamily}"
          pointSize: ${toString lockscreen.clockSize}
          bold: true
        }
        text: Qt.formatDateTime(root.now, "hh:mm AP")
        z: 2
      }

      // Date Subtitle
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: ${toString (-lockscreen.dateOffsetY)}
        renderType: Text.NativeRendering
        color: "${lockscreen.colors.date.qt}"
        font {
          family: "${lockscreen.fontFamily}"
          pointSize: ${toString lockscreen.dateSize}
        }
        text: Qt.formatDateTime(root.now, "dddd, MMMM d")
        z: 2
      }

      // User Header
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: ${toString (-lockscreen.userOffsetY)}
        renderType: Text.NativeRendering
        color: "${lockscreen.colors.user.qt}"
        font {
          family: "${lockscreen.fontFamily}"
          pointSize: ${toString lockscreen.userSize}
        }
        text: "󰌾  " + root.userName
        z: 2
      }

      // Password Input
      TextField {
        id: passwordField
        width: ${toString lockscreen.inputWidth}
        height: ${toString lockscreen.inputHeight}
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: ${toString (-lockscreen.inputOffsetY)}
        z: 2

        focus: true
        selectByMouse: false
        cursorVisible: false
        cursorDelegate: Item {}
        echoMode: TextInput.Password
        passwordCharacter: "●"
        horizontalAlignment: TextInput.AlignHCenter
        verticalAlignment: TextInput.AlignVCenter
        renderType: Text.NativeRendering

        font {
          family: "${lockscreen.fontFamily}"
          pointSize: ${toString lockscreen.inputFontSize}
          italic: root.authFailed && text.length === 0
        }

        color: "${lockscreen.colors.inputText.qt}"
        placeholderText: root.authFailed
          ? ("Authentication failed (" + root.failedAttempts + ")")
          : "${lockscreen.placeholderText}"
        placeholderTextColor: root.authFailed
          ? "${lockscreen.colors.fail.qt}"
          : "${lockscreen.colors.placeholder.qt}"

        background: Rectangle {
          radius: ${toString lockscreen.inputRadius}
          color: "${lockscreen.colors.inputBg.qt}"
          border.width: ${toString lockscreen.inputBorderWidth}
          border.color: root.checking
            ? "${lockscreen.colors.checking.qt}"
            : (root.authFailed
                ? "${lockscreen.colors.fail.qt}"
                : ((typeof keyboard !== "undefined" && keyboard.capsLock)
                    ? "${lockscreen.colors.capslock.qt}"
                    : "${lockscreen.colors.inputBorder.qt}"))

          Behavior on border.color {
            ColorAnimation { duration: 150 }
          }
        }

        onAccepted: root.submitLogin()
        onTextEdited: {
          if (root.authFailed) root.authFailed = false
        }
        onActiveFocusChanged: {
          if (!activeFocus) forceActiveFocus()
        }
        Keys.onEscapePressed: {
          text = ""
          root.authFailed = false
        }
        Component.onCompleted: forceActiveFocus()
      }

      // Hide pointer on keyboard-only lock screen
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        cursorShape: Qt.BlankCursor
        z: 10
      }

      Connections {
        target: sddm

        function onLoginFailed() {
          root.checking = false
          root.authFailed = true
          root.failedAttempts += 1
          passwordField.text = ""
          passwordField.forceActiveFocus()
        }

        function onLoginSucceeded() {
          root.checking = false
        }
      }
    }
    EOF
''
