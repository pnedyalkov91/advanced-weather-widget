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
 * aemet.js - AEMET OpenData (Agencia Estatal de Meteorología, Spain)
 * current + hourly fetcher.
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 * W (weather.js) is passed as a parameter by the caller.
 *
 * SPAIN ONLY: AEMET has zero coverage outside Spain. Every entry point below
 * re-checks service._isSpainLocation() itself (via _resolveMunicipio) rather
 * than trusting the caller, since this module can be reached either through
 * the "adaptive" chain (already gated to Spain by WeatherService.refreshNow)
 * or by the user explicitly picking "aemet" as weatherProvider for a
 * non-Spain location - the latter has no upstream gate.
 *
 * Requires a free API key from
 * https://opendata.aemet.es/centrodedescargas/altaUsuario - stored as
 * Cfg.of(Plasmoid.id).aemetApiKey and read via service._aemetKey().
 *
 * TWO QUIRKS THAT ARE EASY TO GET WRONG AND HAVE NO IN-BAND DOCUMENTATION:
 *
 * 1. The prediccion/especifica/* endpoints are "self-discovery" pointers,
 *    not the payload itself: the first GET returns
 *    {"estado":200,"datos":"<url>","metadatos":"<url>"} and the real JSON
 *    lives at the "datos" URL, which must be fetched with a second,
 *    separate GET. That URL is short-lived/single-use - it is never cached
 *    or reused across refreshes; _fetchAemetJson() below redoes both hops
 *    every single call.
 *    The /api/maestro/* family does NOT work this way: municipios (and
 *    municipio/{id}) return the payload directly in the first response.
 *    _fetchAemetJson() therefore branches on whether "datos" is actually
 *    present rather than assuming it always is.
 *
 * 2. The payload at the "datos" URL is encoded ISO-8859-15, per a captured
 *    real response's declared Content-Type - close enough to plain
 *    ISO-8859-1/Latin-1 that it makes no visible difference for Spanish
 *    text specifically (none of á/é/í/ó/ú/ñ/¿/¡ fall in the handful of
 *    symbol slots the two encodings disagree on) - not UTF-8, and every one
 *    of those characters in sky-condition descriptions and place names
 *    comes back mangled without correcting for this. overrideMimeType() is
 *    used to force the correct decoding; it requires Qt 6.6+ (Plasma 6's
 *    XMLHttpRequest gained it "since 6.6"), so the call is wrapped in
 *    try/catch and degrades to (slightly garbled) UTF-8 on older Qt rather
 *    than failing the request outright. The charset actually requested is
 *    ISO-8859-1, not -15, because Qt 6 only recognises the former - see
 *    AEMET_CHARSET below for why that makes no difference here.
 *
 * MUNICIPALITY RESOLUTION: forecasts are requested by 5-digit INE municipio
 * code, not lat/lon. There is no reverse-geocoding endpoint on AEMET's side,
 * so the nearest entry to the configured coordinates is picked (Haversine
 * distance) out of a LOCAL, BUNDLED snapshot of the ~8,100-entry
 * /api/maestro/municipios master list - see providers/weather/data/aemetMunicipios.js
 * for how it's generated and why its "id" field (not "id_old") is the
 * correct one. This used to be a live ~1 MB fetch, refetched once per
 * session; bundling it removes that fetch from AEMET's network footprint
 * entirely (it was the single largest and most failure-prone of the
 * requests a cold-start refresh needed, and cost extra 429-quota on retry).
 * The resolved id itself is additionally cached keyed by rounded
 * coordinates and written through to Cfg.of(Plasmoid.id) (see
 * _resolveMunicipio), so a repeat lookup for the same location doesn't even
 * repeat the (now free, but not instant on ~8,100 entries) nearest-match
 * scan.
 *
 * 429 (rate limit) DEFENSE: beyond the master-list fetch above being gone
 * entirely, two more pieces work together here to keep this widget's own
 * request volume well under AEMET's documented ~50 req/min-per-key limit:
 * _aemetBudgetOk()/_aemetBudgetRecord() below cap this session to
 * AEMET_REQUEST_BUDGET_PER_MIN requests in any trailing 60 s window,
 * refusing (as a synthetic rate-limit) rather than sending a request that
 * would likely just be rejected anyway and still count against the quota;
 * and WeatherService.qml's _aemetAutoRetryTimer now backs off exponentially
 * on repeated failure instead of a fixed 15 s retry - see its own comment
 * for why the fixed interval could alone reach ~32 req/min from sustained
 * failure on this widget's own retries, before another instance or a
 * genuinely busy refresh schedule is even considered.
 *
 * FIELD NAMES VERIFIED AGAINST: AEMET's own schema-description ("sh/...")
 * documents - fetched directly (they need no API key, unlike the actual data
 * endpoints): https://opendata.aemet.es/opendata/sh/dfd88b22 (daily) and
 * https://opendata.aemet.es/opendata/sh/93a7c63d (hourly). These documents
 * describe wind as two separate fields on both endpoints - "viento"
 * ({periodo, direccion, velocidad}) and "rachaMax" ({periodo, value}, gust
 * only) - which is what this comment used to say, having corrected an
 * earlier inference-based guess of one combined "vientoAndRachaMax" field
 * (a name that turned out to be a downstream R package's tidied *column*
 * name, not an AEMET JSON key, on this document's evidence).
 *
 * A real captured hourly response (2026-09-28, Madrid, saved as this
 * conversation's reference) proved that "correction" wrong for the HOURLY
 * endpoint specifically: it actually returns wind under one combined
 * "vientoAndRachaMax" array after all - interleaving a {direccion,
 * velocidad} entry and a separate gust-only {value} entry under the same
 * "periodo" - with direccion/velocidad each wrapped in a single-element
 * array (["NE"], ["5"]), not the plain scalar strings the schema doc
 * implies. See _windEntries() for exactly how this is unpacked. The
 * schema document is AEMET's own, but is evidently not a live contract - it
 * describes the field shape now confirmed wrong for hourly, and is left
 * unverified (still assumed correct) for daily, which has not had a real
 * capture checked against it. If daily wind ever looks off, that document
 * is exactly as suspect there as it was here, and the fix is the same:
 * get one real "diaria" response and check it directly rather than trust
 * the schema doc.
 *
 * Also caught by the schema documents originally: "uvMax" is a
 * single-entry array ([{value}]), not a bare scalar, and the hourly
 * endpoint's "probPrecipitacion" is keyed by 6-hour blocks in "HHHH" form
 * (e.g. "0107" = 01:00-07:00), not by hour - see _rangeContainsHour(). The
 * same real capture above also confirmed hourly "precipitacion" can hold
 * the non-numeric sentinel "Ip" ("Inapreciable"/trace) in place of a
 * number - see _precipMmValue(). Secondary, non-authoritative cross-checks
 * used earlier: the Go client github.com/rubiojr/aemet-go, the Python
 * client github.com/pablo-moreno/python-aemet, and
 * PranshulGG/WeatherMaster#1030 (a Kotlin implementation tested against
 * real endpoints with a real key, and also where the ISO-8859-15 charset
 * above comes from).
 */

.import "../../js/core/debug.js" as Dbg
.import "../../js/network/refusals.js" as Refusals
.import "../common.js" as Common

// ── Geometry helpers ─────────────────────────────────────────────────────

/**
 * Parses an AEMET-style compact sexagesimal coordinate string ("394924N",
 * "025309E") into decimal degrees. Only used as a last-resort fallback -
 * see _muniLat/_muniLon - since both the trimmed bundle and AEMET's raw
 * master list normally provide decimal degrees directly.
 */
function _dmsToDecimal(coord) {
    if (!coord) return NaN;
    var s = String(coord).trim();
    if (s.length < 7) return NaN;
    var dir = s.charAt(s.length - 1).toUpperCase();
    var digits = s.substring(0, s.length - 1);
    var deg = parseInt(digits.substring(0, 2), 10);
    var min = parseInt(digits.substring(2, 4), 10);
    var sec = parseInt(digits.substring(4, 6), 10);
    if (isNaN(deg) || isNaN(min) || isNaN(sec)) return NaN;
    var dec = deg + min / 60 + sec / 3600;
    return (dir === "S" || dir === "W") ? -dec : dec;
}

// Accepts either shape: the trimmed local bundle's {lat, lon} (see
// providers/weather/data/aemetMunicipios.js), or AEMET's raw /api/maestro/municipios
// field names (latitud_dec/longitud_dec, DMS latitud/longitud as a last
// resort) - so these keep working unchanged if the bundle is ever
// regenerated straight from a raw API response instead of the trimmed form.
function _muniLat(entry) {
    if (typeof entry.lat === "number") return entry.lat;
    var v = parseFloat(entry.latitud_dec);
    return isNaN(v) ? _dmsToDecimal(entry.latitud) : v;
}
function _muniLon(entry) {
    if (typeof entry.lon === "number") return entry.lon;
    var v = parseFloat(entry.longitud_dec);
    return isNaN(v) ? _dmsToDecimal(entry.longitud) : v;
}

function _nearestMunicipio(list, lat, lon) {
    var best = null, bestDist = Infinity;
    for (var i = 0; i < list.length; i++) {
        var e = list[i];
        var mLat = _muniLat(e), mLon = _muniLon(e);
        if (isNaN(mLat) || isNaN(mLon)) continue;
        var d = Common.haversineKm(lat, lon, mLat, mLon);
        if (d < bestDist) { bestDist = d; best = e; }
    }
    return best;
}

function _roundKey(lat, lon) {
    return Number(lat).toFixed(2) + "," + Number(lon).toFixed(2);
}

// ── Location-local time ──────────────────────────────────────────────────

/**
 * AEMET's hourly "periodo" values are in the forecast location's own wall
 * clock, not UTC and not the machine running this widget's clock - using
 * (new Date()).getHours() directly picks the WRONG hour's reading whenever
 * the widget's system timezone differs from the configured location's (e.g.
 * checking Madrid from a machine set to Sofia time is a real, easy-to-hit
 * one-hour-plus offset, and grows far larger for e.g. Canary Islands
 * locations at UTC+0/+1 checked from central Europe). service.timezone is
 * the IANA zone name already resolved for the active location (see
 * WeatherService.qml's `timezone` property, filled in by the same location
 * search that resolves countryCode) - Intl.DateTimeFormat with that zone
 * gives the correct local hour directly and handles DST automatically.
 * Falls back to the system clock if timezone is unset or Intl throws.
 */
function _locationHourString(service) {
    var tz = service.timezone;
    if (tz) {
        try {
            var fmt = new Intl.DateTimeFormat("en-GB", { timeZone: tz, hour: "2-digit", hourCycle: "h23" });
            var hn = parseInt(fmt.format(new Date()), 10);
            if (!isNaN(hn))
                return ("0" + (hn % 24)).slice(-2);
        } catch (e) {
            // Unknown/unsupported IANA zone, or Intl unavailable - fall through.
        }
    }
    return ("0" + (new Date()).getHours()).slice(-2);
}

/**
 * Current UTC offset in whole hours for the forecast location, derived by
 * comparing its local hour (above) against the UTC hour right now - this
 * naturally accounts for DST without separately tracking it. Needed because
 * AEMET's own documentation (aemet.es/en/eltiempo/prediccion/municipios/
 * ayuda) states plainly that "six-hourly intervals or greater correspond to
 * UTC times" - only the hour-by-hour "01".."23" timeline is already local.
 * That means the 6-hour-block period keys (daily's estadoCielo/viento/
 * rachaMax, hourly's probPrecipitacion/probTormenta/probNieve/rachaMax) need
 * shifting by this offset before comparing against a local hour; the
 * hour-keyed fields (temperatura, humedadRelativa, hourly's viento/
 * estadoCielo/precipitacion) do not and are untouched by this.
 */
function _locationUtcOffsetHours(service) {
    var localH = parseInt(_locationHourString(service), 10);
    var utcH = (new Date()).getUTCHours();
    var diff = localH - utcH;
    if (diff > 12) diff -= 24;
    if (diff < -12) diff += 24;
    return diff;
}

/** Today's date, as YYYY-MM-DD, in the forecast location's own timezone -
 *  same fallback behavior as _locationHourString. */
/** Today's date, as YYYY-MM-DD, in the forecast location's own timezone -
 *  same fallback behavior as _locationHourString. Built from formatToParts()
 *  rather than trusting en-CA's default separator/ordering to stay
 *  "YYYY-MM-DD" on every ICU build - a locale-format mismatch here would
 *  make _alignDaysToToday's string comparison silently wrong, potentially
 *  filtering out every entry (including today) and turning into a hard
 *  "Failed: AEMET" for a reason that has nothing to do with AEMET itself. */
function _locationDateString(service) {
    var tz = service.timezone;
    if (tz) {
        try {
            var parts = new Intl.DateTimeFormat("en-US", {
                timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit"
            }).formatToParts(new Date());
            var y, m, dd;
            parts.forEach(function (p) {
                if (p.type === "year") y = p.value;
                else if (p.type === "month") m = p.value;
                else if (p.type === "day") dd = p.value;
            });
            if (y && m && dd) return y + "-" + m + "-" + dd;
        } catch (e) {
            // Unknown/unsupported IANA zone, formatToParts unavailable, or Intl unavailable - fall through.
        }
    }
    var d = new Date();
    return d.getFullYear() + "-" + ("0" + (d.getMonth() + 1)).slice(-2) + "-" + ("0" + d.getDate()).slice(-2);
}

/**
 * Drops any leading entries in a "dia" array that are dated before today in
 * the forecast location's timezone, so index 0 is reliably today rather
 * than whatever AEMET's own elaboration schedule happens to have as its
 * first entry. This is what was behind "today's forecast is broken" /
 * "Today" showing yesterday's date and yesterday's evening hours: AEMET's
 * product doesn't roll its own dia[0] over onto the new calendar day
 * exactly at local midnight, so for a window after midnight (length
 * unconfirmed - could be anywhere from minutes to a few hours depending on
 * their elaboration schedule) dia[0] can still legitimately be yesterday.
 * Every other place in this file already keys off dateStr/fecha rather than
 * a bare array index, so this one alignment step is enough to fix it
 * everywhere index 0 is used as "today" (current-conditions, UV backfill,
 * sunrise/sunset, and the daily array itself all flow through here).
 */
function _alignDaysToToday(dias, service) {
    if (!dias || dias.length === 0) return dias;
    var todayStr = _locationDateString(service);
    for (var i = 0; i < dias.length; i++) {
        if ((dias[i].fecha || "").substr(0, 10) >= todayStr)
            return dias.slice(i);
    }
    return dias; // nothing matched today-or-later - return as-is rather than empty
}

// ── Numeric helpers ──────────────────────────────────────────────────────

// AEMET represents "no data" as either a missing key or a bare null,
// depending on the field - route every field access through this so a null
// doesn't silently become 0 on a QML "real" property (see the identical
// concern/fix documented in openMeteo.js's _num()).
/**
 * Converts an AEMET field value to a real JS number, treating null/
 * undefined/"no data" consistently as NaN - never silently 0, so a missing
 * reading doesn't get plotted or averaged as if it were a genuine zero (see
 * openMeteo.js's identical concern/fix).
 *
 * AEMET's JSON encodes every numeric field as a STRING ("26", "0.1", "-3"),
 * never a JSON number. This used to return that string completely
 * unconverted, which happened to look fine wherever the value only ever
 * reached an implicitly-coercing context (Math.round(), multiplication/
 * division, QML's own property-assignment coercion into a typed `real`
 * role) - but breaks in at least two ways that don't coerce: a direct
 * method call like precipValue()'s mmh.toFixed(1) throws outright on a
 * string (strings have no .toFixed), and a bare `>`/`<` comparison between
 * two numeric strings compares them LEXICOGRAPHICALLY, not numerically -
 * "9" > "10" is true as strings. That second one was a real, silent bug in
 * _maxValue()'s same-day UV max: any day whose UV crossed from single into
 * double digits (a normal summer reading) could have picked the wrong,
 * lower value as "the max". parseFloat() converts properly, and also
 * disposes of the one AEMET-specific non-numeric sentinel seen in the wild
 * - precipitacion's "Ip" ("Inapreciable" / trace amount) - by falling
 * through to the NaN branch below rather than returning "Ip" unconverted;
 * see _precipMmValue() for where a trace reading is instead given a real,
 * small nonzero value rather than being discarded as NaN.
 */
function _num(v) {
    if (v === null || v === undefined) return NaN;
    if (typeof v === "number") return v; // already a number (possibly already NaN) - nothing to convert
    var n = parseFloat(v);
    return isNaN(n) ? NaN : n;
}

// Same "no data" concern as _num() above, but for estadoCielo's string sky
// code rather than a numeric field: AEMET can legitimately send
// {"periodo":"...","value":null} for a low-confidence distant period (later
// days of the daily product, later hours of the hourly one), and passing a
// bare null through to W.aemetSkyToWmo()/aemetSkyIsDay() - functions that
// expect a string and weren't written expecting this AEMET-specific null -
// risks throwing there instead of just mapping to "unknown", which previously
// could silently abort fetchCurrent's combine() partway through (before
// anything is written to weatherRoot) and leave the widget stuck showing
// nothing, forever, with no error - see combine()'s own try/catch below for
// the backstop in case a still-unanticipated shape does the same thing.
function _skyValue(entry) {
    return (entry && entry.value != null) ? entry.value : "";
}

/**
 * Returns a normalized {periodo, direccion, velocidad} array from AEMET's
 * hourly "vientoAndRachaMax" field, so it can be handed straight to the
 * existing _findByPeriod()/_nearestHourEntry() helpers exactly like any
 * other hour-keyed field (rather than duplicating their period-matching or
 * nearest-hour-fallback logic here).
 *
 * Confirmed against a real captured response (2026-09-28, Madrid): unlike
 * the daily product's separate "viento" field this file's header comment
 * describes, the hourly product keeps wind under a single
 * "vientoAndRachaMax" array that interleaves TWO different entry shapes
 * under the SAME "periodo" key - one carrying {direccion, velocidad} (that
 * hour's average wind) immediately followed by one carrying only {value}
 * (that hour's gust/racha, km/h - not surfaced here, since ForecastView's
 * hourly cards have no gust slot; see the daily product's own separate
 * rachaMax for where gust IS used). This keeps only the entries that
 * actually have a "direccion"/"velocidad" key, dropping the gust-only ones,
 * and unwraps direccion/velocidad from the single-element arrays this
 * product holds them in (["NE"], ["5"]) - unlike the daily product's plain
 * scalar strings - so every caller can keep treating a match like the daily
 * product's plain {direccion, velocidad} shape.
 */
function _windEntries(arr) {
    if (!arr) return [];
    var out = [];
    for (var i = 0; i < arr.length; i++) {
        var e = arr[i];
        if (e.direccion === undefined && e.velocidad === undefined) continue; // the gust-only entry sharing this hour's periodo
        out.push({
            periodo: (e.periodo !== undefined) ? e.periodo : e.hora,
            direccion: Array.isArray(e.direccion) ? e.direccion[0] : e.direccion,
            velocidad: Array.isArray(e.velocidad) ? e.velocidad[0] : e.velocidad
        });
    }
    return out;
}

/**
 * AEMET's hourly precipitacion can hold "Ip" - "Inapreciable": precipitation
 * occurred but was too light to give a numeric mm reading. _num() alone
 * turns "Ip" into NaN (it isn't a parseable number), and every consumer's
 * isNaN() guard then treats that exactly like "no data" - silently
 * discarding the fact that AEMET is reporting real, if trace, precipitation
 * (a genuinely different situation from a dry hour with no data at all).
 * Mapped instead to a small nonzero placeholder, matching how "trace"
 * readings are conventionally represented in weather data, so it displays
 * as e.g. "0.1 mm" rather than disappearing into "--".
 */
function _precipMmValue(entry) {
    if (!entry) return NaN;
    if (entry.value === "Ip") return 0.1;
    return _num(entry.value);
}

function _aemetDirToDegrees(dir, W) {
    if (!dir) return NaN;
    var d = String(dir).toUpperCase().trim();
    if (d === "C") return NaN; // "Calma" (calm) - no defined direction
    return W.compassToDegrees(d);
}

// ── Client-side request budget (defends against 429s) ────────────────────

/**
 * AEMET's currently documented account-wide limit is 40 req/min per key
 * (confirmed against its published FAQ), "with possible additional
 * restrictions per resource" - i.e. this specific forecast endpoint could
 * be capped lower than the account-wide figure, and AEMET doesn't publish
 * that narrower number. A real-world test still got an immediate 429 on
 * every hop after a full 5-minute idle wait, which a clean 40/min sliding
 * window starting from zero shouldn't produce - consistent with either a
 * stricter per-resource cap, a longer-than-60s cooldown once triggered, or
 * another consumer of the same key (another instance of this widget on a
 * second panel/desktop, each with its own independent budget here, since
 * this tracks requests per WeatherService instance, not per AEMET account).
 *
 * This widget's own worst case - both products (daily+hourly, each a
 * two-hop request) failing and each hop retrying once via _fetchAemetJsonR -
 * is 8 requests per refresh attempt; repeated every 15 s by the old
 * fixed-interval auto-retry that used to sit in WeatherService.qml, that
 * alone reached ~32 req/min from this widget doing nothing but retrying
 * itself. Capping requests actually sent in any trailing 60 s window -
 * refusing the rest as a synthetic rate limit rather than sending them
 * anyway - keeps this widget from ever being the one pushing its own key
 * over the edge. Set well under the documented 40 (not just under it) since
 * a normal refresh only ever needs 4 requests every 15-20 minutes regardless -
 * this budget exists purely to cap pathological retry storms, not to permit
 * legitimate headroom up to the documented limit, so there's no cost to
 * setting it low and real margin to gain if the per-resource cap turns out
 * to be tighter than 40.
 */
var AEMET_REQUEST_BUDGET_PER_MIN = 16;

/** True if sending one more request now would stay within budget. Also
 *  prunes the log to the last 60 s as a side effect, so the array on
 *  `service` never grows unbounded. */
function _aemetBudgetOk(service) {
    var now = Date.now();
    var log = (service._aemetRequestLog || []).filter(function (t) { return now - t < 60000; });
    service._aemetRequestLog = log;
    return log.length < AEMET_REQUEST_BUDGET_PER_MIN;
}

function _aemetBudgetRecord(service) {
    var log = service._aemetRequestLog || [];
    log.push(Date.now());
    service._aemetRequestLog = log;
    Dbg.log("AEMET", "request budget: " + log.length + "/" + AEMET_REQUEST_BUDGET_PER_MIN + " requests used in the last 60 s (AEMET allows roughly 40-50/min per key)");
}

/**
 * ISO-8859-1, not the ISO-8859-15 AEMET actually declares. Qt 6 replaced
 * QTextCodec with QStringConverter, which only knows UTF-8/16/32, Latin-1
 * and System - and an unrecognised charset name is NOT an error there:
 * QQmlXMLHttpRequest::findTextDecoder() silently falls through to
 * QStringDecoder(Utf8). So asking for "ISO-8859-15" got UTF-8 decoding of
 * Latin-1 bytes (mojibake in place names) rather than the graceful
 * degradation the try/catch was meant to provide. The two encodings differ
 * only in a handful of symbol slots - none of á/é/í/ó/ú/ñ/¿/¡ - so
 * Latin-1 is exactly right for Spanish text and is a name Qt recognises.
 */
var AEMET_CHARSET = "text/plain; charset=ISO-8859-1";

/**
 * `service` is threaded through purely so a 429 on either hop can be
 * recorded (service._aemetRateLimited) - AEMET returns this when its
 * documented ~50 req/min-per-key limit is hit, and without flagging it
 * specifically, a rate-limited refresh looked identical to any other
 * failure ("Failed: AEMET"), with no way for the person to tell "wait a
 * moment" apart from "something is actually broken".
 */
// Strips "?api_key=..." before a URL ever reaches console.warn - the key is
// a live credential, and these diagnostics exist to be pasted into bug
// reports/chat, not to leak it there. (The second-hop "datos" URLs AEMET
// returns never carry the key at all, so only first-hop URLs need this.)
function _redactKey(url) {
    return String(url).replace(/([?&]api_key=)[^&]+/i, "$1<redacted>");
}

// AEMET's own documented limit is 40 req/min account-wide, "with possible
// additional restrictions per resource" (per its published FAQ) - i.e. this
// specific forecast endpoint could have a stricter cap than the account-wide
// figure, undocumented as to its exact value. If AEMET sends a Retry-After
// header on a 429, that is ground truth for how long IT thinks the block
// lasts - far better than guessing from AEMET_AUTO_RETRY's own backoff
// schedule. Logged so a real value shows up next time this happens instead
// of us continuing to infer purely from wait-and-see reports.
function _retryAfterSeconds(xhr) {
    try {
        var v = xhr.getResponseHeader("Retry-After");
        if (!v) return null;
        var n = parseInt(v, 10);
        return isNaN(n) ? null : n;
    } catch (e) { return null; }
}

function _urlKey(url) {
    var m = String(url).match(/[?&]api_key=([^&]+)/);
    return m ? decodeURIComponent(m[1]) : "";
}

// AEMET answers 401 for a key it will not take, with the reason in the body:
// {"descripcion": "La API Key ha expirado. Genere una nueva API Key", "estado": 401}.
// Keys expire 3 months after creation, and no retry can bring one back.
function _keyRefused(service, url, status, body) {
    var expired = /expirad|caducad/i.test(body || "");
    Refusals.note("aemet", status, _urlKey(url), expired);
    service.weatherRoot.aemetKeyProblem = expired ? "expired" : "rejected";
}

function _fetchAemetJson(url, service, cb) {
    var refusal = Refusals.active("aemet", _urlKey(url));
    if (refusal) {
        Refusals.logSkip("AEMET", _redactKey(url), refusal);
        service.weatherRoot.aemetKeyProblem = refusal.expired ? "expired" : "rejected";
        cb(null);
        return;
    }
    if (!_aemetBudgetOk(service)) {
        // Treat exactly like a real 429: AEMET would very likely reject this
        // anyway (we're already at this widget's own self-imposed ceiling
        // for the last 60 s), and a rejected request still counts against
        // the same per-minute quota as an accepted one - so don't send it.
        Dbg.warn("AEMET", "request budget exhausted (" + AEMET_REQUEST_BUDGET_PER_MIN + "/min) - skipping:", _redactKey(url));
        service._aemetRateLimited = true;
        service.weatherRoot.aemetRateLimited = true;
        cb(null);
        return;
    }
    _aemetBudgetRecord(service);
    var meta = Dbg.xhr("AEMET", "hop 1/2 (pointer)");
    meta.open("GET", url);
    try { meta.overrideMimeType(AEMET_CHARSET); } catch (e) {}
    meta.onreadystatechange = function () {
        if (meta.readyState !== XMLHttpRequest.DONE) return;
        if (meta.status === 429) {
            Dbg.warn("AEMET", "HTTP 429 (rate limited) on first hop:", _redactKey(url), "- Retry-After:", _retryAfterSeconds(meta), "s (null = header not sent)");
            service._aemetRateLimited = true; service.weatherRoot.aemetRateLimited = true; cb(null); return;
        }
        if (meta.status !== 200) {
            Dbg.warn("AEMET", "first hop failed, HTTP " + meta.status + ":", _redactKey(url), "- body:", (meta.responseText || "").substring(0, 300));
            if (meta.status === 401 || meta.status === 403)
                _keyRefused(service, url, meta.status, meta.responseText);
            cb(null); return;
        }
        var ptr;
        try { ptr = JSON.parse(meta.responseText); } catch (e) {
            Dbg.warn("AEMET", "first hop returned unparseable JSON:", _redactKey(url), "- body:", (meta.responseText || "").substring(0, 300), "-", e);
            cb(null); return;
        }

        // NOT every endpoint is a two-step pointer, despite what the header
        // comment above used to claim unconditionally: the /api/maestro/*
        // family (municipios, municipio/{id}) answers with the payload
        // itself in this first response. Demanding {estado, datos} here made
        // the municipio master-list fetch fail 100% of the time, which - via
        // the empty-list cache in _withMunicipiosList - failed every AEMET
        // refresh for the rest of the session. So: follow "datos" only when
        // it is actually there, otherwise treat this body AS the payload.
        if (!ptr || typeof ptr.datos !== "string") {
            // An error body ({"estado":404,"descripcion":"..."}) is not a
            // payload - only a missing/200 estado means "this is the data".
            if (ptr && ptr.estado !== undefined && ptr.estado !== 200) {
                Dbg.warn("AEMET", "first hop returned an AEMET error body:", _redactKey(url), "- estado:", ptr.estado, ptr.descripcion || "");
                if (ptr.estado === 401 || ptr.estado === 403)
                    _keyRefused(service, url, ptr.estado, ptr.descripcion);
                cb(null); return;
            }
            cb(ptr);
            return;
        }

        if (!_aemetBudgetOk(service)) {
            Dbg.warn("AEMET", "request budget exhausted before second hop - skipping:", ptr.datos);
            service._aemetRateLimited = true; service.weatherRoot.aemetRateLimited = true; cb(null); return;
        }
        _aemetBudgetRecord(service);
        // The "datos" pointer is short-lived and single-use - always fetch
        // it fresh, right now, never cache/reuse it across refreshes.
        var data = Dbg.xhr("AEMET", "hop 2/2 (datos)");
        data.open("GET", ptr.datos);
        try { data.overrideMimeType(AEMET_CHARSET); } catch (e) {}
        data.onreadystatechange = function () {
            if (data.readyState !== XMLHttpRequest.DONE) return;
            if (data.status === 429) {
                Dbg.warn("AEMET", "HTTP 429 (rate limited) on second hop:", ptr.datos, "- Retry-After:", _retryAfterSeconds(data), "s (null = header not sent)");
                service._aemetRateLimited = true; service.weatherRoot.aemetRateLimited = true; cb(null); return;
            }
            if (data.status !== 200) {
                Dbg.warn("AEMET", "second hop (datos) failed, HTTP " + data.status + ":", ptr.datos, "- body:", (data.responseText || "").substring(0, 300));
                cb(null); return;
            }
            try { cb(JSON.parse(data.responseText)); }
            catch (e) {
                Dbg.warn("AEMET", "second hop (datos) returned unparseable JSON:", ptr.datos, "- body:", (data.responseText || "").substring(0, 300), "-", e);
                cb(null);
            }
        };
        data.send();
    };
    meta.send();
}

/**
 * Wraps _fetchAemetJson with a single immediate retry on failure - except
 * when the failure was a 429, where retrying straight back into the same
 * rate limit would just waste another request. AEMET's OpenData API is
 * rate-limited (documented ~50 req/min per key) and a full AEMET refresh
 * needs several two-hop requests in the same short window (municipio list,
 * daily, hourly), so an occasional transient failure (dropped connection,
 * brief server hiccup) is a real, recurring possibility here specifically,
 * not just a hard error. This is what was behind "sometimes the hourly
 * forecast isn't loaded" / "sometimes I get different data on refresh" - a
 * soft hourly failure was silently falling back to the coarser
 * daily-derived baseline (see _currentFromDailyDay), which reads
 * differently on purpose. One retry, not a loop: a genuinely bad key or a
 * real outage still fails and lets the provider chain move on normally.
 */
function _fetchAemetJsonR(url, service, cb) {
    _fetchAemetJson(url, service, function (result) {
        if (result !== null) { cb(result); return; }
        if (service._aemetRateLimited || Refusals.active("aemet", _urlKey(url))) { cb(null); return; }
        _fetchAemetJson(url, service, cb);
    });
}

// ── Municipality resolution (cached on `service`, see WeatherService.qml
//    "Provider-side staging buffers") ─────────────────────────────────────

/**
 * Returns service._aemetMunicipios, populating it on first call from the
 * bundled local dataset (providers/weather/data/aemetMunicipios.js, passed in as
 * `muniData` - the qualifier Providers.qml imported that file under) rather
 * than a live /api/maestro/municipios fetch. This is now synchronous and
 * network-free: no API key needed, no 429 possible, no pending-callback
 * queue required for concurrent callers (ForecastView's "expand all days"
 * included) the way the old network version needed one.
 */
function _municipiosList(service, muniData) {
    if (service._aemetMunicipios) return service._aemetMunicipios;
    var list = (muniData && typeof muniData.list === "function") ? muniData.list() : null;
    var arr = Array.isArray(list) ? list : [];
    if (arr.length > 0) service._aemetMunicipios = arr;
    else Dbg.warn("AEMET", "Bundled municipios dataset is missing or empty - AEMET cannot resolve any location.");
    return arr;
}

// AEMET regenerates these products only "cuatro veces al día" (4x/day) per
// its own schema docs, aside from temperature which "pueden actualizarse
// más a menudo" - refetching every 10-15 minutes (a typical widget refresh
// interval) is mostly re-requesting data that hasn't changed at all. A
// generation-scoped cache alone (below) only dedupes calls within one
// refresh; this time-based one also skips the network entirely on refreshes
// that land within the window, which is the single biggest lever on
// request volume for a personal widget's normal (non-testing) usage.
var AEMET_CACHE_TTL_MS = 20 * 60 * 1000; // 20 minutes

/**
 * Ensures the daily product for `muniId` has been fetched within the last
 * AEMET_CACHE_TTL_MS, then calls cb(rawResponseOrNull). Time-based (not
 * generation-based) so it also serves refreshes that land within the
 * window, not just concurrent calls within one.
 */
function _withDailyData(service, key, muniId, cb) {
    var cache = service._aemetDailyCache;
    if (cache && cache.muniId === muniId && (Date.now() - cache.ts) < AEMET_CACHE_TTL_MS) {
        Dbg.log("AEMET", "daily forecast served from cache (" + Math.round((Date.now() - cache.ts) / 1000) + " s old, TTL " + Math.round(AEMET_CACHE_TTL_MS / 1000) + " s) - no request sent");
        cb(cache.data);
        return;
    }
    var pending = service._aemetDailyPending;
    if (pending && pending.muniId === muniId) {
        Dbg.log("AEMET", "daily forecast request already in flight - waiting for it instead of sending another");
        pending.callbacks.push(cb);
        return;
    }
    Dbg.log("AEMET", "daily forecast: cache " + (cache ? "expired or for another municipio" : "empty") + " → requesting it (2 hops)");
    service._aemetDailyPending = { muniId: muniId, callbacks: [cb] };
    _fetchAemetJsonR(_forecastBaseUrl("diaria", muniId, key), service, function (d) {
        var p = service._aemetDailyPending;
        service._aemetDailyPending = null;
        // Successes only. Caching a null alongside a fresh timestamp meant a
        // single transient failure bought AEMET_CACHE_TTL_MS of guaranteed
        // "Failed: AEMET" - served straight from the cache, with no network
        // attempt at all - which is what made this look intermittent
        // ("works, then just stops for a while") rather than broken.
        if (d) service._aemetDailyCache = { muniId: muniId, ts: Date.now(), data: d };
        var waiters = (p && p.muniId === muniId) ? p.callbacks : [cb];
        waiters.forEach(function (w) { w(d); });
    });
}

/**
 * Same as _withDailyData, for the hourly product - shared by fetchCurrent
 * (current-conditions refinement), fetchHourly (a single expanded day) and
 * fetchHourlyDirect ("expand all days"). Before this, each of those fired
 * its own independent two-hop request for the exact same ~48h product -
 * expanding all 7 days meant 7 redundant fetches (5 of which could only
 * ever come back empty, since AEMET's hourly product only covers
 * today+tomorrow) against an API rate-limited to ~50 req/min. Now every
 * caller shares one fetch (or queues behind one already in flight, or
 * reuses one from the last AEMET_CACHE_TTL_MS), so "expand all" costs at
 * most the one hourly request fetchCurrent already needed, not seven more.
 */
function _withHourlyData(service, key, muniId, cb) {
    var cache = service._aemetHourlyCache;
    if (cache && cache.muniId === muniId && (Date.now() - cache.ts) < AEMET_CACHE_TTL_MS) {
        Dbg.log("AEMET", "hourly forecast served from cache (" + Math.round((Date.now() - cache.ts) / 1000) + " s old, TTL " + Math.round(AEMET_CACHE_TTL_MS / 1000) + " s) - no request sent");
        cb(cache.data);
        return;
    }
    var pending = service._aemetHourlyPending;
    if (pending && pending.muniId === muniId) {
        Dbg.log("AEMET", "hourly forecast request already in flight - waiting for it instead of sending another");
        pending.callbacks.push(cb);
        return;
    }
    Dbg.log("AEMET", "hourly forecast: cache " + (cache ? "expired or for another municipio" : "empty") + " → requesting it (2 hops)");
    service._aemetHourlyPending = { muniId: muniId, callbacks: [cb] };
    _fetchAemetJsonR(_forecastBaseUrl("horaria", muniId, key), service, function (hd) {
        var p = service._aemetHourlyPending;
        service._aemetHourlyPending = null;
        if (hd) service._aemetHourlyCache = { muniId: muniId, ts: Date.now(), data: hd }; // successes only - see _withDailyData
        var waiters = (p && p.muniId === muniId) ? p.callbacks : [cb];
        waiters.forEach(function (w) { w(hd); });
    });
}

/** Resolves the nearest municipio's plain (no "id" prefix) INE code for the
 *  service's current lat/lon, then calls cb(id) or cb(null) on failure/
 *  non-Spain location. Result is cached keyed by rounded coordinates, like
 *  BBC's _bbcLocId/_bbcLocKey pattern, so repeat refreshes for the same
 *  location skip the nearest-match scan entirely - and, via
 *  service._persistAemetMunicipio(), is written through to
 *  Cfg.of(Plasmoid.id) so it also survives a Plasma restart without
 *  redoing that scan once more on first refresh.
 *
 *  `gen` is accepted for call-site symmetry but deliberately NOT used as a
 *  bail-out condition. It used to be, and that contradicted fetchHourly's
 *  own documented "don't abandon on a stale generation" behaviour: the
 *  check `return`ed without ever invoking cb, so a background refresh tick
 *  landing mid-resolution left an expanded Forecast day spinning forever.
 *  Nothing here is generation-sensitive anyway - the municipio is derived
 *  from the live coordinates on every call, so a late resolution is still
 *  the right answer for the still-configured location.
 *
 *  Still callback-shaped (cb) even though the lookup itself is now
 *  synchronous (see _municipiosList) - kept this way so fetchCurrent/
 *  fetchHourly/fetchHourlyDirect didn't all need reworking into a
 *  synchronous calling convention for what is, from their point of view,
 *  just "the id, eventually". */
function _resolveMunicipio(service, gen, muniData, cb) {
    if (!service._isSpainLocation()) {
        Dbg.warn("AEMET", "_resolveMunicipio: location (" + service.latitude + "," + service.longitude + ") is outside AEMET's Spain bounding-box check - not attempting AEMET.");
        cb(null); return;
    }

    var rk = _roundKey(service.latitude, service.longitude);
    if (service._aemetMuniKey === rk && service._aemetMuniId) {
        Dbg.log("AEMET", "municipio " + service._aemetMuniId + " taken from the cache for location key " + rk + " (no lookup needed)");
        cb(service._aemetMuniId);
        return;
    }

    var list = _municipiosList(service, muniData);
    if (!list || list.length === 0) {
        Dbg.warn("AEMET", "_resolveMunicipio: bundled municipios list is empty - see the earlier '[aemet] Bundled municipios dataset...' warning.");
        cb(null); return;
    }
    var nearest = _nearestMunicipio(list, service.latitude, service.longitude);
    if (!nearest) {
        Dbg.warn("AEMET", "_resolveMunicipio: no nearest municipio found for (" + service.latitude + "," + service.longitude + ") against " + list.length + " entries.");
        cb(null); return;
    }
    var id = String(nearest.id || "").replace(/^id/, "");
    if (!id) {
        Dbg.warn("AEMET", "_resolveMunicipio: nearest entry has no usable id -", JSON.stringify(nearest));
        cb(null); return;
    }
    Dbg.log("AEMET", "nearest municipio resolved from the bundled list of " + list.length + " entries: id " + id + " \"" + (nearest.nombre || nearest.name || "?") + "\" for (" + service.latitude + ", " + service.longitude + "); saved for next start");
    service._aemetMuniKey = rk;
    service._aemetMuniId = id;
    if (typeof service._persistAemetMunicipio === "function")
        service._persistAemetMunicipio(rk, id);
    cb(id);
}

// ── Field extraction shared by the daily/hourly parsers ─────────────────

function _findByPeriod(arr, key) {
    if (!arr) return null;
    for (var i = 0; i < arr.length; i++) {
        // Some AEMET fields key their per-slot entries "periodo", others
        // "hora" - climaemet's own (live-API-tested) parser checks both
        // names rather than assuming one, so this does too.
        var p = (arr[i].periodo !== undefined) ? arr[i].periodo : arr[i].hora;
        if (String(p) === String(key)) return arr[i];
    }
    return null;
}

/** Like _findByPeriod, but when there's no exact match for `hourStr` it
 *  falls back to the entry for the nearest earlier hour (wrapping past
 *  midnight), and failing that, the last entry in the array - used to pick
 *  a "right now" reading from a hh-keyed array that may not literally
 *  contain the current hour (e.g. right after the day rolls over, before
 *  AEMET's next elaboration lands). */
function _nearestHourEntry(arr, hourStr) {
    if (!arr || arr.length === 0) return null;
    var exact = _findByPeriod(arr, hourStr);
    if (exact) return exact;
    var wanted = parseInt(hourStr, 10);
    var best = null, bestDiff = Infinity;
    arr.forEach(function (e) {
        var p = (e.periodo !== undefined) ? e.periodo : e.hora;
        var h = parseInt(p, 10);
        if (isNaN(h)) return;
        var diff = wanted - h;
        if (diff < 0) diff += 24; // wrap - prefer the most recent past hour
        if (diff < bestDiff) { bestDiff = diff; best = e; }
    });
    return best || arr[arr.length - 1];
}

/**
 * Picks a single representative entry out of a day's period-block array
 * (estadoCielo/viento/rachaMax on the daily product). Days 3-7 use one
 * "00-24" block covering the whole day; days 1-2 are split into finer
 * 6-hour blocks instead ("00-06", "06-12", "12-18", "18-24", ...) with no
 * "00-24" entry at all - for those, midday ("12-18"/"12-24") is preferred
 * over just taking the first block, which would otherwise silently pick an
 * overnight ("00-06") reading (and icon) to represent the whole day.
 */
function _pickDayPeriodEntry(arr) {
    if (!arr || arr.length === 0) return null;
    return _findByPeriod(arr, "00-24") || _findByPeriod(arr, "12-18")
        || _findByPeriod(arr, "12-24") || arr[0];
}

function _maxValue(arr) {
    if (!arr || arr.length === 0) return NaN;
    var m = NaN;
    for (var i = 0; i < arr.length; i++) {
        var v = _num(arr[i].value);
        if (!isNaN(v) && (isNaN(m) || v > m)) m = v;
    }
    return m;
}

/** True when `hour` (0-23, local) falls inside a 6-hour-block period key in
 *  compact "HHHH" form (e.g. "0107" = 01:00-07:00, "1901" = 19:00-01:00
 *  wrapping past midnight). Per AEMET's own documentation, these blocks are
 *  in UTC, so utcOffsetHours (see _locationUtcOffsetHours) shifts them to
 *  local before comparing - distinct from the hour-by-hour "01".."23" keys
 *  most other hourly fields use, which are already local. */
function _rangeContainsHour(rangeKey, hour, utcOffsetHours) {
    if (!rangeKey || rangeKey.length !== 4) return false;
    var start = parseInt(rangeKey.substring(0, 2), 10);
    var end = parseInt(rangeKey.substring(2, 4), 10);
    if (isNaN(start) || isNaN(end)) return false;
    start = (start + utcOffsetHours + 24) % 24;
    end = (end + utcOffsetHours + 24) % 24;
    if (start <= end) return hour >= start && hour < end;
    return hour >= start || hour < end; // wraps past midnight
}

function _precipProbForHour(arr, hourStr, utcOffsetHours) {
    if (!arr) return null;
    var h = parseInt(hourStr, 10);
    for (var i = 0; i < arr.length; i++) {
        if (_rangeContainsHour(String(arr[i].periodo || ""), h, utcOffsetHours))
            return arr[i];
    }
    return null;
}

/** AEMET's uvMax is oddly a single-entry array ([{value}]) rather than a
 *  bare scalar, unlike every sibling field in the same "dia" object. */
function _uvMaxValue(day) {
    return (day.uvMax && day.uvMax[0]) ? _num(day.uvMax[0].value) : NaN;
}

// ── Daily ("diaria", 7-day) parsing ──────────────────────────────────────

/** The strongest gust of a vientoAndRachaMax / rachaMax list (entries with a `value`), km/h. */
function _gustNow(arr, hourStr) {
    var e = _nearestHourEntry((arr || []).filter(function (x) { return x.value !== undefined; }), hourStr);
    return e ? _num(e.value) : NaN;
}

/** The current hour's extra Details values out of the hourly product. */
function _hourExtras(today, hourStr, service) {
    var chance = _precipProbForHour(today.probPrecipitacion, hourStr, _locationUtcOffsetHours(service));
    return Common.extras({
        gustKmh: _gustNow(today.vientoAndRachaMax, hourStr),
        precipProbPct: chance ? _num(chance.value) : undefined
    });
}

/** Today's extra Details values out of the daily product. */
function _dayExtras(day) {
    var sens = day.sensTermica || {};
    return Common.extras({
        gustMaxKmh: _maxValue(day.rachaMax),
        windMaxKmh: Common.maxOf(day.viento, function (e) { return _num(e.velocidad); }),
        apparentMaxC: _num(sens.maxima),
        apparentMinC: _num(sens.minima),
        precipProbMaxPct: _maxValue(day.probPrecipitacion)
    });
}

function _buildDailyArray(dias, forecastDays, W) {
    var nd = [];
    var maxD = Math.min(forecastDays, dias.length);
    for (var i = 0; i < maxD; i++) {
        var day = dias[i];
        var temp = day.temperatura || {};
        var skyEntry = _pickDayPeriodEntry(day.estadoCielo);
        var windEntry = _pickDayPeriodEntry(day.viento);
        nd.push({
            day: Qt.formatDate(new Date(day.fecha), "ddd"),
            dateStr: (day.fecha || "").substr(0, 10),
            maxC: _num(temp.maxima),
            minC: _num(temp.minima),
            code: W.aemetSkyToWmo(_skyValue(skyEntry)),
            precipMm: W.NOT_SUPPORTED, // daily product gives a rain probability, not an accumulated mm figure
            snowCm: W.NOT_SUPPORTED,   // AEMET's only snow-related daily field is snow-line elevation, not accumulation
            precipProb: _maxValue(day.probPrecipitacion),
            windKmh: windEntry ? _num(windEntry.velocidad) : NaN,
            windDir: windEntry ? _aemetDirToDegrees(windEntry.direccion, W) : NaN,
            uvMax: _uvMaxValue(day),
            pressureHpa: W.NOT_SUPPORTED, // not in any AEMET municipio forecast product
            visibilityKm: W.NOT_SUPPORTED // not in any AEMET municipio forecast product
        });
    }
    return nd;
}

/**
 * Degraded "current conditions" derived ONLY from the daily product's
 * today entry - used solely as a last-resort baseline if the separate
 * hourly request (see _currentFromHourlyDay) fails outright, which should
 * be rare (same key, same municipio, same API). Daily has no true
 * instantaneous reading, so this picks today's max or min depending on
 * whether it's currently day or night (in the forecast location's own
 * timezone - see _locationHourString) as a rough stand-in rather than
 * leaving the "current" fields blank.
 */
function _currentFromDailyDay(day, W, service) {
    var temp = day.temperatura || {};
    var sens = day.sensTermica || {};
    var hum = day.humedadRelativa || {};
    var hourNow = parseInt(_locationHourString(service), 10);
    var isDaytime = hourNow >= 8 && hourNow < 21;
    var skyEntry = _pickDayPeriodEntry(day.estadoCielo);
    var windEntry = _pickDayPeriodEntry(day.viento);
    var t = isDaytime ? _num(temp.maxima) : _num(temp.minima);
    var h = isDaytime ? _num(hum.minima) : _num(hum.maxima); // humidity runs roughly inverse to temperature through the day
    return {
        temperatureC: t,
        apparentC: isDaytime ? _num(sens.maxima) : _num(sens.minima),
        humidityPercent: h,
        pressureHpa: W.NOT_SUPPORTED, // not in any AEMET municipio forecast product
        windKmh: windEntry ? _num(windEntry.velocidad) : NaN,
        windDirection: windEntry ? _aemetDirToDegrees(windEntry.direccion, W) : NaN,
        dewPointC: W.dewPoint(t, h),
        visibilityKm: W.NOT_SUPPORTED, // not in any AEMET municipio forecast product
        precipMmh: W.NOT_SUPPORTED,    // daily-only fallback has no per-hour precip amount, only a daily rain probability
        uvIndex: _uvMaxValue(day),
        snowDepthCm: W.NOT_SUPPORTED,  // AEMET's only snow-related field is snow-line elevation, not accumulation/cover
        weatherCode: W.aemetSkyToWmo(_skyValue(skyEntry)),
        isDay: isDaytime ? 1 : 0,
        locationUtcOffsetMins: 0,
        sunriseTimeText: "--",
        sunsetTimeText: "--",
        dailyData: []
    };
}

// ── Hourly ("horaria", ~48h) parsing ─────────────────────────────────────

/** Primary "current conditions" source: the hourly product's entry nearest
 *  the current local hour (in the forecast location's own timezone - see
 *  _locationHourString). Returns null (letting the caller keep the daily
 *  baseline) if neither temperature nor sky data is available at all. */
function _currentFromHourlyDay(today, W, service) {
    var hourStr = _locationHourString(service);
    var sky  = _nearestHourEntry(today.estadoCielo, hourStr);
    var temp = _nearestHourEntry(today.temperatura, hourStr);
    var sens = _nearestHourEntry(today.sensTermica, hourStr);
    var hum  = _nearestHourEntry(today.humedadRelativa, hourStr);
    var wind = _nearestHourEntry(_windEntries(today.vientoAndRachaMax), hourStr);
    var precip = _nearestHourEntry(today.precipitacion, hourStr);

    if (!temp && !sky) return null;

    var t = temp ? _num(temp.value) : NaN;
    var h = hum ? _num(hum.value) : NaN;
    return {
        temperatureC: t,
        apparentC: sens ? _num(sens.value) : NaN,
        humidityPercent: h,
        pressureHpa: W.NOT_SUPPORTED, // not in any AEMET municipio forecast product
        windKmh: wind ? _num(wind.velocidad) : NaN,
        windDirection: wind ? _aemetDirToDegrees(wind.direccion, W) : NaN,
        dewPointC: W.dewPoint(t, h),
        visibilityKm: W.NOT_SUPPORTED, // not in any AEMET municipio forecast product
        precipMmh: precip ? _precipMmValue(precip) : 0,
        uvIndex: NaN, // not exposed hourly - left as NaN (not NOT_SUPPORTED) so fetchCurrent's
                       // combine() step backfills it from today's daily uvMax; NOT_SUPPORTED
                       // would defeat that isNaN() check, since -9999 isn't NaN
        snowDepthCm: W.NOT_SUPPORTED, // AEMET's only snow-related field is snow-line elevation, not accumulation/cover
        extra: _hourExtras(today, hourStr, service),
        weatherCode: W.aemetSkyToWmo(_skyValue(sky)),
        isDay: W.aemetSkyIsDay(_skyValue(sky)),
        locationUtcOffsetMins: 0,
        sunriseTimeText: "--",
        sunsetTimeText: "--",
        dailyData: []
    };
}

function _buildHourlyArray(day, W, service) {
    var arr = [];
    var hours = {};
    var utcOffsetHours = _locationUtcOffsetHours(service);
    // Only hour-keyed fields ("01".."23") feed the hour index -
    // probPrecipitacion uses 6-hour "HHHH" blocks instead (see
    // _rangeContainsHour) and is looked up per-hour separately below, not
    // unioned in here (its block keys aren't valid hours).
    ["estadoCielo", "temperatura", "vientoAndRachaMax", "humedadRelativa",
     "precipitacion"].forEach(function (field) {
        var a = day[field];
        if (!a) return;
        a.forEach(function (e) {
            var p = (e.periodo !== undefined) ? e.periodo : e.hora;
            if (p !== undefined) hours[p] = true;
        });
    });
    var windAll = _windEntries(day.vientoAndRachaMax);
    Object.keys(hours).sort().forEach(function (h) {
        var sky   = _findByPeriod(day.estadoCielo, h);
        var temp  = _findByPeriod(day.temperatura, h);
        var wind  = _findByPeriod(windAll, h);
        var hum   = _findByPeriod(day.humedadRelativa, h);
        var pMm   = _findByPeriod(day.precipitacion, h);
        var pProb = _precipProbForHour(day.probPrecipitacion, h, utcOffsetHours);
        var sens  = _findByPeriod(day.sensTermica, h);
        // the gust entry of the hour sits next to its direction / speed entry
        var gust  = _findByPeriod((day.vientoAndRachaMax || []).filter(function (e) { return e.value !== undefined; }), h);
        arr.push({
            hour: (h.length === 2) ? (h + ":00") : h,
            tempC: temp ? _num(temp.value) : NaN,
            code: W.aemetSkyToWmo(_skyValue(sky)),
            windKmh: wind ? _num(wind.velocidad) : NaN,
            windDeg: wind ? _aemetDirToDegrees(wind.direccion, W) : NaN,
            humidity: hum ? _num(hum.value) : NaN,
            precipProb: pProb ? _num(pProb.value) : NaN,
            precipMm: _precipMmValue(pMm),
            apparentC: sens ? _num(sens.value) : NaN,
            gustKmh: gust ? _num(gust.value) : NaN
        });
    });
    return arr;
}

function _forecastBaseUrl(kind, muniId, key) {
    return "https://opendata.aemet.es/opendata/api/prediccion/especifica/municipio/"
        + kind + "/" + encodeURIComponent(muniId) + "?api_key=" + encodeURIComponent(key);
}

// ── Public entry points (dispatched from Providers.qml) ─────────────────

function fetchCurrent(service, W, chain, idx, muniData) {
    var gen = service._refreshGen;
    var key = service._aemetKey();
    if (!key) {
        Dbg.warn("AEMET", "fetchCurrent: no API key configured (Cfg.of(Plasmoid.id).aemetApiKey is empty) - falling back.");
        service._tryProvider(chain, idx + 1); return;
    }
    service._aemetRateLimited = false; // fresh attempt - don't judge it by a previous one's rate limit
    service.weatherRoot.aemetRateLimited = false;

    _resolveMunicipio(service, gen, muniData, function (muniId) {
        if (service._refreshGen !== gen) return;
        if (!muniId) {
            Dbg.warn("AEMET", "fetchCurrent: municipio resolution failed - see the preceding '[aemet] _resolveMunicipio:' warning for why - falling back.");
            service._tryProvider(chain, idx + 1); return;
        }

        // Daily and hourly are independent AEMET products, each its own
        // two-hop request - fetched in parallel rather than daily-then-
        // hourly so a slow hop on one doesn't add its full latency on top
        // of the other's (this alone was often enough to make a provider
        // switch or manual refresh look "stuck" until a second tap).
        // undefined = still pending, null = failed, object = parsed body.
        var dailyResult, hourlyResult;

        function combine() {
            if (dailyResult === undefined || hourlyResult === undefined) return;
            if (service._refreshGen !== gen) return;
            // The two products are independent requests against the same API -
            // there is no reason a daily failure should throw away a hourly
            // response that arrived perfectly well (and the hourly one is the
            // better source for current conditions anyway). Only give up on
            // the provider when BOTH came back empty.
            if (!dailyResult && !hourlyResult) {
                Dbg.warn("AEMET", "fetchCurrent: both daily and hourly requests failed - see the preceding '[aemet]' warnings above for the actual HTTP/parse failure - falling back.");
                service._tryProvider(chain, idx + 1); return;
            }

            // Everything below only READS dailyResult/hourlyResult and
            // builds local values - nothing touches weatherRoot until the
            // assignment near the end - so wrapping it all is safe: on any
            // exception here (a real AEMET response shaped in some way none
            // of the parsing above anticipated - a null where none of the
            // null-guards above expected one, a missing nested object, a
            // field AEMET documents differently than assumed), we still land
            // on a clean, visible fallback instead of leaving the widget
            // stuck silently "loading" forever with nothing shown and no
            // error - which is worse than any error message, since there is
            // then nothing for a bug report to even point at.
            try {
                var dias = [];
                if (dailyResult) {
                    var root = Array.isArray(dailyResult) ? dailyResult[0] : dailyResult;
                    var rawDias = (root && root.prediccion && root.prediccion.dia) ? root.prediccion.dia : [];
                    dias = _alignDaysToToday(rawDias, service);
                }

                var nd = dias.length > 0 ? _buildDailyArray(dias, service.forecastDays, W) : [];
                var finalCur = dias.length > 0 ? _currentFromDailyDay(dias[0], W, service) : null;
                var sun = null;

                if (hourlyResult) {
                    var hroot = Array.isArray(hourlyResult) ? hourlyResult[0] : hourlyResult;
                    var hdias = (hroot && hroot.prediccion && hroot.prediccion.dia) ? hroot.prediccion.dia : [];
                    hdias = _alignDaysToToday(hdias, service);
                    if (hdias.length > 0) {
                        var refined = _currentFromHourlyDay(hdias[0], W, service);
                        if (refined) finalCur = refined;
                        sun = { orto: hdias[0].orto, ocaso: hdias[0].ocaso };
                    }
                }

                // Neither product yielded a usable "today" - nothing to show.
                if (!finalCur) {
                    Dbg.warn("AEMET", "fetchCurrent: daily and/or hourly responses parsed, but neither yielded a usable 'today' entry - falling back. dailyResult:", dailyResult ? "present" : dailyResult, "hourlyResult:", hourlyResult ? "present" : hourlyResult);
                    service._tryProvider(chain, idx + 1); return;
                }

                // UV is only on the daily product, never the hourly one - so
                // whenever the hourly-refined reading is what's showing (the
                // normal/successful case), backfill it from today's daily
                // figure instead of leaving it blank for no real reason.
                if (isNaN(finalCur.uvIndex) && dias.length > 0)
                    finalCur.uvIndex = _uvMaxValue(dias[0]);

                finalCur.dailyData = nd;
                if (dias.length > 0)
                    finalCur.extra = Object.assign(_dayExtras(dias[0]), finalCur.extra);
                if (sun) {
                    if (sun.orto)  finalCur.sunriseTimeText = sun.orto;
                    if (sun.ocaso) finalCur.sunsetTimeText  = sun.ocaso;
                }

                // AEMET's orto/ocaso come without a UTC offset, and the daily-only fallback
                // has neither: what is missing is computed for the location.
                service._completeSunTimes(finalCur);
                service.weatherRoot.weatherDataStaged = finalCur;
                service.weatherRoot.loading = false;
                service.weatherRoot.updateText = service._formatUpdateText("aemet");
                // A real success - let _aemetAutoRetryTimer's backoff (see
                // WeatherService.qml's _tryProvider) start fresh from 15 s/65 s
                // next time, rather than staying escalated from an old,
                // now-resolved run of failures.
                service._aemetRetryAttempt = 0;

                // No native CAP alerts in this product: LibreWXR / FOSS supply
                // them when selected.
                service._fetchAlertsIfNeeded();
            } catch (e) {
                Dbg.warn("AEMET", "fetchCurrent: unexpected error while parsing AEMET's response -", e);
                service._tryProvider(chain, idx + 1);
            }
        }

        _withDailyData(service, key, muniId, function (d) {
            if (service._refreshGen !== gen) return;
            dailyResult = d || null;
            combine();
        });
        _withHourlyData(service, key, muniId, function (hd) {
            if (service._refreshGen !== gen) return;
            hourlyResult = hd || null;
            combine();
        });
    });
}

/**
 * Note: unlike fetchCurrent, this does NOT bail out if service._refreshGen
 * has moved on by the time the async chain resolves. It used to, and that
 * was a real bug: a background refresh tick landing while the person had a
 * day expanded in the Forecast tab would silently abandon the in-flight
 * request, leaving that day stuck on its loading state forever, since
 * nothing else re-triggers fetchHourly for it. Nothing here is actually
 * generation-sensitive the way "current conditions" is - _resolveMunicipio
 * already re-derives the right municipio from the live coordinates on every
 * call regardless of gen, so finishing a request from a now-superseded
 * generation is still correct data for the still-configured location.
 */
function fetchHourly(service, W, dateStr, muniData) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._aemetKey();
    if (!key) { r.hourlyData = []; return; }
    r.aemetRateLimited = false; // reflect only this attempt's outcome, not a previous one's

    _resolveMunicipio(service, gen, muniData, function (muniId) {
        if (!muniId) { r.hourlyData = []; return; }
        _withHourlyData(service, key, muniId, function (hd) {
            r.setHourlyResult(dateStr, _dayHourlyForDate(hd, dateStr, W, service));
        });
    });
}

/** Hours of every day firstDate..lastDate: callback({ dateStr: [hours] }), {} on any failure. AEMET's hourly
 *  product is one answer (kept in service._aemetHourlyCache), so this cuts every day out of it.
 *  The product only reaches today+tomorrow, so later days are simply left out. */
function fetchHourlyAll(service, W, firstDate, lastDate, callback, muniData) {
    var gen = service._refreshGen;
    var key = service._aemetKey();
    if (!key) { callback({}); return; }
    service.weatherRoot.aemetRateLimited = false;

    _resolveMunicipio(service, gen, muniData, function (muniId) {
        if (!muniId) { callback({}); return; }
        _withHourlyData(service, key, muniId, function (hd) {
            var map = {};
            var ds = firstDate;
            for (var guard = 0; guard < 40 && ds <= lastDate; ++guard) {
                var a = _dayHourlyForDate(hd, ds, W, service);
                if (a && a.length)
                    map[ds] = a;
                ds = Common.nextDateStr(ds);
            }
            callback(map);
        });
    });
}

/**
 * Parallel-safe hourly fetch for ForecastView's "expand all days" mode -
 * mirrors bbcWeather.js's fetchHourlyDirect (the only other provider that
 * also needs an async id-resolution step before the real request). Hands
 * the hourly array to `cb` without touching weatherRoot.hourlyData, so
 * several in-flight requests for different dates don't clobber each other.
 */
function fetchHourlyDirect(service, W, dateStr, cb, muniData) {
    var gen = service._refreshGen;
    var key = service._aemetKey();
    if (!key) { cb([]); return; }
    service.weatherRoot.aemetRateLimited = false;

    _resolveMunicipio(service, gen, muniData, function (muniId) {
        if (!muniId) { cb([]); return; }
        _withHourlyData(service, key, muniId, function (hd) {
            cb(_dayHourlyForDate(hd, dateStr, W, service));
        });
    });
}

/** Shared by fetchHourly/fetchHourlyDirect: picks the day matching dateStr
 *  out of an hourly response and builds its per-hour array, then closes the
 *  loop with the following day's earliest hour (marked isNextDay) so it
 *  reads 00:00..00:00 instead of stopping at 23:00 - same as every other
 *  provider. AEMET's hourly product only covers today+tomorrow, so the
 *  closing entry is simply omitted when dateStr is the last day it has
 *  data for (dates further out already resolve to an empty array). */
function _dayHourlyForDate(hd, dateStr, W, service) {
    if (!hd) return [];
    var root = Array.isArray(hd) ? hd[0] : hd;
    var dias = (root && root.prediccion && root.prediccion.dia) ? root.prediccion.dia : [];
    var arr = null;
    for (var i = 0; i < dias.length; i++) {
        if ((dias[i].fecha || "").substr(0, 10) === dateStr) {
            arr = _buildHourlyArray(dias[i], W, service);
            break;
        }
    }
    if (!arr) return [];

    var nextDateStr = Common.nextDateStr(dateStr);
    for (var j = 0; j < dias.length; j++) {
        if ((dias[j].fecha || "").substr(0, 10) === nextDateStr) {
            var nextArr = _buildHourlyArray(dias[j], W, service);
            if (nextArr.length > 0) {
                var closing = nextArr[0];
                closing.isNextDay = true;
                arr.push(closing);
            }
            break;
        }
    }
    return arr;
}
