import sys, json
from harness import *
SC = sys.argv[1]
fails = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ((" :: " + str(detail)) if (detail and not cond) else ""))
    if not cond: fails.append(name)
def outs(res): return [r for r in res if "log" not in r]

if SC == "cover":
    # every setting and place key is in exactly one group; nothing falls into "other"
    w = new_world()
    w.config(1)
    r = outs(w.run("GroupsProbe {}"))
    o = r[0]
    check("T-G1 every setting is in exactly one group", o["dup"] == [] and o["missing"] == [] and o["n"] == 297, o)
    check("T-G1 no state or cache key in a group", o["wrongKind"] == [], o)
    check("T-G1 the four top groups, no 'other' group", o["top"] == ["location", "general", "appearance", "notifications"] and not o["hasOther"], o)
    check("T-G1 keys are where the dialog has them", o["byKey"] == ["location.place", "location.saved", "general.provider", "appearance.widget.forecast", "notifications.uv"], o["byKey"])

if SC == "partial":
    w = new_world()
    w.config(1)
    res, eng, page = w.run('''Item { id: page
        property var s1: Cfg.attach(1, Plasmoid.configuration, "widget")
        property string all: ""
        property string provOnly: ""
        function out(o) { console.log("OUT " + JSON.stringify(o)) }
        function setup() { s1.weatherProvider = "bbc"; s1.owApiKey = "KEY"; s1.locationName = "Sofia"; s1.latitude = 42.7; s1.forecastDays = 7; s1.notificationUvEnabled = !s1.notificationUvEnabled; s1.showTempUnit = !s1.showTempUnit
                           Cfg.flush(1); all = Cfg.exportSettings(1, true); provOnly = Cfg.exportSettings(1, true, ["general.provider", "bogus"]) }
        function docs() { var a = JSON.parse(all), p = JSON.parse(provOnly)
                          var prov = p.settings["general.provider"]
                          out({fv: a.formatVersion, ag: Object.keys(a.settings).length, pg: Object.keys(p.settings), pkeys: Object.keys(prov).length, pv: [prov.weatherProvider, prov.owApiKey, prov.waApiKey, prov.openMeteoModel],
                               ak: Object.keys(a.settings["location.place"]).length, def: a.settings["appearance.widget.forecast"].forecastDays, noKeys: !!JSON.parse(Cfg.exportSettings(1, false)).settings["general.provider"].owApiKey}) }
        function summary() { out({sum: Cfg.backupSummary(1, false), sumKeys: Cfg.backupSummary(1, true)}) }
        function clobber() { s1.weatherProvider = "metno"; s1.owApiKey = "OTHER"; s1.locationName = "Varna"; s1.latitude = 1; s1.forecastDays = 4; Cfg.flush(1) }
        function restorePlace() { var p = Cfg.parseBackup(all); out({ok: Cfg.restoreSettings(1, p, ["location.place"]), p: s1.weatherProvider, name: s1.locationName, lat: s1.latitude, fd: s1.forecastDays, key: s1.owApiKey}) }
        function restoreProvider() { var p = Cfg.parseBackup(provOnly); out({ok: Cfg.restoreSettings(1, p), p: s1.weatherProvider, name: s1.locationName, fd: s1.forecastDays, key: s1.owApiKey}) }
        function restoreAll() { var p = Cfg.parseBackup(all); out({ok: Cfg.restoreSettings(1, p), p: s1.weatherProvider, name: s1.locationName, fd: s1.forecastDays, key: s1.owApiKey}) }
        function parseInfo() { var p = Cfg.parseBackup(provOnly); var q = Cfg.parseBackup(JSON.stringify({format: "advanced-weather-widget-backup", formatVersion: 1, settings: {weatherProvider: "bbc"}}))
                               var e = Cfg.parseBackup(JSON.stringify({format: "advanced-weather-widget-backup", formatVersion: 1, groups: ["appearance.misc"], settings: {}}))
                               var e2 = Cfg.parseBackup(JSON.stringify({format: "advanced-weather-widget-backup", formatVersion: 1, settings: {}}))
                               var v2 = Cfg.parseBackup(JSON.stringify({format: "advanced-weather-widget-backup", formatVersion: 2, settings: {"appearance.misc": {}, "general.provider": {weatherProvider: "bbc", forecastDays: 9, nope: 1}}}))
                               out({v2g: v2.info.groups, v2c: v2.info.counts["general.provider"], v2t: v2.info.total, v2s: v2.info.skipped, pg: p.info.groups, qg: q.info.groups.length, qc: q.info.counts["general.provider"], eok: e.ok, eg: e.ok ? e.info.groups : null, e2: e2.error}) }
    }''', keep=True)
    call(page, "setup"); w.pump(300); call(page, "docs"); o = outs(drain(w))[0]
    check("T-G2 a backup has an entry for each group saved", o["fv"] == 2 and o["ag"] == 19 and o["pg"] == ["general.provider"], o)
    check("T-G2 every setting of a ticked group is in the file, the ones at their default too", o["pkeys"] == 14 and o["pv"] == ["bbc", "KEY", "", "auto"] and o["ak"] == 8 and o["def"] == 7, o)
    check("T-G2 API keys are left out when not asked for", o["noKeys"] is False, o)
    call(page, "summary"); o = outs(drain(w))[0]
    s = o["sum"]
    check("T-G3 summary counts the settings that differ, per group", s["general.provider"] == 1 and s["location.place"] == 2 and s["appearance.widget.forecast"] == 1 and s["notifications.uv"] == 1 and s["appearance.misc"] == 1, s)
    check("T-G3 summary with API keys counts them", o["sumKeys"]["general.provider"] == 2, o["sumKeys"])
    call(page, "clobber"); w.pump(300); call(page, "restorePlace"); o = outs(drain(w))[0]
    check("T-G4 restoring one group leaves the rest as it is", o["ok"] and o["name"] == "Sofia" and o["lat"] == 42.7 and o["p"] == "metno" and o["fd"] == 4 and o["key"] == "OTHER", o)
    call(page, "restoreProvider"); o = outs(drain(w))[0]
    check("T-G4 a file with one group restores only that", o["ok"] and o["p"] == "bbc" and o["key"] == "KEY" and o["name"] == "Sofia" and o["fd"] == 4, o)
    call(page, "clobber"); w.pump(300); call(page, "restoreAll"); o = outs(drain(w))[0]
    check("T-G4 restoring everything brings all back", o["ok"] and o["p"] == "bbc" and o["name"] == "Sofia" and o["fd"] == 7 and o["key"] == "KEY", o)
    call(page, "parseInfo"); o = outs(drain(w))[0]
    check("T-G5 parse of a version 2 file: groups are its entries, a key counts under its own group", o["v2g"] == ["general.provider", "appearance.widget.forecast", "appearance.misc"] and o["v2c"] == 1 and o["v2t"] == 2 and o["v2s"] == 1, o)
    check("T-G5 parse: groups of the file, old files hold all, an all-default group is valid", o["pg"] == ["general.provider"] and o["qg"] == 19 and o["qc"] == 1 and o["eok"] is True and o["eg"] == ["appearance.misc"] and o["e2"] == "empty", o)

print("\nFAILED:", fails if fails else "none")
