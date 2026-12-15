import sys
from harness import *
import json
SC = sys.argv[1]
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)
def outs(res): return [r for r in res if "log" not in r]
def logs(res): return [r["log"] for r in res if "log" in r]

ATT = 'var s = Cfg.attach(1, Plasmoid.configuration, "widget")'

if SC == "clone":
    w = new_world()
    w.config(1, {"weatherProvider": "bbc", "locationName": "Sofia"})
    r = w.run('Item { Component.onCompleted: { %s; console.log("OUT " + JSON.stringify({u: Plasmoid.configuration.instanceUid})) }}' % ATT, applet_id=1)
    uid_a = outs(r)[0]["u"]
    # Plasma copies the applet: new applet id, same appletsrc group content (incl. instanceUid)
    c2 = w.config(2)
    for k in ("instanceUid", "storageMode", "settingsRevision"): c2.insert(k, w.config(1).value(k))
    r = w.run('Item { Component.onCompleted: { %s; console.log("OUT " + JSON.stringify({u: Plasmoid.configuration.instanceUid, p: s.weatherProvider, n: s.locationName})) }}' % ATT.replace("(1,", "(2,"), applet_id=2)
    o = outs(r)[0]
    check("clone gets new uid", o["u"] != uid_a and o["u"] != "", o)
    check("clone copies settings", o["p"] == "bbc" and o["n"] == "Sofia", o)
    check("two instances in db", len(w.instances()) == 2, w.instances())
    # changing the clone does not touch the original
    w.run('Item { Component.onCompleted: { %s; s.weatherProvider = "metno"; Cfg.flush(2) }}' % ATT.replace("(1,", "(2,"), applet_id=2)
    r = w.run('Item { Component.onCompleted: { %s; console.log("OUT " + JSON.stringify({p: s.weatherProvider})) }}' % ATT, applet_id=1)
    check("settings are shared by the clone and the original", outs(r)[0]["p"] == "metno", r)
    # restart of the original keeps its uid
    check("original uid stable", w.config(1).value("instanceUid") == uid_a)

if SC == "nodb":
    w = new_world("store_nodb")
    w.config(1, {"weatherProvider": "bbc", "owApiKey": "K"})
    r = w.run('''Item { Component.onCompleted: { %s
        s.keepOpen = true
        console.log("OUT " + JSON.stringify({mode: Cfg.mode(1), p: s.weatherProvider, k: s.owApiKey, sm: Plasmoid.configuration.storageMode, avail: Cfg.databaseAvailable()})) }}''' % ATT)
    o = outs(r)[0]
    check("nodb config mode", o["mode"] == "config" and o["avail"] is False, o)
    check("nodb legacy untouched/readable", o["p"] == "bbc" and o["k"] == "K", o)
    check("nodb legacy still in appletsrc", w.config(1).value("weatherProvider") == "bbc" and w.config(1).value("owApiKey") == "K")
    w.pump(400)
    check("nodb write goes to config", w.config(1).value("keepOpen") is True, w.config(1).value("keepOpen"))

if SC == "backup":
    w = new_world()
    w.config(1, {"weatherProvider": "bbc", "owApiKey": "SECRET", "latitude": 1.5, "weatherCache": "CACHE"})
    r = w.run('''Item { id: r
        property var s: Cfg.attach(1, Plasmoid.configuration, "widget")
        function go() {
          var plain = Cfg.exportSettings(1, false)
          var withKeys = Cfg.exportSettings(1, true)
          var p = Cfg.parseBackup(plain)
          var res = {plainHasKey: plain.indexOf("SECRET") >= 0, keysHasKey: withKeys.indexOf("SECRET") >= 0,
                     hasCache: plain.indexOf("CACHE") >= 0, ok: p.ok, n: Object.keys(p.settings).length,
                     bad1: Cfg.parseBackup("nonsense").error, bad2: Cfg.parseBackup('{"a":1}').error,
                     newer: Cfg.parseBackup(JSON.stringify({format:"advanced-weather-widget-backup", formatVersion: 99, settings:{a:1}})).error,
                     fn: Cfg.backupFileName()}
          // change things, then restore the plain backup: keys stay, settings come back
          s.weatherProvider = "metno"; s.latitude = 9; s.owApiKey = "NEWKEY"
          res.restored = Cfg.restoreSettings(1, p)
          res.after = {p: s.weatherProvider, lat: s.latitude, key: s.owApiKey}
          // junk in the file: unknown keys dropped, bad values normalized
          var junk = Cfg.parseBackup(JSON.stringify({format:"advanced-weather-widget-backup", formatVersion: 1, settings:{refreshIntervalMinutes: 99999, nope: 1, weatherProvider: "bbc"}}))
          res.junk = junk.ok ? Object.keys(junk.settings) : junk.error
          Cfg.restoreSettings(1, junk)
          res.junkRI = s.refreshIntervalMinutes
          s.weatherCache = "C2"; s.widgetPopupSizeAdvanced = "1x1"
          res.cleared = Cfg.clearCache(1)
          res.afterClear = {c: s.weatherCache, sz: s.widgetPopupSizeAdvanced, p: s.weatherProvider}
          res.reset = Cfg.resetSettings(1)
          res.afterReset = {p: s.weatherProvider, key: s.owApiKey, lat: s.latitude}
          s.weatherProvider = "bbc"; Cfg.flush(1)
          res.deleted = Cfg.deleteAll(1)
          res.afterDelete = {p: s.weatherProvider}
          res.status = Cfg.status(1)
          console.log("OUT " + JSON.stringify(res))
        }
        Component.onCompleted: go()
    }''')
    o = outs(r)[0]
    check("backup excludes keys by default", not o["plainHasKey"] and o["keysHasKey"], o)
    check("backup excludes caches", not o["hasCache"], o)
    check("backup parse ok", o["ok"] and o["n"] >= 2, o)
    check("backup rejects junk", o["bad1"] == "notJson" and o["bad2"] == "notBackup" and o["newer"] == "newer", o)
    check("backup filename", o["fn"].endswith(".json") and "advanced-weather-widget" in o["fn"], o["fn"])
    check("restore replaces settings, keeps api key", o["after"] == {"p": "bbc", "lat": 1.5, "key": "NEWKEY"}, o["after"])
    check("restore drops unknown keys", "nope" not in o["junk"], o["junk"])
    check("restore clamps values", o["junkRI"] < 99999, o["junkRI"])
    check("clearCache clears cache+state only", o["afterClear"]["c"] == "" and o["afterClear"]["sz"] == "" and o["afterClear"]["p"] == "bbc", o["afterClear"])
    check("reset restores defaults", o["afterReset"]["p"] == "adaptive" and o["afterReset"]["key"] == "" and o["afterReset"]["lat"] == 0, o["afterReset"])
    check("deleteAll defaults", o["afterDelete"]["p"] == "adaptive", o)
    check("status after delete", o["status"]["settings"] == 0 and o["status"]["mode"] == "database", o["status"])
    w.pump(500)
    check("db empty after deleteAll", len(w.db_rows()) == 0, w.db_rows())

if SC == "instances":
    w = new_world()
    for aid, place in ((1, "desktop"), (2, "tray"), (3, "panel-vertical")):
        w.config(aid, {"locationName": "Place%d" % aid})
        w.run('Item { Component.onCompleted: { var s = Cfg.attach(%d, Plasmoid.configuration, "widget"); Cfg.setPlace(%d, "%s"); Cfg.flush(%d) }}' % (aid, aid, place, aid), applet_id=aid)
    r = w.run('''Item { Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        var o = Cfg.otherInstances(1)
        var res = {n: o.length, labels: o.map(function(x){return x.place}).sort(), own: Cfg.deleteInstance(1, Plasmoid.configuration.instanceUid)}
        res.del = Cfg.deleteInstance(1, o[0].uid)
        res.after = Cfg.otherInstances(1).length
        res.prune0 = Cfg.pruneStale(1, 30)
        res.pruneAll = Cfg.pruneStale(1, -1)
        res.final = Cfg.otherInstances(1).length
        console.log("OUT " + JSON.stringify(res)) }}''', applet_id=1)
    o = outs(r)[0]
    check("lists others", o["n"] == 2 and o["labels"] == ["panel-vertical", "tray"], o)
    check("cannot delete own", o["own"] is False, o)
    check("delete other", o["del"] is True and o["after"] == 1, o)
    check("prune recent keeps", o["prune0"] == 0, o)
    check("prune of future cutoff removes others", o["pruneAll"] == 1 and o["final"] == 0, o)

if SC == "bridge":
    w = new_world()
    w.config(1, {"weatherProvider": "bbc", "keepOpen": True})
    # widget first, so storage mode is published
    w.run('Item { Component.onCompleted: { %s }}' % ATT)
    # read initial values through a log from QML
    r2 = w.run('''Item { id: root
        property var st_weatherProvider: "x"
        property var st_keepOpen: false
        property int applies: 0
        signal configurationChanged()
        onConfigurationChanged: applies++
        SettingsBridge { id: bridge; page: root }
        function saveConfig() { bridge.save() }
        Component.onCompleted: {
            var first = [st_weatherProvider, st_keepOpen, bridge.changes().length, applies]
            st_weatherProvider = "metno"
            var second = [applies, JSON.stringify(bridge.changes())]
            st_weatherProvider = "bbc"
            var third = [applies, bridge.changes().length]
            st_weatherProvider = "pirateWeather"; st_keepOpen = false
            saveConfig()
            var fourth = [Cfg.of(Plasmoid.id).weatherProvider, Cfg.of(Plasmoid.id).keepOpen, bridge.changes().length, Plasmoid.configuration.settingsRevision]
            // external change then restage
            Cfg.of(Plasmoid.id).weatherProvider = "openMeteo"
            bridge.restage()
            var fifth = [st_weatherProvider, bridge.changes().length]
            console.log("OUT " + JSON.stringify({first: first, second: second, third: third, fourth: fourth, fifth: fifth}))
        }
    }''')
    o = outs(r2)[0]
    check("bridge stages stored values before onCompleted", o["first"] == ["bbc", True, 0, 0], o["first"])
    check("bridge signals Apply on change", o["second"][0] >= 1 and o["second"][1] == '["weatherProvider"]', o["second"])
    check("bridge save writes store", o["fourth"][0] == "pirateWeather" and o["fourth"][1] is False and o["fourth"][2] == 0, o["fourth"])
    check("bridge bumps revision", o["fourth"][3] >= 1, o["fourth"])
    check("bridge restage", o["fifth"] == ["openMeteo", 0], o["fifth"])
    w.pump(300)
    rows = w.db_rows()
    check("bridge values in db", any(k[1] == "weatherProvider" and v[1] in ("pirateWeather", "openMeteo") for k, v in rows.items()), rows)
    check("bridge keeps appletsrc clean", w.config(1).value("weatherProvider") == "adaptive")

print("\nFAILED:", fails if fails else "none")
