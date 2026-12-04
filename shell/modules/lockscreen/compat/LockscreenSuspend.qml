pragma Singleton
import QtQuick

QtObject {
    id: root
    property bool isSuspending: false
    property bool wakeReady: true
    signal preparingForSleep()
    signal wakingUp()
}
