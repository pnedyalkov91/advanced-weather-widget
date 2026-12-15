import QtQuick
Item { enum Buttons { Ok = 1, Cancel = 2 }
  property int standardButtons: 0; signal accepted(); signal rejected(); function open() {} }
