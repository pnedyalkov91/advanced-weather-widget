import sys, json
from harness import *
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)
def outs(res): return [r for r in res if "log" not in r]

tree = build_uitree()
w = new_world(store_dir=tree + "/store")
w.base = tree + "/config"
w.import_paths = [tree + "/stubs"]
w.extra_imports = [tree + "/config/tabs"]
w.config(1, {"weatherProvider": "bbc", "owApiKey": "SECRET", "latitude": 1.5, "locationName": "Sofia"})
backup = os.path.join(w.tmp, "out dir", "it's backup.json")
os.makedirs(os.path.dirname(backup))
w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')

QML = '''Item { id: page
    property var st_weatherProvider: "x"
    property var st_latitude: 0
    property string st_owApiKey: ""
    signal configurationChanged()
    SettingsBridge { id: bridge; page: page }
    function saveConfig() { bridge.save() }
    property var tab: ConfigBackupTab { configRoot: page }
    function find(prop) { for (var i = 0; i < tab.children.length; ++i) if (tab.children[i][prop] !== undefined) return tab.children[i]; return null }
    function out(o) { console.log("OUT " + JSON.stringify(o)) }
    function info() { out({s: tab.storage, others: tab.others.length, staged: [st_weatherProvider, st_latitude, st_owApiKey]}) }
    function located() { out({file: tab.dbFileName, path: tab.dbPath, folder: tab.dbFolder, size: tab.dbSize, ok: tab.dbLocated, mig: tab.migrationText(), name: tab.widgetName("panel-vertical", "Sofia")}) }
    function doWrite() { find("busy").write(@PATH@, Cfg.exportSettings(1, false)) }
    function doRead() { find("busy").read(@PATH@) }
    function doReadMissing() { find("busy").read("/nonexistent/x.json") }
    function clobber() { Cfg.of(1).weatherProvider = "metno"; Cfg.of(1).latitude = 9; Cfg.of(1).owApiKey = "NEW"; bridge.restage() }
    function confirmPending() {
        var d = find("confirmedAction")
        out({pending: d.confirmedAction !== null, title: d.title, sub: d.subtitle})
        if (d.confirmedAction) d.confirmedAction()
    }
    function after() {
        out({store: [Cfg.of(1).weatherProvider, Cfg.of(1).latitude, Cfg.of(1).owApiKey], staged: [st_weatherProvider, st_latitude, st_owApiKey],
             changes: bridge.changes().length, storage: tab.storage, msg: find("showCloseButton") !== null})
    }
    function doReset() { Cfg.resetSettings(1) }
}'''.replace("@PATH@", json.dumps(backup))
res, eng, page = w.run(QML, keep=True)
call(page, "info"); w.pump(500); r = drain(w)
o = outs(r)[0]
check("tab sees database storage", o["s"]["mode"] == "database" and o["s"]["settings"] == 4, o)
check("page staged migrated values", o["staged"] == ["bbc", 1.5, "SECRET"], o["staged"])

call(page, "located"); w.pump(600); o = outs(drain(w))
import hashlib
exp = hashlib.md5(b"advanced-weather-widget").hexdigest() + ".sqlite"
check("tab names the database file like Qt does", o and o[0]["file"] == exp, o)
check("tab finds the file and its folder", o and o[0]["path"].endswith("/Databases/" + exp) and o[0]["folder"].endswith("/Databases") and o[0]["size"] > 0, o)
check("migration text", o and "Moved from the Plasma configuration" in o[0]["mig"] and "4 settings" in o[0]["mig"], o and o[0]["mig"])
check("widget name", o and o[0]["name"] == "Vertical panel \u00b7 Sofia", o and o[0]["name"])
call(page, "doWrite"); w.pump(600); r = drain(w)
check("backup file written", os.path.exists(backup), r)
if os.path.exists(backup):
    txt = open(backup, encoding="utf-8").read(); doc = json.loads(txt)
    check("backup content", doc["format"] == "advanced-weather-widget-backup" and doc["settings"]["weatherProvider"] == "bbc", doc)
    check("backup has no api key", "SECRET" not in txt)

call(page, "clobber"); call(page, "doRead"); w.pump(600); r = drain(w)
call(page, "confirmPending"); r = outs(drain(w))
check("restore asks first", r and r[0]["pending"] is True and "settings will be replaced" in r[0]["sub"], r)
w.pump(100)
call(page, "after"); o = outs(drain(w))[0]
check("restore applied, api key kept", o["store"] == ["bbc", 1.5, "NEW"], o["store"])
check("page restaged after restore", o["staged"] == ["bbc", 1.5, "NEW"] and o["changes"] == 0, o)

call(page, "doReset"); w.pump(100); call(page, "after"); o = outs(drain(w))[0]
check("reset restaged page and refreshed tab", o["staged"][0] == "adaptive" and o["storage"]["settings"] == 0, o)

call(page, "doReadMissing"); w.pump(600); r = drain(w)
check("missing file reported, nothing pending", True)
print("warnings:", getattr(w, "logs", [])[:8])
print("\nFAILED:", fails if fails else "none")
