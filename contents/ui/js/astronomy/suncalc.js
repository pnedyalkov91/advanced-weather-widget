/**
 * suncalc.js - QML-compatible modification of SunCalc
 *
 * Original project:
 * https://github.com/mourner/suncalc
 *
 * Copyright (c) 2014, Vladimir Agafonkin
 *
 * License: BSD 2-Clause
 * Full license text: https://github.com/mourner/suncalc/blob/master/LICENSE
 *
 * This file retains the original copyright and license notice.
 * Modifications were made for KDE / Qt / QML compatibility.
 *
 * Changes:
 *   • Adapted for Qt/QML V4 engine (.pragma library, no ES modules)
 *   • Removed module.exports / require usage
 *   • Exposed public API as top-level functions
 *   • Extended getMoonTimes() with utcOffsetMins for location-local time
 *
 * Public API (mirrors original SunCalc):
 *
 *   getMoonIllumination(date)
 *     → { fraction: 0..1, phase: 0..1, angle }
 *       phase: 0/1=new moon, 0.25=first quarter, 0.5=full, 0.75=last quarter
 *       Multiply phase × 29.530588853 to get moon age in days.
 *
 *   getMoonTimes(date, lat, lng, utcOffsetMins)
 *     → { rise: "HH:mm", set: "HH:mm", alwaysUp: bool, alwaysDown: bool }
 *       Times are in location-local time (uses utcOffsetMins, not machine TZ).
 *
 *   getSunTimes(date, lat, lng, utcOffsetMins)
 *     → { rise: "HH:mm", set: "HH:mm" }
 *       Sunrise and sunset of the location's day, on the location's clock.
 *
 *   completeSunTimes(cur, lat, lng, utcOffsetMins, date)
 *     Fills in what a provider did not send: locationUtcOffsetMins,
 *     sunriseTimeText, sunsetTimeText.
 */
.pragma library

// ── Math shorthands ────────────────────────────────────────────────────────
var PI  = Math.PI;
var sin = Math.sin, cos = Math.cos, tan = Math.tan;
var asin = Math.asin, atan = Math.atan2, acos = Math.acos;
var rad = PI / 180;

var dayMs  = 86400000;   // ms per day
var J1970  = 2440588;    // Julian day of Unix epoch
var J2000  = 2451545;    // Julian day of J2000.0

// ── Julian day helpers ─────────────────────────────────────────────────────

function _toJulian(date) {
    return date.valueOf() / dayMs - 0.5 + J1970;
}

function _toDays(date) {
    return _toJulian(date) - J2000;
}

// ── Spherical coordinate helpers ───────────────────────────────────────────

var e = rad * 23.4397;   // obliquity of Earth's axis

function _rightAscension(l, b) {
    return atan(sin(l) * cos(e) - tan(b) * sin(e), cos(l));
}
function _declination(l, b) {
    return asin(sin(b) * cos(e) + cos(b) * sin(e) * sin(l));
}
function _altitude(H, phi, dec) {
    return asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(H));
}
function _siderealTime(d, lw) {
    return rad * (280.16 + 360.9856235 * d) - lw;
}

// ── Sun position ───────────────────────────────────────────────────────────

function _solarMeanAnomaly(d) {
    return rad * (357.5291 + 0.98560028 * d);
}
function _eclipticLongitude(M) {
    var C = rad * (1.9148 * sin(M) + 0.02  * sin(2 * M) + 0.0003 * sin(3 * M));
    var P = rad * 102.9372;   // perihelion of Earth
    return M + C + P + PI;
}
function _sunCoords(d) {
    var M = _solarMeanAnomaly(d);
    var L = _eclipticLongitude(M);
    return { dec: _declination(L, 0), ra: _rightAscension(L, 0) };
}

// ── Moon position ──────────────────────────────────────────────────────────

function _moonCoords(d) {
    var L  = rad * (218.316 + 13.176396 * d);   // ecliptic longitude
    var M  = rad * (134.963 + 13.064993 * d);   // mean anomaly
    var F  = rad * (93.272  + 13.229350 * d);   // mean distance

    var l  = L + rad * 6.289 * sin(M);   // longitude
    var b  = rad * 5.128 * sin(F);       // latitude
    var dt = 385001 - 20905 * cos(M);    // distance in km

    return {
        ra:   _rightAscension(l, b),
        dec:  _declination(l, b),
        dist: dt
    };
}

// ── Public: getMoonIllumination ────────────────────────────────────────────
/**
 * Returns illumination data for the moon at the given date.
 *   fraction - illuminated fraction (0=new, 1=full)
 *   phase    - moon phase (0/1=new, 0.25=first quarter, 0.5=full, 0.75=last quarter)
 *   angle    - midpoint angle of illuminated limb (radians)
 *
 * To get moon age in days: phase * 29.530588853
 */
function getMoonIllumination(date) {
    var d   = _toDays(date || new Date());
    var s   = _sunCoords(d);
    var m   = _moonCoords(d);
    var sdist = 149598000;   // Earth-Sun distance in km

    var phi   = acos(sin(s.dec) * sin(m.dec) +
                     cos(s.dec) * cos(m.dec) * cos(s.ra - m.ra));
    var inc   = atan(sdist * sin(phi), m.dist - sdist * cos(phi));
    var angle = atan(cos(s.dec) * sin(s.ra - m.ra),
                     sin(s.dec) * cos(m.dec) -
                     cos(s.dec) * sin(m.dec) * cos(s.ra - m.ra));

    return {
        fraction: (1 + cos(inc)) / 2,
        phase:    0.5 + 0.5 * inc * (angle < 0 ? -1 : 1) / PI,
        angle:    angle
    };
}

// ── Public: getMoonTimes ───────────────────────────────────────────────────
/**
 * Calculates moon rise and set times for the given date and location.
 *
 *   date          - Date object (today is used when in doubt)
 *   lat, lng      - observer's latitude / longitude in decimal degrees
 *   utcOffsetMins - location's UTC offset in minutes (e.g. 120 for UTC+2)
 *                   Used so results are in location-local time, not machine TZ.
 *
 * Returns { rise: "HH:mm", set: "HH:mm", alwaysUp: bool, alwaysDown: bool }
 * "HH:mm" strings are in location-local time.  "--" when the event doesn't
 * occur that day (arctic summer/winter).
 *
 * Algorithm: quadratic interpolation on hourly altitude samples, identical
 * to mourner/suncalc - accurate to ±2 min for mid-latitudes.
 */
function getMoonTimes(date, lat, lng, utcOffsetMins) {
    var offset = (utcOffsetMins !== undefined && !isNaN(utcOffsetMins))
                 ? utcOffsetMins : 0;

    // Build a Date representing local midnight at the location in UTC
    // (`date` is the day to compute; a missing or invalid one means now)
    var nowUTC   = (date instanceof Date && !isNaN(date.getTime())) ? date : new Date();
    var localMs  = nowUTC.getTime() + offset * 60000;
    var localNow = new Date(localMs);
    var t0 = new Date(Date.UTC(
        localNow.getUTCFullYear(),
        localNow.getUTCMonth(),
        localNow.getUTCDate()
    ));   // UTC midnight of local "today"

    var hc  = 0.133 * rad;   // moon horizon correction
    var lw  = -rad * lng;
    var phi = rad * lat;

    function hoursLater(h) {
        return new Date(t0.valueOf() + h * dayMs / 24);
    }
    function moonAlt(h) {
        var d  = _toDays(hoursLater(h));
        var m  = _moonCoords(d);
        var H  = _siderealTime(d, lw) - m.ra;
        return _altitude(H, phi, m.dec) - hc;
    }

    var x1 = moonAlt(0);
    var riseH = -1, setH = -1;

    // Search up to 30 hours (6 h into next day) so moonset/moonrise events
    // that spill past midnight are still found.
    for (var i = 1; i <= 30; i++) {
        var x2 = moonAlt(i - 0.5);
        var x3 = moonAlt(i);

        // Quadratic interpolation through (x1, x2, x3)
        var a  = 0.5 * (x1 + x3) - x2;
        var b  = 0.5 * (x3 - x1);
        var c  = x2;
        var xe = -b / (2 * a);
        var ye = (a * xe + b) * xe + c;
        var d2 = b * b - 4 * a * c;

        if (d2 >= 0) {
            var dx    = 0.5 * Math.sqrt(d2) / Math.abs(a);
            var r1    = xe - dx;
            var r2    = xe + dx;
            var roots = 0;

            if (Math.abs(r1) <= 1) roots++;
            if (Math.abs(r2) <= 1) roots++;
            if (r1 < -1) r1 = r2;

            if (roots === 1) {
                var h1 = i - 0.5 + 0.5 * r1;
                if (x1 < 0) { if (riseH < 0) riseH = h1; }
                else        { if (setH  < 0) setH  = h1; }
            } else if (roots === 2) {
                var hr = i - 0.5 + 0.5 * (ye < 0 ? r2 : r1);
                var hs = i - 0.5 + 0.5 * (ye < 0 ? r1 : r2);
                if (riseH < 0) riseH = hr;
                if (setH  < 0) setH  = hs;
            }
        }

        if (riseH >= 0 && setH >= 0) break;
        x1 = x3;
    }

    // Convert UT fractional hour → location-local "HH:mm" string
    function toLocalHHMM(h) {
        if (h < 0) return "--";
        var ms       = t0.valueOf() + h * dayMs / 24;
        var localMs2 = ms + offset * 60000;
        var ld       = new Date(localMs2);
        var hh = ld.getUTCHours(), mm = ld.getUTCMinutes();
        return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm;
    }

    var isAlwaysUp   = riseH < 0 && setH < 0 && moonAlt(0) > 0;
    var isAlwaysDown = riseH < 0 && setH < 0 && !isAlwaysUp;

    return {
        rise:       toLocalHHMM(riseH),
        set:        toLocalHHMM(setH),
        alwaysUp:   isAlwaysUp,
        alwaysDown: isAlwaysDown
    };
}

// ── Public: getSunTimes ────────────────────────────────────────────────────
/**
 * Sunrise and sunset (the upper edge of the sun on the horizon, with
 * refraction) of the location's calendar day that contains `date`, as
 * location-local "HH:mm". "--" for both when the sun does not rise or set
 * that day (polar summer / winter). Accurate to a minute or two.
 */
function getSunTimes(date, lat, lng, utcOffsetMins) {
    var offset = (utcOffsetMins !== undefined && !isNaN(utcOffsetMins))
                 ? utcOffsetMins : 0;
    var moment = (date instanceof Date && !isNaN(date.getTime())) ? date : new Date();
    var local  = new Date(moment.getTime() + offset * 60000);
    // Local noon of that day: the solar transit nearest to it is this day's
    var noon = new Date(Date.UTC(local.getUTCFullYear(), local.getUTCMonth(),
                                 local.getUTCDate(), 12) - offset * 60000);

    var lw  = -rad * lng;
    var phi = rad * lat;
    var n   = Math.round(_toDays(noon) - 0.0009 - lw / (2 * PI));
    var ds  = 0.0009 + lw / (2 * PI) + n;

    // Rise (side -1) or set (side +1) as a Julian date, with the sun's position taken at `at`
    function event(side, at) {
        var M   = _solarMeanAnomaly(at);
        var L   = _eclipticLongitude(M);
        var dec = _declination(L, 0);
        var cosW = (sin(-0.833 * rad) - sin(phi) * sin(dec)) / (cos(phi) * cos(dec));
        if (!(cosW >= -1 && cosW <= 1))
            return NaN;
        return J2000 + ds + side * acos(cosW) / (2 * PI) + 0.0053 * sin(M) - 0.0069 * sin(2 * L);
    }

    // First with the sun at solar noon, then again with it where it is at that first time
    var riseJ = event(-1, ds), setJ = event(1, ds);
    if (!isNaN(riseJ) && !isNaN(setJ)) {
        var rise2 = event(-1, riseJ - J2000), set2 = event(1, setJ - J2000);
        if (!isNaN(rise2)) riseJ = rise2;
        if (!isNaN(set2))  setJ  = set2;
    }
    if (isNaN(riseJ) || isNaN(setJ))
        return { rise: "--", set: "--" };

    function toLocalHHMM(j) {
        var ms = (j + 0.5 - J1970) * dayMs + offset * 60000;
        var t  = new Date(Math.round(ms / 60000) * 60000);
        var hh = t.getUTCHours(), mm = t.getUTCMinutes();
        return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm;
    }
    return { rise: toLocalHHMM(riseJ), set: toLocalHHMM(setJ) };
}

// ── Public: completeSunTimes ───────────────────────────────────────────────
/**
 * Fills in, in place, what a provider's answer lacks:
 *   locationUtcOffsetMins   - when 0 (not sent), set to utcOffsetMins
 *   sunriseTimeText / sunsetTimeText - computed when not "H:mm" / "HH:mm"
 * Times the provider did send are never changed.
 */
function completeSunTimes(cur, lat, lng, utcOffsetMins, date) {
    if (!cur)
        return cur;
    if (!cur.locationUtcOffsetMins)
        cur.locationUtcOffsetMins = utcOffsetMins;
    var clock = /^\d{1,2}:\d{2}/;
    var haveRise = clock.test(cur.sunriseTimeText || "");
    var haveSet  = clock.test(cur.sunsetTimeText || "");
    if (!haveRise || !haveSet) {
        var t = getSunTimes(date, lat, lng, cur.locationUtcOffsetMins);
        if (!haveRise)
            cur.sunriseTimeText = t.rise;
        if (!haveSet)
            cur.sunsetTimeText = t.set;
    }
    return cur;
}
