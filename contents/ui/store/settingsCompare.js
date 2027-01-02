/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

.pragma library

// Whether two values of a setting mean the same.
//
// Several settings are lists or maps kept as text. Switching an item off and on
// again can write the same choice as another text (an entry moved to the end, a
// default written out), which is not a change: there is nothing to Apply.

// "a=1;b=0" - which items of a list have an icon; an item not named has one
var ICON_FLAGS = ["panelItemIcons", "tooltipItemIcons", "widgetDetailsItemIcons", "widgetSimpleDetailsItemIcons"];

// "a=icon;b=icon" - the icons the user picked
var ICON_NAMES = ["panelCustomIcons", "tooltipCustomIcons", "widgetDetailsCustomIcons", "widgetConditionCustomIcons"];

// Lists read only as "is it in there": key -> separator
var SETS = {
    aqiExpandedItems: ",",
    pollenExpandedItems: ",",
    spaceWeatherExpandedItems: ",",
    detailsHiddenParts: ",",
    librewxrWebcamSourcesOff: ",",
    debugFiltersOff: ";",
    widgetVisibleTabs: ";"
};

function same(key, a, b) {
    return a === b || canonical(key, a) === canonical(key, b);
}

function canonical(key, v) {
    if (typeof v !== "string")
        return v;
    if (ICON_FLAGS.indexOf(key) >= 0)
        return _parts(v, ";").filter(function (p) {
            return /=\s*0$/.test(p);
        }).sort().join(";");
    if (ICON_NAMES.indexOf(key) >= 0)
        return _parts(v, ";").sort().join(";");
    if (SETS.hasOwnProperty(key)) {
        // the old values of the visible tabs (FullView.qml reads them so)
        if (key === "widgetVisibleTabs") {
            if (v === "" || v === "both")
                v = "details;forecast;radar;history";
            else if (v === "none")
                v = "";
        }
        return _parts(v, SETS[key]).sort().join(SETS[key]);
    }
    return _json(key, v);
}

function _parts(text, separator) {
    return text.split(separator).map(function (p) {
        return p.trim();
    }).filter(function (p) {
        return p.length > 0;
    });
}

// A JSON object or array: the order of an object's keys says nothing, and for
// some settings an entry written out says the same as one left out
function _json(key, text) {
    var first = text.charAt(0);
    if (first !== "{" && first !== "[")
        return text;
    var v;
    try {
        v = JSON.parse(text);
    } catch (e) {
        return text;
    }
    if (v === null || typeof v !== "object")
        return text;
    if (key === "alertNotificationsTypeSettings") {
        // only the switched-off types count (on is the default)
        var off = Object.keys(v).filter(function (t) {
            return v[t] && v[t].enabled === false;
        });
        return JSON.stringify(off.sort());
    }
    if (key === "librewxrMyWebcamsState")
        v = _webcams(v);
    else if (key === "librewxrWebcamLists" && Array.isArray(v))
        v = v.map(_webcams);
    return _stable(v);
}

// One webcam list: on unless said otherwise, nothing hidden, no script, not "mine"
function _webcams(l) {
    if (!l || typeof l !== "object" || Array.isArray(l))
        return l;
    var out = {};
    for (var k in l)
        out[k] = l[k];
    if (out.on !== false)
        delete out.on;
    if (Array.isArray(out.off)) {
        if (out.off.length === 0)
            delete out.off;
        else
            out.off = out.off.slice().sort();
    }
    if (out.script !== true)
        delete out.script;
    if (out.my !== true)
        delete out.my;
    return out;
}

function _stable(v) {
    if (v === null || typeof v !== "object")
        return JSON.stringify(v);
    if (Array.isArray(v))
        return "[" + v.map(_stable).join(",") + "]";
    return "{" + Object.keys(v).sort().map(function (k) {
        return JSON.stringify(k) + ":" + _stable(v[k]);
    }).join(",") + "}";
}
