.pragma library
/*
 * Copyright 2026 rcspam
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * The cameras of a webcam list counted by category, continent and country,
 * and the rows of its tree in the settings: two branches, by country and by
 * category. Each has boxes of its own, the other never changes with them: a
 * camera is shown when it is ticked in either. A list without categories
 * starts at the continents.
 *
 * What is turned off is saved as "eu|France" by country, "@beach|eu|France"
 * by category ("@|eu|France": the cameras without any). The map reads them
 * the same way (glue-webcams.js, inZoneOff).
 */

/** The categories of a camera, from its "cat" field (a text or a list of
    them), as glue-webcams.js reads them: at most 20, each one once. */
function catsOf(cat) {
    var out = [];
    (Array.isArray(cat) ? cat : [cat]).forEach(function (c) {
        var t = typeof c === "string" ? c.replace(/\|/g, " ").trim().slice(0, 40) : "";
        if (t && out.indexOf(t) < 0 && out.length < 20)
            out.push(t);
    });
    return out;
}

/** What a list holds, from its cameras as { ct, co, cat }: { count, places:
    { continent: { country: number } }, cats: { category: places } }, "" for
    none; cats is null when no camera has a category. */
function infoOf(cams) {
    var info = { count: 0, places: {}, cats: {} }, some = false;
    function add(places, ct, co) {
        var byCo = places[ct] = places[ct] || {};
        byCo[co] = (byCo[co] || 0) + 1;
    }
    cams.forEach(function (c) {
        var cats = catsOf(c.cat);
        info.count++;
        add(info.places, c.ct, c.co);
        if (cats.length)
            some = true;
        (cats.length ? cats : [""]).forEach(function (cat) {
            add(info.cats[cat] = info.cats[cat] || {}, c.ct, c.co);
        });
    });
    if (!some)
        info.cats = null;
    return info;
}

/** What is off once tokens are turned on or off, sorted. */
function turn(off, tokens, on) {
    var set = {};
    off.forEach(function (t) { set[t] = 1; });
    tokens.forEach(function (t) {
        if (on)
            delete set[t];
        else
            set[t] = 1;
    });
    return Object.keys(set).sort();
}

/** Every place of a list, by country, then by category if it has any: its
    tokens. */
function allTokens(info) {
    var out = [];
    function add(places, pre) {
        Object.keys(places).forEach(function (ct) {
            Object.keys(places[ct]).forEach(function (co) { out.push(pre + ct + "|" + co); });
        });
    }
    if (info && info.places)
        add(info.places, "");
    if (info && info.cats)
        Object.keys(info.cats).forEach(function (cat) { add(info.cats[cat], "@" + cat + "|"); });
    return out;
}

/** Whether a list has places, all of them turned off. */
function allOff(off, info) {
    var all = off.length ? allTokens(info) : [];
    return all.length > 0 && all.every(function (t) { return off.indexOf(t) >= 0; });
}

/** A list { on, off } once tokens of it are turned on or off. All is off
    in a list turned off: a place turned on there turns the list on, with
    that place alone. Its last place turned off turns the list off. */
function turnIn(l, tokens, on, info) {
    if (l.on) {
        var off = turn(l.off, tokens, on);
        return { on: !allOff(off, info), off: off };
    }
    return on ? { on: true, off: turn(allTokens(info), tokens, true) } : { on: false, off: l.off };
}

/** A list { on, off } once turned on or off whole: turned on, it finds its
    places as they were, or all of them if none was on. */
function turnList(l, on, info) {
    return { on: on, off: on && allOff(l.off, info) ? [] : l.off };
}

/** A list { on, off } once a camera of it is made to show: as it is if it
    does already, else with that camera's place turned on, in one of its
    categories if the list has some (fewer others come with it than by country). */
function showCam(l, cam, info) {
    var p = placeOf(cam), place = p.ct + "|" + p.co, cats = catsOf(p.cat);
    var tokens = info.cats ? (cats.length ? cats : [""]).map(function (c) { return "@" + c + "|" + place; }) : [];
    if (l.on && [place].concat(tokens).some(function (t) { return l.off.indexOf(t) < 0; }))
        return l;
    return turnIn(l, [tokens.length ? tokens[0] : place], true, info);
}

/** The rows under a list, those unfolded (opt.open, by key) with theirs:
    a branch by country (continents, countries) and one by category
    (categories, continents, countries), and the cameras when given.
    l: { url, index, on, off }, all off if on is false. opt: { depth, open, continents: [{ ct, name }],
    noCountry, byCountry, byCategory, catName(cat), catOrder, cams }. */
function rows(l, info, opt) {
    var out = [];
    function hidden(t) { return l.on === false || l.off.indexOf(t) >= 0; }
    function placesUnder(places, cat, depth) {
        var pre = cat === null ? "" : "@" + cat + "|", base = l.url + "#" + pre;
        opt.continents.forEach(function (c) {
            var countries = places[c.ct];
            if (!countries)
                return;
            var names = Object.keys(countries).sort(function (a, b) {
                return a === "" ? 1 : b === "" ? -1 : a.localeCompare(b);
            });
            var tokens = names.map(function (co) { return pre + c.ct + "|" + co; });
            var key = base + c.ct, unfolds = !!opt.cams || names.length > 1 || names[0] !== "";
            out.push({
                kind: "continent", depth: depth, key: key, index: l.index, name: c.name,
                count: names.reduce(function (t, co) { return t + countries[co]; }, 0),
                tokens: tokens,
                offCount: tokens.filter(function (t) { return hidden(t); }).length,
                unfolds: unfolds
            });
            if (!unfolds || !opt.open[key])
                return;
            names.forEach(function (co, k) {
                var countryKey = key + "|" + co;
                out.push({
                    kind: "country", depth: depth + 1, key: countryKey, index: l.index,
                    name: co || opt.noCountry, count: countries[co], tokens: [tokens[k]],
                    offCount: hidden(tokens[k]) ? 1 : 0
                });
                if (!opt.cams || !opt.open[countryKey])
                    return;
                opt.cams.forEach(function (cam, i) {
                    var p = placeOf(cam);
                    if (p.ct !== c.ct || p.co !== co)
                        return;
                    var cats = cat === null ? [] : catsOf(cam.cat);
                    if (cat === null || (cat === "" ? !cats.length : cats.indexOf(cat) >= 0))
                        out.push({ kind: "cam", depth: depth + 2, key: countryKey + "#" + i, index: l.index, camIndex: i, cam: cam });
                });
            });
        });
    }
    if (!info.cats) {
        placesUnder(info.places, null, opt.depth);
        return out;
    }
    var countryKey = l.url + "#by-country", categoryKey = l.url + "#by-category";
    // A branch's box: all of that branch, the other left as it is.
    function branch(key, name, byCategory) {
        var tokens = allTokens(info).filter(function (t) { return (t.charAt(0) === "@") === byCategory; });
        out.push({ kind: "branch", depth: opt.depth, key: key, index: l.index, name: name, tokens: tokens,
            offCount: tokens.filter(hidden).length, unfolds: true });
    }
    branch(countryKey, opt.byCountry, false);
    if (opt.open[countryKey])
        placesUnder(info.places, null, opt.depth + 1);
    branch(categoryKey, opt.byCategory, true);
    if (!opt.open[categoryKey])
        return out;
    var order = opt.catOrder || [];
    function rank(cat) {
        var k = order.indexOf(cat);
        return cat === "" ? order.length + 1 : k < 0 ? order.length : k;
    }
    Object.keys(info.cats).sort(function (a, b) {
        return rank(a) - rank(b) || opt.catName(a).localeCompare(opt.catName(b));
    }).forEach(function (cat) {
        var places = info.cats[cat], tokens = [], count = 0, key = l.url + "#@" + cat;
        opt.continents.forEach(function (c) {
            Object.keys(places[c.ct] || {}).forEach(function (co) {
                tokens.push("@" + cat + "|" + c.ct + "|" + co);
                count += places[c.ct][co];
            });
        });
        out.push({
            kind: "category", depth: opt.depth + 1, key: key, index: l.index, name: opt.catName(cat),
            count: count, tokens: tokens,
            offCount: tokens.filter(function (t) { return hidden(t); }).length,
            unfolds: true
        });
        if (opt.open[key])
            placesUnder(places, cat, opt.depth + 2);
    });
    return out;
}

/** A camera's place as counted: { ct, co, cat }, "" for none. */
function placeOf(c) {
    return { ct: typeof c.ct === "string" ? c.ct : "", co: typeof c.co === "string" ? c.co.slice(0, 60) : "", cat: c.cat };
}
