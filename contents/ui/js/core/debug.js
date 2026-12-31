/*
 * Copyright 2026 Petar Nedyalkov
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
 * along with this program.  If not, see <https://gnu.org>.
 */

/**
 * debug.js - central debug / diagnostics helper for the widget.
 *
 * Turned on with Settings -> General -> Debug -> "Debug mode"
 * (config key `debugMode`). The same tab chooses what is logged (config key
 * `debugFiltersOff`, see AREAS below): a ";" separated list of what is switched
 * OFF, so an empty value - the default - logs everything. When it is OFF every call here is a cheap no-op
 * (log/mark/cycle…) or returns a plain XMLHttpRequest (xhr), so normal use
 * pays nothing. Warnings and errors (warn/error) are always printed.
 *
 * Every line carries the same tag so the output can be grepped:
 *
 *     [Advanced Weather Widget - <Component>] (+1234 ms) message
 *
 * e.g.   journalctl --user -f | grep "Advanced Weather Widget"
 *        plasmashell --replace 2>&1 | grep "Advanced Weather Widget"
 *        plasmoidviewer -a <path-to-plasmoid> 2>&1 | grep "Advanced Weather Widget"
 *
 * "(+N ms)" is the time since this module was first loaded, which is the
 * moment the widget started building itself - so every line doubles as a
 * "how long did it take to get here" reading.
 *
 * Usage (QML):     import "js/core/debug.js" as Dbg          // views/, panel/, service/: "../js/core/debug.js"
 * Usage (JS):      .import "../../js/core/debug.js" as Dbg   // providers/weather/, providers/alerts/
 *
 *   Dbg.log("WeatherService", "message", value, ...)    // debug only
 *   Dbg.warn("AEMET", "something odd", ...)             // always
 *   Dbg.mark("Startup", "first weather data on screen") // timeline milestone
 *   var sw = Dbg.stopwatch(); ...; Dbg.log("X", "took", sw.ms(), "ms")
 *   var req = Dbg.xhr("Open-Meteo", "current");         // instead of new XMLHttpRequest()
 *
 * A component name that is new to the widget belongs in AREAS; one that is in no
 * area is always logged.
 *
 * NOTE: this is a .pragma library, so it has no access to Plasmoid. Each QML
 * engine (the applet, and the separate settings dialog) must call
 * Dbg.configure(Cfg.of(Plasmoid.id), source) itself - see main.qml and the
 * config pages.
 */
.pragma library

var TAG = "Advanced Weather Widget";

// ── State ───────────────────────────────────────────────────────────────────
var _enabled = false;
var _t0 = Date.now();           // module load ≈ widget start-up
var _marks = [];                // timeline milestones (recorded even while disabled)
var _lastMarkMs = 0;
var _reqSeq = 0;
var _pending = {};              // id -> request record, while in flight
var _cycle = null;              // the refresh cycle currently being measured
var _cycleSeq = 0;
var _startupReported = false;
var _settleQueued = false;
var _MAX_MARKS = 200;

// ── What is logged ──────────────────────────────────────────────────────────
// The areas of the widget and the component names that belong to each. The ids are
// what `debugFiltersOff` holds; ConfigDebugTab.qml shows one switch for each.
// Two more ids switch off a kind of line in every area: "network" (requests,
// answers, request reuse) and "wheel" (mouse wheel and touchpad events).
var AREAS = {
    startup: ["Startup", "Popup", "Stall"],
    refresh: ["Refresh", "Cache", "Connectivity", "Shared", "Refusals"],
    weather: ["WeatherService", "Weather", "Hourly", "Yesterday", "Open-Meteo", "Open-Meteo History", "Open-Meteo Yesterday", "met.no", "BBC Weather", "OpenWeather", "WeatherAPI", "Pirate Weather", "Visual Crossing", "Tomorrow.io", "StormGlass", "Weatherbit", "QWeather", "AEMET"],
    environment: ["Air quality", "Space Weather"],
    alerts: ["Alerts", "Alerts/FOSS", "Alerts/LibreWXR", "Notifications", "Alert sound"],
    location: ["Location", "Location search", "Config/Location", "Config/Map"],
    radar: ["Radar", "Radar/WebEngine", "Radar/WebEngine page console", "Radar/LibreWXR 1.8.x", "Weather Map", "Weather Map page console", "Weather Map page error"],
    interface: ["Forecast", "History", "Chart", "Simple view", "Icons", "Config/General"]
};

var _areaByName = {};
for (var _area in AREAS)
    for (var _n = 0; _n < AREAS[_area].length; _n++)
        _areaByName[AREAS[_area][_n]] = _area;

var _off = {};                  // id -> true for what is switched off
var _offText = "";

function areaOf(component) {
    return _areaByName.hasOwnProperty(component) ? _areaByName[component] : "";
}

/** False when the area of this component is switched off. */
function shows(component) {
    return _off[areaOf(component)] !== true;
}

/** `text`: the ";" separated ids that are switched off (config key `debugFiltersOff`). */
function setFilters(text) {
    text = String(text || "");
    if (text === _offText)
        return;
    _offText = text;
    _off = {};
    var ids = text.split(";");
    for (var i = 0; i < ids.length; i++)
        if (ids[i].trim() !== "")
            _off[ids[i].trim()] = true;
    log("Debug", "Log filter changed: " + _filterSummary());
}

function _filterSummary() {
    var ids = Object.keys(_off);
    return ids.length > 0 ? "switched off: " + ids.join(", ") : "everything is logged";
}

/** Takes both debug settings from `cfg` (filters first, so switching on already obeys them). */
function configure(cfg, source) {
    setFilters(cfg.debugFiltersOff);
    setEnabled(cfg.debugMode === true, source);
}

// ── Basics ──────────────────────────────────────────────────────────────────

function setEnabled(on, source) {
    on = (on === true);
    if (on === _enabled)
        return;
    if (!on) {
        log("Debug", "Debug mode DISABLED (warnings and errors are still printed)");
        _enabled = false;
        return;
    }
    _enabled = true;
    log("Debug", "Debug mode ENABLED" + (source ? " (" + source + ")" : "")
        + " - widget has been running for " + now() + " ms. Lines look like: ["
        + TAG + " - <Component>] (+ms since widget start) message");
    log("Debug", "Log filter: " + _filterSummary());
    // Milestones that happened before debug was switched on are not lost
    var earlier = _marks.filter(function (rec) {
        return shows(rec.component);
    });
    if (earlier.length > 0) {
        log("Debug", "Timeline so far (" + earlier.length + " milestone(s) recorded before debug mode was on):");
        for (var i = 0; i < earlier.length; i++) {
            var m = earlier[i];
            log(m.component, "⏱ " + m.name + " - at +" + m.atMs + " ms (Δ " + m.deltaMs + " ms)"
                + (m.detail ? " - " + m.detail : ""));
        }
    }
}

function enabled() {
    return _enabled;
}

/** Milliseconds since this module loaded (≈ since the widget started). */
function now() {
    return Date.now() - _t0;
}

function prefix(component) {
    return "[" + TAG + (component ? " - " + component : "") + "] (+" + now() + " ms)";
}

function _args(a, from) {
    return Array.prototype.slice.call(a, from);
}

// The last few debug lines (time + start of the text), so a stall report can say what the widget
// was doing right before the GUI thread went quiet.
var _ring = [];
var _RING_MAX = 40;
function _remember(component, firstPart) {
    _ring.push({ at: now(), text: "[" + component + "] " + String(firstPart === undefined ? "" : firstPart).substring(0, 100) });
    if (_ring.length > _RING_MAX)
        _ring.shift();
}
/** The last debug line logged at or before `atMs` (ms since widget start), as text; "" if none. */
function lastLineBefore(atMs) {
    for (var i = _ring.length - 1; i >= 0; i--)
        if (_ring[i].at <= atMs)
            return _ring[i].text + " (+" + _ring[i].at + " ms)";
    return "";
}
/** How many debug lines were logged strictly between the two moments (ms since widget start). */
function linesBetween(fromMs, toMs) {
    var n = 0;
    for (var i = 0; i < _ring.length; i++)
        if (_ring[i].at > fromMs && _ring[i].at < toMs)
            n++;
    return n;
}
/** The first debug line logged after `atMs`, as text; "" if none yet. */
function firstLineAfter(atMs) {
    for (var i = 0; i < _ring.length; i++)
        if (_ring[i].at > atMs)
            return _ring[i].text + " (+" + _ring[i].at + " ms)";
    return "";
}

function _print(component, parts) {
    parts.unshift(prefix(component));
    console.log.apply(console, parts);
}

/** Debug-only message. log(component, ...parts) */
function log(component) {
    if (!_enabled)
        return;
    var a = _args(arguments, 1);
    // remembered even when filtered out: a stall report names what ran just before it
    _remember(component, a[0]);
    if (shows(component))
        _print(component, a);
}

/** A debug line about network traffic: hidden too when "network" is switched off. */
function net(component) {
    if (_off.network !== true)
        log.apply(null, arguments);
}

/** Always-on warning. warn(component, ...parts) */
function warn(component) {
    var a = _args(arguments, 1);
    a.unshift(prefix(component));
    console.warn.apply(console, a);
}

/** Always-on error. error(component, ...parts) */
function error(component) {
    var a = _args(arguments, 1);
    a.unshift(prefix(component));
    console.error.apply(console, a);
}

/** Simple stopwatch: var sw = Dbg.stopwatch(); ... sw.ms() */
function stopwatch() {
    var t0 = Date.now();
    return {
        ms: function () {
            return Date.now() - t0;
        }
    };
}

// ── Formatting helpers ──────────────────────────────────────────────────────

function bytesText(n) {
    if (n === undefined || n === null || isNaN(n))
        return "? B";
    if (n < 1024)
        return n + " B";
    if (n < 1024 * 1024)
        return (n / 1024).toFixed(1) + " KB";
    return (n / 1024 / 1024).toFixed(2) + " MB";
}

function snippet(text, max) {
    var s = String(text === undefined || text === null ? "" : text).replace(/\s+/g, " ").trim();
    max = max || 300;
    return s.length > max ? s.substring(0, max) + "… (+" + (s.length - max) + " chars)" : s;
}

/** Compact JSON for log lines (never throws). */
function json(o, max) {
    try {
        return snippet(JSON.stringify(o), max || 400);
    } catch (e) {
        return String(o);
    }
}

/** URL for log lines: scheme/host/path plus the query *parameter names* only when it is long (the radar page URL carries ~6 KB of query string). */
function shortUrl(url) {
    var s = redact(url);
    if (s.length <= 200)
        return s;
    var q = s.indexOf("?");
    if (q < 0)
        return s.substring(0, 200) + "… (+" + (s.length - 200) + " chars)";
    var names = s.substring(q + 1).split("&").map(function (kv) {
        return kv.split("=")[0];
    });
    return s.substring(0, q) + "?… (" + (s.length - q - 1) + " chars of query: " + names.slice(0, 12).join(",") + (names.length > 12 ? ",…" : "") + ")";
}

function hostOf(url) {
    var m = /^[a-z][a-z0-9+.-]*:\/\/([^\/?#]+)/i.exec(String(url));
    return m ? m[1] : String(url);
}

/**
 * Removes credentials from a URL before it is logged. Covers the query
 * parameters the supported providers use (key / api_key / appid / token …)
 * and Pirate Weather's key-in-the-path form (/forecast/<key>/lat,lon).
 * Debug output is meant to be pasted into bug reports, so nothing secret
 * may reach it.
 */
function redact(url) {
    var s = String(url === undefined || url === null ? "" : url);
    s = s.replace(/([?&](?:api[-_]?key|key|appid|app_id|token|access[-_]?token|apikey|auth|authorization|secret|signature|sig)=)[^&#]*/gi, "$1<redacted>");
    s = s.replace(/(\/forecast\/)[^\/?#]+(\/-?\d)/i, "$1<redacted>$2");
    return s;
}

function _isSecretName(name) {
    return /key|token|secret|password|passwd|auth|credential/i.test(String(name));
}

function statusHint(status) {
    if (status === 0)
        return "no HTTP answer (offline, DNS/TLS failure, blocked, timeout or aborted)";
    if (status >= 200 && status < 300)
        return "OK";
    if (status === 301 || status === 302 || status === 307 || status === 308)
        return "redirect";
    if (status === 304)
        return "not modified";
    if (status === 400)
        return "bad request (the API rejected the parameters)";
    if (status === 401)
        return "unauthorized (API key missing, wrong or expired)";
    if (status === 403)
        return "forbidden (key not allowed for this endpoint, plan limit, or blocked)";
    if (status === 404)
        return "not found (wrong URL/id, or no data for this location)";
    if (status === 408)
        return "request timeout";
    if (status === 429)
        return "rate limited (too many requests - wait before retrying)";
    if (status >= 500 && status < 600)
        return "server error on the provider's side";
    return "unexpected status";
}

/** Short structural summary of a parsed JSON value: key names + array/object sizes. */
function shape(o, max) {
    try {
        if (o === null || o === undefined)
            return String(o);
        if (Array.isArray(o))
            return "array[" + o.length + "]" + (o.length > 0 && typeof o[0] === "object" && o[0] !== null ? " of {" + Object.keys(o[0]).slice(0, 12).join(",") + "}" : "");
        if (typeof o !== "object")
            return typeof o;
        var parts = [];
        var keys = Object.keys(o);
        for (var i = 0; i < keys.length; i++) {
            var k = keys[i];
            var v = o[k];
            if (Array.isArray(v))
                parts.push(k + "[" + v.length + "]");
            else if (v !== null && typeof v === "object")
                parts.push(k + "{" + Object.keys(v).length + "}");
            else if (typeof v === "string")
                parts.push(k + "=\"" + (v.length > 24 ? v.substring(0, 24) + "…" : v) + "\"");
            else
                parts.push(k + "=" + v);
        }
        return snippet(parts.join(", "), max || 420);
    } catch (e) {
        return "(unprintable)";
    }
}

// ── Input diagnostics ───────────────────────────────────────────────────────

var _wheelLastMs = {};          // per call site (`where`): when its last wheel line was printed
var _wheelSkipped = {};         // per call site: events since then that were counted but not printed
var _wheelEnvLogged = false;

function _modifiersText(m) {
    var out = [];
    try {
        if (m & Qt.ShiftModifier)
            out.push("Shift");
        if (m & Qt.ControlModifier)
            out.push("Ctrl");
        if (m & Qt.AltModifier)
            out.push("Alt");
        if (m & Qt.MetaModifier)
            out.push("Meta");
    } catch (e) {}
    return out.length > 0 ? out.join("+") : "none";
}

/**
 * Logs one mouse-wheel / touchpad event (debug mode only) - for the onWheel handler of a
 * MouseArea, to see what Qt really delivers: angleDelta, pixelDelta, modifiers, inverted, and
 * whether the old "classic mouse wheel" test (pixelDelta is zero) would pass, and - when the
 * caller hands it in as `isWheel` - the verdict of js/wheel.js. The first call also prints the
 * platform plugin (wayland / xcb).
 *
 *     onWheel: function (wheel) {
 *         if (typeof Dbg.wheel === "function" && Dbg.enabled())   // keeps working with an older debug.js
 *             Dbg.wheel("Forecast", "hourly strip", wheel, "scrolls sideways", Wheel.isClassicWheel(wheel));
 *         ...
 *     }
 *
 * `note` (optional) says what the handler decides to do with the event. Nothing is printed
 * when the handler is never called, so a missing line means the wheel did not get here at all.
 * A touchpad sends dozens of events a second: per call site (`where`), lines closer together
 * than 120 ms are only counted and reported as "(+N events skipped)" on the next printed line.
 */
function wheel(component, where, ev, note, isWheel) {
    if (!_enabled || !ev || _off.wheel === true || !shows(component))
        return;
    try {
        if (!_wheelEnvLogged) {
            _wheelEnvLogged = true;
            var plugin = "?";
            try {
                plugin = Qt.platform.pluginName;
            } catch (e) {}
            log(component, "Wheel diagnostics: platform plugin \"" + plugin + "\" - one line is printed per wheel event that reaches a handler");
        }
        var t = Date.now();
        var key = component + "/" + where;
        if (t - (_wheelLastMs[key] || 0) < 120) {
            _wheelSkipped[key] = (_wheelSkipped[key] || 0) + 1;
            return;
        }
        _wheelLastMs[key] = t;
        var skipped = _wheelSkipped[key] || 0;
        _wheelSkipped[key] = 0;
        var ax = ev.angleDelta ? ev.angleDelta.x : NaN;
        var ay = ev.angleDelta ? ev.angleDelta.y : NaN;
        var px = ev.pixelDelta ? ev.pixelDelta.x : NaN;
        var py = ev.pixelDelta ? ev.pixelDelta.y : NaN;
        var classic = (px === 0 && py === 0 && (ax !== 0 || ay !== 0));
        // the verdict of js/wheel.js, handed in by the caller (this file does not import wheel.js,
        // so it also works next to any other copy of the widget's files)
        var wheelVerdict = isWheel === true ? "WHEEL" : (isWheel === false ? "touchpad" : "?");
        var extra = [];
        // Only present in some Qt versions: printed when they exist
        var optional = ["phase", "source", "inverted"];
        for (var i = 0; i < optional.length; i++)
            if (ev[optional[i]] !== undefined)
                extra.push(optional[i] + "=" + ev[optional[i]]);
        try {
            if (ev.device !== undefined && ev.device !== null)
                extra.push("device=" + (ev.device.name || "?") + " type=" + ev.device.type + " caps=" + ev.device.capabilities);
        } catch (e) {}
        log(component, "🖱 wheel [" + where + "] angle=(" + ax + "," + ay + ") pixel=(" + px + "," + py + ") mods=" + _modifiersText(ev.modifiers) + (extra.length > 0 ? " " + extra.join(" ") : "") + " | old test (pixelDelta==0): " + (classic ? "wheel" : "NO") + " | wheel.js: " + wheelVerdict + (note ? " | " + note : "") + (skipped > 0 ? " (+" + skipped + " events skipped)" : ""));
    } catch (e) {
        console.warn(prefix("Debug"), "wheel(): could not describe the event:", e);
    }
}

// ── Timeline / milestones ───────────────────────────────────────────────────

/**
 * Records a milestone ("weather data applied", "Providers.qml loaded", …).
 * Milestones are kept even while debug mode is off, so switching it on later
 * still shows how the start-up went.
 */
function mark(component, name, detail) {
    var at = now();
    var rec = {
        component: component,
        name: name,
        detail: detail || "",
        atMs: at,
        deltaMs: at - _lastMarkMs
    };
    _lastMarkMs = at;
    _marks.push(rec);
    if (_marks.length > _MAX_MARKS)
        _marks.shift();
    log(component, "⏱ " + name + " - at +" + at + " ms (Δ " + rec.deltaMs + " ms)" + (detail ? " - " + detail : ""));
}

/** Prints the milestone table so far. */
function timeline(component) {
    if (!_enabled)
        return;
    log(component || "Startup", "──── Timeline (" + _marks.length + " milestones) ────");
    for (var i = 0; i < _marks.length; i++) {
        var m = _marks[i];
        if (!shows(m.component))
            continue;
        log(component || "Startup", "  +" + _pad(m.atMs, 6) + " ms  (Δ " + _pad(m.deltaMs, 5) + " ms)  [" + m.component + "] " + m.name + (m.detail ? " - " + m.detail : ""));
    }
}

function _pad(n, w) {
    var s = String(n);
    while (s.length < w)
        s = " " + s;
    return s;
}

// ── Environment + configuration dump ────────────────────────────────────────

/** Qt / platform info. Pass extra = { "key": value, … } for widget-side facts. */
function environment(component, extra) {
    if (!_enabled)
        return;
    var parts = [];
    try {
        parts.push("platform=" + Qt.platform.os);
    } catch (e) {}
    try {
        parts.push("locale=" + Qt.locale().name);
    } catch (e) {}
    try {
        parts.push("appName=" + Qt.application.name);
    } catch (e) {}
    if (extra)
        for (var k in extra)
            parts.push(k + "=" + extra[k]);
    // printed whatever is filtered: a bug report needs it
    _print(component, ["Environment: " + parts.join(", ")]);
}

/**
 * Prints the given configuration keys. Anything whose name looks like a
 * secret (…Key, token, password) is reported only as "set (N chars)" /
 * "not set" - never its value.
 */
function dumpConfig(component, cfg, keys) {
    if (!_enabled || !cfg)
        return;
    var out = [];
    for (var i = 0; i < keys.length; i++) {
        var k = keys[i];
        var v;
        try {
            v = cfg[k];
        } catch (e) {
            v = undefined;
        }
        if (_isSecretName(k)) {
            var s = (v === undefined || v === null) ? "" : String(v).trim();
            out.push(k + "=" + (s.length > 0 ? "set (" + s.length + " chars)" : "not set"));
        } else if (v === undefined) {
            out.push(k + "=(undefined)");
        } else {
            out.push(k + "=" + (typeof v === "string" ? "\"" + snippet(v, 60) + "\"" : v));
        }
    }
    _print(component, ["Configuration: " + out.join(", ")]);
}

// ── HTTP request tracing ────────────────────────────────────────────────────

/**
 * Drop-in replacement for `new XMLHttpRequest()`:
 *
 *     var req = Dbg.xhr("Open-Meteo", "current");
 *     req.open("GET", url); req.onreadystatechange = ...; req.send();
 *
 * With debug mode off this IS a plain XMLHttpRequest. With it on, open() /
 * setRequestHeader() / send() / abort() are wrapped on this one instance so
 * that the request line, the response status, timing, size, interesting
 * headers and a shape summary of the JSON body get logged - the provider code
 * itself is untouched. If instrumenting ever fails, the plain request is
 * returned and the widget carries on normally.
 */
function xhr(component, label) {
    var x = new XMLHttpRequest();
    if (!_enabled)
        return x;
    try {
        _instrument(x, component, label || "");
    } catch (e) {
        console.warn(prefix("Debug"), "could not instrument a request (" + component + "/" + label + "):", e);
    }
    return x;
}

var _INTERESTING_HEADERS = ["content-type", "content-length", "content-encoding", "retry-after", "x-ratelimit-limit", "x-ratelimit-remaining", "x-ratelimit-reset", "x-rate-limit-remaining", "ratelimit-remaining", "ratelimit-reset", "x-forecast-api-calls", "cache-control", "expires", "last-modified", "age", "server", "location"];

function _instrument(x, component, label) {
    var rec = {
        id: ++_reqSeq,
        component: component,
        label: label,
        method: "GET",
        url: "",
        host: "",
        headerNames: [],
        t0: 0,
        done: false,
        cycle: _cycle
    };
    var origOpen = x.open;
    var origSend = x.send;
    var origSetHeader = x.setRequestHeader;
    var origAbort = x.abort;

    // QML's XMLHttpRequest keeps open/send/... as read-only prototype
    // properties, so a plain `x.send = fn` is silently ignored (sloppy mode).
    // Object.defineProperty on the instance is what actually shadows them.
    function wrap(name, fn) {
        Object.defineProperty(x, name, {
            value: fn,
            writable: true,
            configurable: true,
            enumerable: false
        });
    }

    wrap("open", function (method, url) {
        rec.method = method || "GET";
        rec.url = redact(url);
        rec.host = hostOf(url);
        return origOpen.apply(x, arguments);
    });

    wrap("setRequestHeader", function (name, value) {
        rec.headerNames.push(_isSecretName(name) || /^authorization$/i.test(name) ? name + ": <redacted>" : name + ": " + snippet(value, 80));
        return origSetHeader.apply(x, arguments);
    });

    wrap("send", function (body) {
        rec.t0 = Date.now();
        _pending[rec.id] = rec;
        if (rec.cycle)
            rec.cycle.requests++;
        // Wrap whatever handler the caller installed, so the response is
        // logged before the caller's own code runs.
        var userHandler = x.onreadystatechange;
        x.onreadystatechange = function () {
            if (x.readyState === 4)
                _finish(x, rec);
            if (userHandler)
                return userHandler.apply(x, arguments);
        };
        var n = _pendingCount();
        net(component, "→ #" + rec.id + " " + rec.method + " " + rec.host + " [" + label + "] " + rec.url + (body ? "  (body " + bytesText(String(body).length) + ")" : "")
            + (rec.headerNames.length > 0 ? "  headers: {" + rec.headerNames.join("; ") + "}" : "")
            + "  (in flight: " + n + ")");
        return origSend.apply(x, arguments);
    });

    wrap("abort", function () {
        if (!rec.done) {
            rec.done = true;
            delete _pending[rec.id];
            net(component, "✖ #" + rec.id + " " + rec.host + " [" + label + "] aborted after " + (Date.now() - rec.t0) + " ms");
            _queueSettleCheck();
        }
        return origAbort.apply(x, arguments);
    });
}

function _finish(x, rec) {
    if (rec.done)
        return;
    rec.done = true;
    delete _pending[rec.id];
    var ms = Date.now() - rec.t0;
    var status = 0, statusText = "", text = "", ctype = "";
    try {
        status = x.status;
    } catch (e) {}
    try {
        statusText = x.statusText || "";
    } catch (e) {}
    try {
        text = x.responseText || "";
    } catch (e) {}
    try {
        ctype = x.getResponseHeader("content-type") || "";
    } catch (e) {}

    // 304 Not Modified is the normal answer to a conditional request (If-Modified-Since), not a failure
    var ok = (status >= 200 && status < 300) || status === 304;
    var cyc = rec.cycle;
    if (cyc) {
        cyc.done++;
        cyc.bytes += text.length;
        if (!ok)
            cyc.failed++;
        var h = cyc.hosts[rec.host] || (cyc.hosts[rec.host] = {
                count: 0,
                ms: 0
            });
        h.count++;
        h.ms += ms;
        if (!cyc.slowest || ms > cyc.slowest.ms)
            cyc.slowest = {
                ms: ms,
                what: rec.host + " [" + rec.label + "]"
            };
    }

    var line = (ok ? "← #" : "✖ #") + rec.id + " " + rec.host + " [" + rec.label + "] HTTP " + status + (statusText ? " " + statusText : "") + " in " + ms + " ms, " + bytesText(text.length) + (ctype ? ", " + ctype.split(";")[0] : "");
    if (ok) {
        net(rec.component, line);
    } else {
        // A failing request is worth seeing even without debug mode's other output,
        // but only requests created while debug mode was on get here at all.
        warn(rec.component, line + " - " + statusHint(status));
        if (text.length > 0)
            warn(rec.component, "  #" + rec.id + " response body: " + snippet(text, 400));
    }

    // (not worked out at all when the lines would not be printed: parsing a large body costs)
    if (_enabled && _off.network !== true && shows(rec.component)) {
        // Headers that matter when diagnosing limits / caching / redirects
        try {
            var hv = [];
            for (var i = 0; i < _INTERESTING_HEADERS.length; i++) {
                var n = _INTERESTING_HEADERS[i];
                if (n === "content-type" || n === "content-length")
                    continue;
                var v = x.getResponseHeader(n);
                if (v)
                    hv.push(n + ": " + snippet(v, 80));
            }
            if (hv.length > 0)
                log(rec.component, "  #" + rec.id + " response headers: " + hv.join("; "));
        } catch (e) {}
        // What came back, structurally (JSON only, bounded size, after timing was taken)
        if (ok && text.length > 0 && text.length < 1500000 && (/json/i.test(ctype) || /^\s*[\[{]/.test(text))) {
            try {
                log(rec.component, "  #" + rec.id + " JSON: " + shape(JSON.parse(text)));
            } catch (e) {
                log(rec.component, "  #" + rec.id + " body is not valid JSON: " + snippet(text, 160));
            }
        } else if (ok && text.length > 0 && !/json/i.test(ctype)) {
            log(rec.component, "  #" + rec.id + " body starts: " + snippet(text, 160));
        }
    }
    _queueSettleCheck();
}

var _holds = 0;                 // answers that are handed over from memory on the next turn (see hold())

/** An answer that needs no request (shared GET helper) is delivered on the next turn: until then the
 *  refresh cycle must not count as settled, because the code that receives it may start further requests. */
function hold() {
    if (_enabled)
        _holds++;
}
function release() {
    if (_holds > 0) {
        _holds--;
        _queueSettleCheck();
    }
}

function _pendingCount() {
    var n = 0;
    for (var k in _pending)
        n++;
    return n;
}

/** Lists requests that were sent but never answered (useful when something hangs). */
function logPending(component) {
    if (!_enabled)
        return;
    var n = 0;
    for (var k in _pending) {
        var r = _pending[k];
        n++;
        log(component, "  still waiting: #" + r.id + " " + r.method + " " + r.host + " [" + r.component + "/" + r.label + "] for " + (Date.now() - r.t0) + " ms");
    }
    if (n === 0)
        log(component, "  no requests in flight");
}

// ── Refresh cycles: "how long until everything is loaded" ───────────────────

/**
 * Called when a full refresh starts. Every request sent from now on is
 * counted towards this cycle; once the last one has been answered the cycle
 * is reported (wall time, requests, failures, slowest request, per host).
 */
function cycleBegin(component, reason, info) {
    if (!_enabled)
        return;
    if (_cycle && !_cycle.reported)
        log(component, "Refresh cycle #" + _cycle.id + " superseded by a new one after " + (Date.now() - _cycle.t0) + " ms (" + _cycle.done + "/" + _cycle.requests + " requests had answered)");
    // forget requests that never answered in a previous cycle
    var cutoff = Date.now() - 120000;
    for (var k in _pending)
        if (_pending[k].t0 < cutoff)
            delete _pending[k];
    _cycle = {
        id: ++_cycleSeq,
        t0: Date.now(),
        requests: 0,
        done: 0,
        failed: 0,
        bytes: 0,
        hosts: {},
        slowest: null,
        reported: false,
        reason: reason || ""
    };
    log(component, "━━ Refresh cycle #" + _cycle.id + " started" + (reason ? " (" + reason + ")" : "") + (info ? " - " + info : ""));
    // Requests sent a moment before the cycle began (the hourly forecast asked for by the notification check or at
    // startup) are answered during it and belong to its totals - otherwise the requests/KB figures come out too low.
    var adopted = 0;
    var now0 = Date.now();
    for (var id in _pending) {
        var pr = _pending[id];
        if (!pr.done && pr.cycle !== _cycle && now0 - pr.t0 < 3000) {
            pr.cycle = _cycle;
            _cycle.requests++;
            adopted++;
        }
    }
    if (adopted > 0)
        log(component, "   " + adopted + " request(s) sent just before this cycle are counted in it");
}

function _queueSettleCheck() {
    // Deferred, because a provider's response handler typically starts the next
    // request (fallback provider, backfill…) right after we logged this one.
    if (_settleQueued)
        return;
    _settleQueued = true;
    try {
        Qt.callLater(_settleCheck);
    } catch (e) {
        _settleQueued = false;
        _settleCheck();
    }
}

function _settleCheck() {
    _settleQueued = false;
    if (!_enabled || !_cycle || _cycle.reported)
        return;
    if (_pendingCount() > 0 || _holds > 0 || _cycle.requests === 0)
        return;
    var c = _cycle;
    c.reported = true;
    var ms = Date.now() - c.t0;
    log("Refresh", "━━ Refresh cycle #" + c.id + " settled in " + ms + " ms: " + c.requests + " request(s), " + (c.done - c.failed) + " ok, " + c.failed + " failed, " + bytesText(c.bytes) + " received" + (c.slowest ? "; slowest: " + c.slowest.what + " " + c.slowest.ms + " ms" : ""));
    var hostLines = [];
    for (var h in c.hosts)
        hostLines.push(h + " ×" + c.hosts[h].count + " (avg " + Math.round(c.hosts[h].ms / c.hosts[h].count) + " ms)");
    if (hostLines.length > 0)
        log("Refresh", "   per host: " + hostLines.join(", "));
    if (!_startupReported) {
        _startupReported = true;
        mark("Startup", "first refresh cycle fully settled", "all data requests answered " + now() + " ms after the widget started");
        log("Startup", "★ WIDGET READY: first complete load took " + now() + " ms from widget start (the refresh itself: " + ms + " ms)");
        timeline("Startup");
    }
}

// ── Data summaries ──────────────────────────────────────────────────────────

/** One-line description of a staged weatherData object. */
function weatherSummary(d) {
    if (!d)
        return "(none)";
    function n(v, digits) {
        // -9999 is the widget's "this provider has no such value" marker (W.NOT_SUPPORTED), shown as n/a
        if (v === -9999)
            return "n/a";
        return (v === undefined || v === null || isNaN(v)) ? "--" : (digits !== undefined ? Number(v).toFixed(digits) : v);
    }
    return "temp=" + n(d.temperatureC, 1) + "°C feels=" + n(d.apparentC, 1) + "°C code=" + n(d.weatherCode) + " wind=" + n(d.windKmh, 1) + "km/h@" + n(d.windDirection) + "° hum=" + n(d.humidityPercent) + "% press=" + n(d.pressureHpa, 0) + "hPa uv=" + n(d.uvIndex, 1) + " vis=" + n(d.visibilityKm, 1) + "km precip=" + (d.precipMmh === -9999 ? "n/a" : n(d.precipMmh, 1) + "mm/h") + " sunrise=" + (d.sunriseTimeText || "--") + " sunset=" + (d.sunsetTimeText || "--") + " daily=" + (d.dailyData ? d.dailyData.length : 0) + " day(s)";
}

/** Lists which numeric fields of weatherData are missing (NaN/undefined). */
function missingFields(d) {
    if (!d)
        return "";
    var keys = ["temperatureC", "apparentC", "humidityPercent", "windKmh", "windDirection", "pressureHpa", "dewPointC", "visibilityKm", "precipMmh", "uvIndex", "snowDepthCm"];
    var miss = [];
    for (var i = 0; i < keys.length; i++) {
        var v = d[keys[i]];
        if (v === -9999)
            miss.push(keys[i] + " (not offered by this provider)");
        else if (v === undefined || v === null || (typeof v === "number" && isNaN(v)))
            miss.push(keys[i]);
    }
    return miss.join(", ");
}
