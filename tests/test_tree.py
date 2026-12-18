"""Real mouse clicks on the group tree (GroupTree.qml) in a window."""
import sys, os, time
from harness import *
import harness
from PySide6.QtQuick import QQuickView
from PySide6.QtTest import QTest
from PySide6.QtCore import Qt, QPoint
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)
harness._world = type("W", (), {"out": []})()
tree = build_uitree()
app = QGuiApplication.instance() or QGuiApplication([])
open(tree + "/config/backup/TreeProbe.qml", "w").write('''import QtQuick
import QtQuick.Layouts
GroupTree { width: 480
  Component.onCompleted: { var o = {}; var ids = ["location.place", "location.saved", "general.provider"]; for (var i = 0; i < ids.length; ++i) o[ids[i]] = true; selected = o }
  property int rowCount: rows().length }''')
v = QQuickView()
v.engine().addImportPath(tree + "/stubs")
v.setSource(QUrl.fromLocalFile(tree + "/config/backup/TreeProbe.qml"))
v.resize(520, 700); v.show()
def pump(n=12):
    for _ in range(n): app.processEvents(); time.sleep(0.03)
def click(x, y): QTest.mouseClick(v, Qt.LeftButton, Qt.NoModifier, QPoint(x, y)); pump()
def ticked(): return root.property("tickedIds").toVariant()
pump(); root = v.rootObject()
# rows are 27 px apart, the first (Location) at y 38; the toolbar is above it
LOC, GEN, APP, NOT = 38, 65, 92, 119
check("start: three groups ticked", sorted(ticked()) == ["general.provider", "location.place", "location.saved"], ticked())
click(60, LOC)
check("click on a ticked group clears all its parts", ticked() == ["general.provider"], ticked())
click(60, LOC)
check("click on a cleared group ticks all its parts", sorted(ticked()) == ["general.provider", "location.place", "location.saved"], ticked())
click(60, GEN)
check("click on a partly ticked group ticks all of it", len(ticked()) == 2 + 4 and "general.alerts" in ticked() and "general.maps.view" in ticked(), ticked())
click(60, GEN)
check("click on a fully ticked group clears it", sorted(ticked()) == ["location.place", "location.saved"], ticked())
check("closed groups: four rows", root.property("rowCount") == 4, root.property("rowCount"))
click(12, GEN)
check("expand button opens a group", root.property("rowCount") == 4 + 3, root.property("rowCount"))
click(12, GEN)
check("expand button closes it again", root.property("rowCount") == 4, root.property("rowCount"))
# the buttons above the list
buttons = {"all": 40, "none": 125}
click(buttons["none"], 12)
check("Select none", ticked() == [] and root.property("tickedCount") == 0, ticked())
click(buttons["all"], 12)
check("Select all", root.property("tickedCount") == 19, root.property("tickedCount"))
print("\nFAILED:", fails if fails else "none")
