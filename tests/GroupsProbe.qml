import QtQuick
import "store/settingsGroups.js" as G
import "store/schema.js" as S

// Used by test_groups.py: reports how the settings are spread over the groups
Item {
    Component.onCompleted: {
        var ids = G.leafIds();
        var seen = {}, dup = [], n = 0;
        for (var i = 0; i < ids.length; ++i) {
            var ks = G.keysOf(ids[i]);
            for (var j = 0; j < ks.length; ++j) {
                if (seen[ks[j]])
                    dup.push(ks[j]);
                seen[ks[j]] = ids[i];
                n++;
            }
        }
        var missing = [], wrongKind = [];
        for (var k = 0; k < S.NAMES.length; ++k) {
            var key = S.NAMES[k], kind = S.kindOf(key);
            if ((kind === "setting" || kind === "place") && !seen[key])
                missing.push(key);
            if ((kind === "state" || kind === "cache") && seen[key])
                wrongKind.push(key);
        }
        var top = G.tree().map(function (t) { return t.id; });
        console.log("OUT " + JSON.stringify({n: n, dup: dup, missing: missing, wrongKind: wrongKind, top: top, leaves: ids.length,
            hasOther: ids.indexOf("other") >= 0,
            byKey: [G.groupOf("locationName"), G.groupOf("savedLocations"), G.groupOf("owApiKey"), G.groupOf("forecastDays"), G.groupOf("notificationUvTime")]}));
    }
}
