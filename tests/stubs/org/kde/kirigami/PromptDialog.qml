import QtQuick
Item { property string title: ""; property string subtitle: ""; property int standardButtons: 0; signal accepted(); signal rejected(); property bool opened: false; function open() { opened = true } }
