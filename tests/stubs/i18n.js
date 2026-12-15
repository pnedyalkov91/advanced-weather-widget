.pragma library
function i18n(fmt) { var a = arguments; return String(fmt).replace(/%(\d)/g, function (m, n) { return a[n]; }); }
