import sys, json, hashlib, sqlite3, glob
from harness import *
SC = sys.argv[1]
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)
def outs(res): return [r for r in res if "log" not in r]

def dbfile(w):
    return glob.glob(w.tmp + "/ls/Databases/*.sqlite")[0]

if SC == "twowidgets":
    w = new_world()
    c2 = w.config(2)
    w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property var s2: Cfg.attach(2, cfg2, "widget")
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function setup() { s1.weatherProvider = "bbc"; s1.latitude = 42.7; s1.locationName = "Sofia"; s1.widgetPopupSizeAdvanced = "500x500"; Cfg.flush(1) }
        function seen() { out({p2: s2.weatherProvider, lat2: s2.latitude, name2: s2.locationName, size2: s2.widgetPopupSizeAdvanced, size1: s1.widgetPopupSizeAdvanced,
                               place: [Cfg.status(1).place, Cfg.status(2).place]}) }
        function later() { s2.keepOpen = true; s1.refreshIntervalMinutes = 30 }
        function seen2() { out({k1: s1.keepOpen, r2: s2.refreshIntervalMinutes}) }
        function reload1() { Cfg.reload(1) }
        function ownplace() { s2.locationName = "Plovdiv"; s2.latitude = 42.1; s2.savedLocations = '[{"name":"Sofia"},{"name":"Plovdiv"}]'; Cfg.flush(2) }
        function ownseen() { out({n1: s1.locationName, n2: s2.locationName, lat: [s1.latitude, s2.latitude], loc1: s1.savedLocations, loc2: s2.savedLocations}) }
        function places() { Cfg.setPlace(1, "panel-horizontal"); Cfg.setPlace(2, "tray"); out({others: Cfg.otherInstances(1).map(function (x) { return x.place }), own: Cfg.status(1).place}) }
    }''', keep=True, context={"cfg2": c2})
    call(page, "setup"); w.pump(450); call(page, "seen"); o = outs(drain(w))[0]
    check("T-S1 second widget sees the shared settings, not the other's place", o["p2"] == "bbc" and o["lat2"] == 0 and o["name2"] == "", o)
    check("T-S1 popup size stays per widget", o["size2"] == "" and o["size1"] == "500x500", o)
    call(page, "later"); w.pump(900); call(page, "seen2"); o = outs(drain(w))[0]
    check("T-S3 live sync both ways between widgets", o["k1"] is True and o["r2"] == 30, o)
    rows = w.db_rows()
    check("T-S1 settings stored once, under the shared profile", rows.get(("shared", "weatherProvider")) == ("setting", "bbc") and sum(1 for k in rows if k[1] == "weatherProvider") == 1, rows)
    call(page, "ownplace"); w.pump(900); call(page, "ownseen"); o = outs(drain(w))[0]
    check("T-A1 each widget shows its own place", o["n1"] == "Sofia" and o["n2"] == "Plovdiv" and o["lat"] == [42.7, 42.1], o)
    check("T-A1 saved locations are shared", "Sofia" in o["loc2"] and "Plovdiv" in o["loc2"] and o["loc1"] == o["loc2"], o)
    rows = w.db_rows()
    check("T-A1 place rows are under each widget, the list under shared", sum(1 for k, v in rows.items() if k[1] == "locationName" and k[0] != "shared") == 2 and ("shared", "locationName") not in rows and rows.get(("shared", "savedLocations"), ("",))[0] == "setting", {k: v for k, v in rows.items() if k[1] in ("locationName", "savedLocations")})
    call(page, "places"); o = outs(drain(w))[0]
    check("T-S8 places recorded", o["others"] == ["tray"] and o["own"] == "panel-horizontal", o)

if SC == "seed":
    # a database of 2.0.0 as the first test builds left it: no shared profile, one widget set up, others empty
    w = new_world()
    w.config(9)
    w.run('Item { Component.onCompleted: { Cfg.attach(9, Plasmoid.configuration, "widget") }}', applet_id=9)
    db = sqlite3.connect(dbfile(w))
    db.execute("DELETE FROM settings"); db.execute("DELETE FROM instances"); db.execute("DELETE FROM meta WHERE key IN ('share','shared_seeded')")
    for uid, aid, n in (("uidA", 11, 12), ("uidB", 12, 2), ("uidC", 13, 1)):
        db.execute("INSERT INTO instances (uid, applet_id, created, last_seen, version, label) VALUES (?,?,1,1,'2.0.0','x')", (uid, aid))
    for i, k in enumerate(["latitude", "longitude", "weatherProvider", "locationName", "keepOpen", "forecastDays", "owApiKey", "savedLocations", "refreshIntervalMinutes", "panelItemSpacing", "tempUnit", "windUnit"]):
        db.execute("INSERT INTO settings VALUES ('uidA', ?, ?, 'v', 1)", (k, "place" if k in ("latitude", "longitude", "locationName") else "setting"))
    db.execute("UPDATE settings SET value = 'bbc' WHERE key = 'weatherProvider'")
    db.execute("INSERT INTO settings VALUES ('uidB', 'forecastDays', 'setting', '3', 1)"); db.execute("INSERT INTO settings VALUES ('uidB', 'weatherCache', 'cache', 'c', 1)")
    db.execute("INSERT INTO settings VALUES ('uidC', 'widgetPopupSizeAdvanced', 'state', '1x1', 1)")
    db.commit(); db.close()
    # widget B (nearly empty) starts first
    w.config(12, {"instanceUid": "uidB", "storageMode": "database"})
    r = w.run('Item { Component.onCompleted: { var s = Cfg.attach(12, Plasmoid.configuration, "widget"); console.log("OUT " + JSON.stringify({p: s.weatherProvider, ps: Cfg.status(12)})) }}', applet_id=12)
    o = outs(r)[0]
    check("T-S2 shared profile is seeded from the widget with most settings", o["p"] == "bbc", o)
    check("T-S2 status: shared, own record unused", o["ps"]["shared"] is True and o["ps"]["ownSettings"] == 1, o["ps"])
    check("T-A2 the new widget got the place", o["ps"]["settings"] >= 1)
    rows = w.db_rows()
    check("T-S2 shared rows exist", rows.get(("shared", "weatherProvider")) == ("setting", "bbc") and ("shared", "forecastDays") in rows and rows[("shared", "forecastDays")][1] != "3", rows)
    # widget A starts after: same
    w.config(11, {"instanceUid": "uidA", "storageMode": "database"})
    r = w.run('Item { Component.onCompleted: { var s = Cfg.attach(11, Plasmoid.configuration, "widget"); console.log("OUT " + JSON.stringify({p: s.weatherProvider})) }}', applet_id=11)
    check("T-S2 same for the other widget", outs(r)[0]["p"] == "bbc")
    rows = w.db_rows()
    check("T-A2 a widget without a place starts with the one that has most", rows.get(("uidB", "locationName")) == ("place", "v") and ("uidB", "latitude") in rows, {k: v for k, v in rows.items() if k[0] == "uidB"})
    check("T-A2 the widget with a place keeps it", rows.get(("uidA", "locationName")) == ("place", "v"))
    # the seed happens once: the place is cleared, a restart does not bring it back
    w.run('Item { Component.onCompleted: { var s = Cfg.attach(12, Plasmoid.configuration, "widget"); s.locationName = ""; s.latitude = 0; s.longitude = 0; Cfg.flush(12) }}', applet_id=12)
    w.run('Item { Component.onCompleted: { var s = Cfg.attach(12, Plasmoid.configuration, "widget"); console.log("OUT " + JSON.stringify({n: s.locationName})) }}', applet_id=12)
    check("T-A2 seeded once only", ("uidB", "locationName") not in w.db_rows())

if SC == "sharing":
    w = new_world()
    c2 = w.config(2); w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property var s2: Cfg.attach(2, cfg2, "widget")
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function a() { s1.weatherProvider = "bbc"; s1.forecastDays = 5; Cfg.flush(1) }
        function off() { out({ok: Cfg.setSharing(1, false), shared: Cfg.sharing(1), p2: s2.weatherProvider, p1: s1.weatherProvider}) }
        function diverge() { s1.weatherProvider = "metno"; Cfg.flush(1) }
        function seen() { out({p1: s1.weatherProvider, p2: s2.weatherProvider, shared2: Cfg.status(2).shared}) }
        function on() { out({ok: Cfg.setSharing(1, true), p1: s1.weatherProvider}) }
        function adopt() { var o = Cfg.otherInstances(1); out({ok: Cfg.adoptInstance(1, Cfg.status(2).uid), p1: s1.weatherProvider, n: o.length}) }
    }''', keep=True, context={"cfg2": c2})
    call(page, "a"); w.pump(450)
    call(page, "off"); o = outs(drain(w))[0]
    check("T-S6 switch off works", o["ok"] and o["shared"] is False and o["p1"] == "bbc", o)
    call(page, "diverge"); w.pump(450)
    call(page, "off")   # widget 2 picks its own copy on the next reload
    call(page, "seen"); o = outs(drain(w)); o = o[-1]
    check("T-S6 widgets are independent when sharing is off", o["p1"] == "metno" and o["p2"] == "bbc", o)
    call(page, "on"); w.pump(100); call(page, "seen"); o = outs(drain(w)); 
    check("T-S6 back to shared: the shared profile (older) is used by both", o[-1]["p1"] == o[-1]["p2"] == "bbc", o)

if SC == "upgrade":
    w = new_world()
    w.config(1)
    w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')
    db = sqlite3.connect(dbfile(w))
    db.executescript("""DROP TABLE instances; DROP TABLE settings; DROP TABLE meta;
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE instances (uid TEXT PRIMARY KEY, applet_id INTEGER NOT NULL DEFAULT 0, created INTEGER NOT NULL, last_seen INTEGER NOT NULL, version TEXT NOT NULL DEFAULT '', label TEXT NOT NULL DEFAULT '');
      CREATE TABLE settings (uid TEXT NOT NULL, key TEXT NOT NULL, kind TEXT NOT NULL, value TEXT NOT NULL, updated INTEGER NOT NULL, PRIMARY KEY (uid, key));
      INSERT INTO meta VALUES ('schema','1');
      INSERT INTO instances VALUES ('old1', 7, 1, 1, '2.0.0', 'Plovdiv');
      INSERT INTO settings VALUES ('old1', 'weatherProvider', 'setting', 'bbc', 1);""")
    db.commit(); db.close()
    w.config(7, {"instanceUid": "old1", "storageMode": "database"})
    r = w.run('Item { Component.onCompleted: { var s = Cfg.attach(7, Plasmoid.configuration, "widget"); Cfg.setPlace(7, "tray"); console.log("OUT " + JSON.stringify({p: s.weatherProvider, st: Cfg.status(7)})) }}', applet_id=7)
    o = outs(r)[0]
    check("T-S9 schema 1 upgraded, data kept", o["p"] == "bbc" and o["st"]["mode"] == "database", o)
    db = sqlite3.connect(dbfile(w))
    ver = db.execute("select value from meta where key='schema'").fetchone()[0]
    place = db.execute("select place from instances where uid='old1'").fetchone()[0]
    db.close()
    check("T-S9 schema number and place column", ver == "4" and place == "tray", (ver, place))

if SC == "status":
    w = new_world()
    w.config(1, {"weatherProvider": "bbc", "owApiKey": "K", "latitude": 5.0, "weatherCache": "c", "widgetPopupSizeAdvanced": "9x9"})
    r = w.run('Item { Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "widget"); Cfg.setPlace(1, "desktop"); console.log("OUT " + JSON.stringify(Cfg.status(1))) }}')
    o = outs(r)[0]
    check("T-S4 migration moved", o["migration"]["state"] == "moved" and o["migration"]["count"] == 5, o["migration"])
    check("T-S4 db counts", (o["settings"], o["state"], o["cache"], o["secrets"]) == (3, 1, 1, 1), (o["settings"], o["state"], o["cache"], o["secrets"]))
    check("T-S4 nothing left in appletsrc", o["legacy"]["keys"] == [], o["legacy"])
    check("T-S4 place", o["place"] == "desktop", o["place"])
    # nodb: everything stays in appletsrc and the status says so
    w2 = new_world("store_nodb")
    w2.config(1, {"weatherProvider": "bbc", "owApiKey": "K"})
    r = w2.run('Item { Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "widget"); console.log("OUT " + JSON.stringify(Cfg.status(1))) }}')
    o = outs(r)[0]
    check("T-S4 fallback status", o["mode"] == "config" and o["migration"]["state"] == "failed" and o["legacy"]["settings"] == 2 and o["legacy"]["secrets"] == 1 and "LocalStorage" in o["migration"]["error"], o)

if SC == "kinds":
    w = new_world()
    c2 = w.config(2); w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property var s2: Cfg.attach(2, cfg2, "widget")
        property var defs: []
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function go() { s1.notificationSentKeys = "uv:2026-12-16"; s1.alertNotificationState = "x"; s1.simplePanelDim = 44; s2.simplePanelDim = 30; s1.radarZoom = 7; s1.weatherCache = "c1"; s1.locationName = "Sofia"
                        defs = [s1.alertNotificationsEnabled, s1.notificationUvEnabled]; s1.alertNotificationsEnabled = !s1.alertNotificationsEnabled; s1.notificationUvEnabled = !s1.notificationUvEnabled; s1.savedLocations = '[{"name":"Sofia"}]'; Cfg.flush(1); Cfg.flush(2) }
        function seen() { out({sent2: s2.notificationSentKeys, st2: s2.alertNotificationState, dim: [s1.simplePanelDim, s2.simplePanelDim], zoom2: s2.radarZoom, cache2: s2.weatherCache, name2: s2.locationName,
                               notif2: [s2.alertNotificationsEnabled === !defs[0], s2.notificationUvEnabled === !defs[1]], loc2: s2.savedLocations}) }
        function clear() { out({ok: Cfg.clearCache(1), sent1: s1.notificationSentKeys, dim1: s1.simplePanelDim}) }
        function backupHas() { var t = Cfg.exportSettings(1, false); out({notif: t.indexOf("alertNotificationsEnabled") >= 0, loc: t.indexOf("savedLocations") >= 0, sent: t.indexOf("notificationSentKeys") >= 0, dim: t.indexOf("simplePanelDim") >= 0, place: t.indexOf("locationName") >= 0, cache: t.indexOf("weatherCache") >= 0}) }
    }''', keep=True, context={"cfg2": c2})
    call(page, "go"); w.pump(1000); call(page, "seen"); o = outs(drain(w))[0]
    check("T-K1 notifications already sent are per widget", o["sent2"] == "{}" and o["st2"] == "{}", o)
    check("T-K1 cache and place are per widget", o["cache2"] != "c1" and o["name2"] == "", o)
    check("T-K2 panel geometry stays per widget", o["dim"] == [44, 30], o)
    check("T-K2 radar zoom stays per widget", o["zoom2"] != 7, o)
    check("T-K3 notification settings and saved locations are shared", o["notif2"] == [True, True] and "Sofia" in o["loc2"], o)
    rows = w.db_rows()
    mine = [k for k in rows if k[0] != "shared"]
    check("T-K4 rows by kind", ("shared", "notificationSentKeys") not in rows and ("shared", "weatherCache") not in rows and ("shared", "locationName") not in rows
          and any(k[1] == "notificationSentKeys" and rows[k][0] == "state" for k in mine) and any(k[1] == "locationName" and rows[k][0] == "place" for k in mine) and any(k[1] == "weatherCache" and rows[k][0] == "cache" for k in mine)
          and rows.get(("shared", "alertNotificationsEnabled"), ("",))[0] == "setting" and rows.get(("shared", "savedLocations"), ("",))[0] == "setting", rows)
    check("T-K4 geometry rows are under each widget", sorted(k[0] != "shared" for k, v in rows.items() if k[1] == "simplePanelDim") == [True, True], rows)
    call(page, "backupHas"); o = outs(drain(w))[0]
    check("T-K5 backup holds notification settings, saved locations and this widget's place, not state or cache", o == {"notif": True, "loc": True, "sent": False, "dim": False, "place": True, "cache": False}, o)
    call(page, "clear"); o = outs(drain(w))[0]
    check("T-K6 clear cache also clears notification history", o["ok"] and o["sent1"] == "{}" and o["dim1"] == 48, o)

if SC == "upgrade3":
    # schema 2 -> 4: what was shared and is now the widget's own is dropped or copied
    w = new_world()
    w.config(1)
    w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')
    db = sqlite3.connect(dbfile(w))
    db.execute("UPDATE meta SET value = '2' WHERE key = 'schema'")
    db.execute("INSERT INTO settings VALUES ('shared', 'simplePanelDim', 'setting', '99', 1)")
    db.execute("INSERT INTO settings VALUES ('shared', 'weatherProvider', 'setting', 'bbc', 1)")
    db.execute("INSERT INTO settings VALUES ('shared', 'locationName', 'setting', 'Varna', 1)")
    db.execute("INSERT INTO settings VALUES ('shared', 'weatherCache', 'cache', 'old', 1)")
    db.execute("INSERT INTO settings VALUES ('shared', 'notificationSentKeys', 'sync', 'old', 1)")
    db.execute("INSERT INTO instances (uid, applet_id, created, last_seen, version, label) VALUES ('uidX', 5, 1, strftime('%s','now'), '2.0.0', 'x')")
    db.commit(); db.close()
    w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')
    rows = w.db_rows()
    check("T-K7 schema 2 -> 4 drops the shared geometry, cache and notification rows, keeps the settings",
          not any(k[0] == "shared" and k[1] in ("simplePanelDim", "weatherCache", "notificationSentKeys", "locationName") for k in rows) and rows.get(("shared", "weatherProvider")) == ("setting", "bbc"), rows)
    check("T-K7 every widget keeps the place that was shared", rows.get(("uidX", "locationName")) == ("place", "Varna") and any(k[0] != "shared" and k[1] == "locationName" and k[0] != "uidX" for k in rows), rows)
    check("T-K7 no row of the removed kind is left", all(v[0] in ("setting", "place", "state", "cache") for v in rows.values()), rows)
    db = sqlite3.connect(dbfile(w)); ver = db.execute("select value from meta where key='schema'").fetchone()[0]; db.close()
    check("T-K7 schema number", ver == "4", ver)

if SC == "restore":
    # a backup carries the place of the widget that saved it; a restore sets only the restoring widget's place
    w = new_world()
    c2 = w.config(2); w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property var s2: Cfg.attach(2, cfg2, "widget")
        property string saved: ""
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function setup() { s1.weatherProvider = "bbc"; s1.locationName = "Sofia"; s1.latitude = 42.7; s2.locationName = "Plovdiv"; s2.latitude = 42.1; Cfg.flush(1); Cfg.flush(2); saved = Cfg.exportSettings(1, false) }
        function change() { s1.weatherProvider = "metno"; s1.locationName = "Varna"; Cfg.flush(1) }
        function restore() { var p = Cfg.parseBackup(saved); out({ok: Cfg.restoreSettings(1, p), p1: s1.weatherProvider, n1: s1.locationName}) }
        function seen() { out({p2: s2.weatherProvider, n2: s2.locationName, lat2: s2.latitude}) }
    }''', keep=True, context={"cfg2": c2})
    call(page, "setup"); w.pump(900); call(page, "change"); w.pump(900); call(page, "restore"); o = outs(drain(w))[0]
    check("T-A3 restore brings back the saving widget's settings and place", o["ok"] and o["p1"] == "bbc" and o["n1"] == "Sofia", o)
    w.pump(900); call(page, "seen"); o = outs(drain(w))[0]
    check("T-A3 the other widget gets the shared settings, keeps its own place", o["p2"] == "bbc" and o["n2"] == "Plovdiv" and o["lat2"] == 42.1, o)

if SC == "peer":
    # a reload of the shared settings (another widget changed one) must not touch this widget's place, state or cache
    w = new_world()
    c2 = w.config(2); w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property var s2: Cfg.attach(2, cfg2, "widget")
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function setup() { s2.locationName = "Plovdiv"; s2.weatherCache = "c2"; s2.widgetPopupSizeAdvanced = "700x700"; s2.notificationSentKeys = "uv:1"; Cfg.flush(2) }
        function poke() { s1.forecastDays = 6; Cfg.flush(1) }
        function seen() { out({fd2: s2.forecastDays, n2: s2.locationName, c2: s2.weatherCache, sz2: s2.widgetPopupSizeAdvanced, sent2: s2.notificationSentKeys}) }
    }''', keep=True, context={"cfg2": c2})
    call(page, "setup"); w.pump(500); call(page, "poke"); w.pump(1000); call(page, "seen"); o = outs(drain(w))[0]
    check("T-A4 peer reload takes the settings only", o == {"fd2": 6, "n2": "Plovdiv", "c2": "c2", "sz2": "700x700", "sent2": "uv:1"}, o)

if SC == "prune":
    # data of a widget not started for 90 days is removed when another widget starts
    w = new_world()
    w.config(1)
    w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')
    db = sqlite3.connect(dbfile(w))
    db.execute("INSERT INTO instances (uid, applet_id, created, last_seen, version, label) VALUES ('oldA', 8, 1, 1, '2.0.0', 'x')")
    db.execute("INSERT INTO settings VALUES ('oldA', 'locationName', 'place', 'Old', 1)")
    db.execute("INSERT INTO instances (uid, applet_id, created, last_seen, version, label) VALUES ('newB', 9, 1, strftime('%s','now'), '2.0.0', 'x')")
    db.execute("INSERT INTO settings VALUES ('newB', 'locationName', 'place', 'Fresh', 1)")
    db.commit(); db.close()
    w.run('Item { Component.onCompleted: { Cfg.attach(1, Plasmoid.configuration, "widget") }}')
    rows = w.db_rows()
    check("T-A5 stale widget removed, recent one kept", not any(k[0] == "oldA" for k in rows) and ("newB", "locationName") in rows, rows)

print("\nFAILED:", fails if fails else "none")
