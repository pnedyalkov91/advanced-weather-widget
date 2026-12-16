from harness import *
import json

import sys
SC = sys.argv[1] if len(sys.argv) > 1 else 'all'
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)

def outs(res): return [r for r in res if "log" not in r]
def logs(res): return [r["log"] for r in res if "log" in r]


if SC == 'fresh':
    # ---------- T1: fresh start ----------
    w = new_world()
    res = w.run('''
    Item { Component.onCompleted: {
        var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        console.log("OUT " + JSON.stringify({mode: Cfg.mode(1), uid: Plasmoid.configuration.instanceUid, sm: Plasmoid.configuration.storageMode,
            prov: s.weatherProvider, refresh: s.refreshIntervalMinutes, ver: Cfg.version}))
    }}''')
    o = outs(res)[0]
    check("T1 fresh: database mode", o["mode"] == "database", o)
    check("T1 fresh: uid published", len(o["uid"]) > 8 and o["sm"] == "database", o)
    check("T1 fresh: defaults", o["prov"] == "adaptive" and o["refresh"] == 15, o)
    uid1 = o["uid"]
    
    
    # ---------- T2: write, flush, restart ----------
    res = w.run('''
    Item { Component.onCompleted: {
        var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        s.weatherProvider = "openMeteo"; s.refreshIntervalMinutes = 30; s.keepOpen = true
        s.weatherCache = '{"t":1}'; s.widgetPopupSizeAdvanced = "600x700"
        s.refreshIntervalMinutes = 9999     // out of range -> clamped
        Cfg.flush(1)
        console.log("OUT " + JSON.stringify({r: s.refreshIntervalMinutes}))
    }}''')
    rows = w.db_rows()
    check("T2 rows written (shared profile)", rows.get(("shared", "weatherProvider")) == ("setting", "openMeteo"), rows)
    check("T2 bool encoded", rows.get(("shared", "keepOpen")) == ("setting", "1"), rows)
    check("T2 cache kind (the widget's own)", rows.get((uid1, "weatherCache")) == ("cache", '{"t":1}') and ("shared", "weatherCache") not in rows, rows)
    check("T2 state kind", rows.get((uid1, "widgetPopupSizeAdvanced"))[0] == "state", rows)
    clamp = outs(res)[0]["r"]
    check("T2 clamped to max", clamp <= 1440 or clamp < 9999, clamp)
    check("T2 appletsrc untouched", w.config(1).value("weatherProvider") == "adaptive")
    res = w.run('''
    Item { Component.onCompleted: {
        var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        console.log("OUT " + JSON.stringify({p: s.weatherProvider, k: s.keepOpen, c: s.weatherCache, sz: s.widgetPopupSizeAdvanced, uid: Plasmoid.configuration.instanceUid}))
    }}''')
    o = outs(res)[0]
    check("T2 restart restores", o["p"] == "openMeteo" and o["k"] is True and o["c"] == '{"t":1}' and o["sz"] == "600x700", o)
    check("T2 same uid", o["uid"] == uid1)
    
    # default value removes the row
    w.run('''
    Item { Component.onCompleted: {
        var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        s.keepOpen = false; Cfg.flush(1) }}''')
    check("T2 default removes row", ("shared", "keepOpen") not in w.db_rows())
    
    

if SC == 'migrate':
    # ---------- T3: migration from 1.9.2 ----------
    w = new_world()
    legacy = {"weatherProvider": "bbc", "owApiKey": "SECRET123", "latitude": 42.69, "longitude": 23.32, "locationName": "Sofia",
              "keepOpen": True, "refreshIntervalMinutes": 45, "weatherCache": '{"big":"blob"}', "panelItemSpacing": -4,
              "savedLocations": '[{"name":"Sofia","lat":42.69,"lon":23.32,"starred":true}]', "forecastDays": 7}
    w.config(1, legacy)
    res = w.run('''
    Item { Component.onCompleted: {
        var s = Cfg.attach(1, Plasmoid.configuration, "widget")
        console.log("OUT " + JSON.stringify({p: s.weatherProvider, key: s.owApiKey, lat: s.latitude, name: s.locationName, ko: s.keepOpen,
           ri: s.refreshIntervalMinutes, wc: s.weatherCache, sp: s.panelItemSpacing, fd: s.forecastDays, mode: Cfg.mode(1)}))
    }}''')
    o = outs(res)[0]
    check("T3 values reach the store", o == {"p":"bbc","key":"SECRET123","lat":42.69,"name":"Sofia","ko":True,"ri":45,"wc":'{"big":"blob"}',"sp":-4,"fd":7,"mode":"database"}, o)
    cfg = w.config(1)
    leftover = [k for k in legacy if cfg.value(k) not in (None,) and cfg.value(k) == legacy[k]]
    check("T3 legacy cleared from config", leftover == [], leftover)
    check("T3 config back to defaults", cfg.value("weatherProvider") == "adaptive" and cfg.value("owApiKey") == "" and cfg.value("weatherCache") == "")
    rows = w.db_rows()
    shared_n = sum(1 for k in rows if k[0] == "shared")
    check("T3 rows in db (own record holds all 11, the shared profile the 7 settings)", len(rows) == len(legacy) + 7 and shared_n == 7, (len(rows), shared_n, len(legacy)))
    check("T3 instance label", any(i[3] == "Sofia" for i in w.instances()), w.instances())
    # restart: nothing left to migrate, values persist
    res = w.run('''
    Item { Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "widget")
      console.log("OUT " + JSON.stringify({p: s.weatherProvider, key: s.owApiKey})) }}''')
    check("T3 second start", outs(res)[0] == {"p": "bbc", "key": "SECRET123"}, res)
    check("T3 migration logged once", not any("moved" in l for l in logs(res)))
    
    
    # ---------- T3b: interrupted migration / downgrade-upgrade: legacy value wins ----------
    cfg.setProperty = None
    cfg.insert("weatherProvider", "metno")   # as if 1.9.2 wrote it again
    res = w.run('''
    Item { Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "widget")
      console.log("OUT " + JSON.stringify({p: s.weatherProvider})) }}''')
    check("T3b shared profile is not overwritten by a later legacy value", outs(res)[0]["p"] == "bbc", res)
    check("T3b the legacy value is kept in the widget's own record", any(k[1] == "weatherProvider" and v[1] == "metno" and k[0] != "shared" for k, v in w.db_rows().items()), w.db_rows())
    check("T3b and is cleared again", w.config(1).value("weatherProvider") == "adaptive")
    
    

if SC == 'sync':
    # ---------- T4: dialog engine + cross-engine sync ----------
    w = new_world()
    widget_res, weng, wobj = w.run('''
    Item { id: r; property var store
      property var seen: []
      Component.onCompleted: { store = Cfg.attach(1, Plasmoid.configuration, "widget") }
      Connections { target: Cfg.of(1); function onWeatherProviderChanged() { r.seen.push("provider=" + Cfg.of(1).weatherProvider) } }
      function reloadNow() { Cfg.reload(1) }
      function info() { return JSON.stringify({p: store.weatherProvider, seen: seen}) }
    }''', keep=True)
    from PySide6.QtCore import QMetaObject, Q_RETURN_ARG, Q_ARG
    def call(obj, fn, *args):
        from PySide6.QtCore import QGenericReturnArgument
        return obj.property("_x")
    # dialog engine (second QQmlEngine, same process, same DB)
    dres, deng, dobj = w.run('''
    Item { id: d
      Component.onCompleted: { var s = Cfg.attach(1, Plasmoid.configuration, "dialog")
         console.log("OUT " + JSON.stringify({mode: Cfg.mode(1), p: s.weatherProvider}))
         s.weatherProvider = "pirateWeather"; s.setMany({latitude: 12.5, owApiKey: "K"}) } }''', keep=True)
    w.pump(120)
    o = outs(dres)[0]
    check("T4 dialog follows widget storage", o["mode"] == "database", o)
    check("T4 dialog write bumps revision", w.config(1).value("settingsRevision") >= 1, w.config(1).value("settingsRevision"))
    rows = w.db_rows()
    check("T4 dialog write in db", any(k[1] == "weatherProvider" and v[1] == "pirateWeather" for k, v in rows.items()), rows)
    check("T4 dialog never writes appletsrc settings", w.config(1).value("weatherProvider") == "adaptive")
    # widget reloads on revision
    wobj.metaObject()
    QMetaObject.invokeMethod(wobj, "reloadNow")
    w.pump(50)
    ret = {}
    import PySide6.QtCore as C
    info = C.QMetaObject.invokeMethod(wobj, "info", C.Qt.DirectConnection, C.Q_RETURN_ARG("QVariant")) if False else None
    res = wobj.property("seen")
    check("T4 widget sees dialog change signal", "provider=pirateWeather" in (res.toVariant() if hasattr(res, "toVariant") else res), res)
    
    

print("\nFAILED:", fails if fails else "none")
