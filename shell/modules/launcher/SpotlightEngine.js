.pragma library

var UNIT_TABLE = {
    // Length (base: meter)
    "mm": { cat: "length", f: 0.001, label: "mm" },
    "millimeter": { cat: "length", f: 0.001, label: "mm" },
    "millimeters": { cat: "length", f: 0.001, label: "mm" },
    "cm": { cat: "length", f: 0.01, label: "cm" },
    "centimeter": { cat: "length", f: 0.01, label: "cm" },
    "centimeters": { cat: "length", f: 0.01, label: "cm" },
    "m": { cat: "length", f: 1.0, label: "m" },
    "meter": { cat: "length", f: 1.0, label: "m" },
    "meters": { cat: "length", f: 1.0, label: "m" },
    "km": { cat: "length", f: 1000.0, label: "km" },
    "kilometer": { cat: "length", f: 1000.0, label: "km" },
    "kilometers": { cat: "length", f: 1000.0, label: "km" },
    "in": { cat: "length", f: 0.0254, label: "in" },
    "inch": { cat: "length", f: 0.0254, label: "in" },
    "inches": { cat: "length", f: 0.0254, label: "in" },
    "ft": { cat: "length", f: 0.3048, label: "ft" },
    "foot": { cat: "length", f: 0.3048, label: "ft" },
    "feet": { cat: "length", f: 0.3048, label: "ft" },
    "yd": { cat: "length", f: 0.9144, label: "yd" },
    "yard": { cat: "length", f: 0.9144, label: "yd" },
    "yards": { cat: "length", f: 0.9144, label: "yd" },
    "mi": { cat: "length", f: 1609.344, label: "mi" },
    "mile": { cat: "length", f: 1609.344, label: "mi" },
    "miles": { cat: "length", f: 1609.344, label: "mi" },

    // Weight / Mass (base: kilogram)
    "mg": { cat: "weight", f: 1e-6, label: "mg" },
    "g": { cat: "weight", f: 0.001, label: "g" },
    "gram": { cat: "weight", f: 0.001, label: "g" },
    "grams": { cat: "weight", f: 0.001, label: "g" },
    "kg": { cat: "weight", f: 1.0, label: "kg" },
    "kilogram": { cat: "weight", f: 1.0, label: "kg" },
    "kilograms": { cat: "weight", f: 1.0, label: "kg" },
    "lb": { cat: "weight", f: 0.45359237, label: "lb" },
    "lbs": { cat: "weight", f: 0.45359237, label: "lb" },
    "pound": { cat: "weight", f: 0.45359237, label: "lb" },
    "pounds": { cat: "weight", f: 0.45359237, label: "lb" },
    "oz": { cat: "weight", f: 0.028349523125, label: "oz" },
    "ounce": { cat: "weight", f: 0.028349523125, label: "oz" },
    "ounces": { cat: "weight", f: 0.028349523125, label: "oz" },

    // Volume (base: liter)
    "ml": { cat: "volume", f: 0.001, label: "mL" },
    "l": { cat: "volume", f: 1.0, label: "L" },
    "liter": { cat: "volume", f: 1.0, label: "L" },
    "liters": { cat: "volume", f: 1.0, label: "L" },
    "gal": { cat: "volume", f: 3.785411784, label: "gal" },
    "gallon": { cat: "volume", f: 3.785411784, label: "gal" },
    "gallons": { cat: "volume", f: 3.785411784, label: "gal" },
    "qt": { cat: "volume", f: 0.946352946, label: "qt" },
    "quart": { cat: "volume", f: 0.946352946, label: "qt" },
    "cup": { cat: "volume", f: 0.2365882365, label: "cup" },
    "cups": { cat: "volume", f: 0.2365882365, label: "cups" },
    "floz": { cat: "volume", f: 0.0295735295625, label: "fl oz" },

    // Data size (base: byte)
    "b": { cat: "data", f: 1.0, label: "B" },
    "byte": { cat: "data", f: 1.0, label: "B" },
    "bytes": { cat: "data", f: 1.0, label: "B" },
    "kb": { cat: "data", f: 1e3, label: "KB" },
    "mb": { cat: "data", f: 1e6, label: "MB" },
    "gb": { cat: "data", f: 1e9, label: "GB" },
    "tb": { cat: "data", f: 1e12, label: "TB" },
    "kib": { cat: "data", f: 1024.0, label: "KiB" },
    "mib": { cat: "data", f: 1048576.0, label: "MiB" },
    "gib": { cat: "data", f: 1073741824.0, label: "GiB" },
    "tib": { cat: "data", f: 1099511627776.0, label: "TiB" },

    // Temperature
    "c": { cat: "temp", label: "°C" },
    "celsius": { cat: "temp", label: "°C" },
    "f": { cat: "temp", label: "°F" },
    "fahrenheit": { cat: "temp", label: "°F" },
    "k": { cat: "temp", label: "K" },
    "kelvin": { cat: "temp", label: "K" },

    // Time (base: seconds)
    "ms": { cat: "time", f: 0.001, label: "ms" },
    "s": { cat: "time", f: 1.0, label: "s" },
    "sec": { cat: "time", f: 1.0, label: "s" },
    "min": { cat: "time", f: 60.0, label: "min" },
    "h": { cat: "time", f: 3600.0, label: "hr" },
    "hr": { cat: "time", f: 3600.0, label: "hr" },
    "hrs": { cat: "time", f: 3600.0, label: "hr" },
    "hour": { cat: "time", f: 3600.0, label: "hr" },
    "hours": { cat: "time", f: 3600.0, label: "hr" },
    "d": { cat: "time", f: 86400.0, label: "day" },
    "day": { cat: "time", f: 86400.0, label: "day" },
    "days": { cat: "time", f: 86400.0, label: "days" },

    // Speed (base: m/s)
    "m/s": { cat: "speed", f: 1.0, label: "m/s" },
    "km/h": { cat: "speed", f: 1.0 / 3.6, label: "km/h" },
    "kph": { cat: "speed", f: 1.0 / 3.6, label: "km/h" },
    "mph": { cat: "speed", f: 0.44704, label: "mph" }
};

var DEFAULT_FX = {
    "USD": 1.0, "INR": 84.50, "EUR": 0.92, "GBP": 0.79, "JPY": 152.0,
    "CAD": 1.39, "AUD": 1.53, "CHF": 0.88, "CNY": 7.24, "SGD": 1.34,
    "AED": 3.6725, "KRW": 1390.0, "BRL": 5.80, "MXN": 20.30
};

var CURRENCY_SYMBOLS = { "$": "USD", "₹": "INR", "€": "EUR", "£": "GBP", "¥": "JPY" };

function formatNumber(n) {
    if (!isFinite(n)) return "NaN";
    if (Math.abs(n) < 1e-12) return "0";
    if (Math.abs(n - Math.round(n)) < 1e-10 && Math.abs(n) < 1e14) {
        return String(Math.round(n));
    }
    var fixed = Number(n.toPrecision(10));
    return String(fixed);
}

// Safe recursive-descent math parser (no eval())
function evaluateMath(raw) {
    var expr = String(raw || "").trim();
    if (!expr) return null;

    // Support "15% of 85" or "20% off 120"
    var pctOf = expr.match(/^(-?\d+(?:\.\d+)?)\s*%\s+of\s+(-?\d+(?:\.\d+)?)$/i);
    if (pctOf) {
        var valOf = (parseFloat(pctOf[1]) / 100.0) * parseFloat(pctOf[2]);
        return { kind: "calc", value: formatNumber(valOf), rawNum: valOf, formula: pctOf[1] + "% of " + pctOf[2], badge: "MATH" };
    }
    var pctOff = expr.match(/^(-?\d+(?:\.\d+)?)\s*%\s+off\s+(-?\d+(?:\.\d+)?)$/i);
    if (pctOff) {
        var baseV = parseFloat(pctOff[2]);
        var valOff = baseV - (parseFloat(pctOff[1]) / 100.0) * baseV;
        return { kind: "calc", value: formatNumber(valOff), rawNum: valOff, formula: pctOff[1] + "% off " + pctOff[2], badge: "MATH" };
    }

    // Must contain either an operator/paren/function or percentage, avoiding bare numbers
    if (/^[+-]?\d+(?:\.\d+)?$/.test(expr)) return null;
    if (/[^0-9a-zA-Z_+\-*/%^().,\s]/.test(expr)) return null;

    var pos = 0;
    function skipWs() {
        while (pos < expr.length && /\s/.test(expr[pos])) pos++;
    }
    function parseExpr() {
        var left = parseTerm();
        while (true) {
            skipWs();
            if (expr[pos] === "+") { pos++; left += parseTerm(); }
            else if (expr[pos] === "-") { pos++; left -= parseTerm(); }
            else break;
        }
        return left;
    }
    function parseTerm() {
        var left = parsePower();
        while (true) {
            skipWs();
            if (expr[pos] === "*") { pos++; left *= parsePower(); }
            else if (expr[pos] === "/") {
                pos++;
                var d = parsePower();
                if (d === 0) throw new Error("Division by zero");
                left /= d;
            } else if (expr[pos] === "%") {
                pos++;
                left = left % parsePower();
            } else break;
        }
        return left;
    }
    function parsePower() {
        var base = parseUnary();
        skipWs();
        if (expr[pos] === "^") {
            pos++;
            return Math.pow(base, parsePower());
        }
        return base;
    }
    function parseUnary() {
        skipWs();
        if (expr[pos] === "+") { pos++; return parseUnary(); }
        if (expr[pos] === "-") { pos++; return -parseUnary(); }
        return parsePrimary();
    }
    function parsePrimary() {
        skipWs();
        if (expr[pos] === "(") {
            pos++;
            var v = parseExpr();
            skipWs();
            if (expr[pos] !== ")") throw new Error("Unclosed");
            pos++;
            return v;
        }
        var numMatch = expr.slice(pos).match(/^(?:\d+\.?\d*|\.\d+)/);
        if (numMatch) {
            pos += numMatch[0].length;
            return parseFloat(numMatch[0]);
        }
        var idMatch = expr.slice(pos).match(/^[a-zA-Z_][a-zA-Z0-9_]*/);
        if (idMatch) {
            var fn = idMatch[0].toLowerCase();
            pos += idMatch[0].length;
            skipWs();
            if (fn === "pi" && expr[pos] !== "(") return Math.PI;
            if (fn === "e" && expr[pos] !== "(") return Math.E;
            if (expr[pos] !== "(") throw new Error("Unknown token");
            pos++;
            var arg = parseExpr();
            skipWs();
            if (expr[pos] !== ")") throw new Error("Missing )");
            pos++;
            if (fn === "sqrt") return Math.sqrt(arg);
            if (fn === "abs") return Math.abs(arg);
            if (fn === "sin") return Math.sin(arg);
            if (fn === "cos") return Math.cos(arg);
            if (fn === "tan") return Math.tan(arg);
            if (fn === "log") return Math.log10(arg);
            if (fn === "ln") return Math.log(arg);
            if (fn === "round") return Math.round(arg);
            if (fn === "floor") return Math.floor(arg);
            if (fn === "ceil") return Math.ceil(arg);
            throw new Error("Unsupported func");
        }
        throw new Error("Syntax");
    }

    try {
        var result = parseExpr();
        skipWs();
        if (pos !== expr.length || !isFinite(result)) return null;
        return { kind: "calc", value: formatNumber(result), rawNum: result, formula: expr, badge: "CALC" };
    } catch (e) {
        return null;
    }
}

function convertTemp(val, fromU, toU) {
    var k = 0;
    if (fromU === "c" || fromU === "celsius") k = val + 273.15;
    else if (fromU === "f" || fromU === "fahrenheit") k = (val - 32) * (5.0 / 9.0) + 273.15;
    else k = val;

    if (toU === "c" || toU === "celsius") return k - 273.15;
    if (toU === "f" || toU === "fahrenheit") return (k - 273.15) * (9.0 / 5.0) + 32;
    return k;
}

function evaluateConversion(raw, fxRatesObj, fxSource) {
    var q = String(raw || "").trim();
    if (!q) return null;

    // Currency with symbol prefix e.g. "$50 in inr"
    var symMatch = q.match(/^([$₹€£¥])\s*(-?\d+(?:\.\d+)?)\s+(?:in|to|as|=)\s+([a-zA-Z]{3})$/i);
    if (symMatch) {
        var symCode = CURRENCY_SYMBOLS[symMatch[1]];
        q = symMatch[2] + " " + symCode + " in " + symMatch[3];
    }

    var convMatch = q.match(/^(-?\d+(?:\.\d+)?)\s*([a-zA-Z°/]+)\s+(?:in|to|as|=)\s+([a-zA-Z°/]+)$/i);
    if (!convMatch) return null;

    var val = parseFloat(convMatch[1]);
    var uFrom = convMatch[2].replace(/^°/, "").toLowerCase();
    var uTo = convMatch[3].replace(/^°/, "").toLowerCase();

    var defFrom = UNIT_TABLE[uFrom];
    var defTo = UNIT_TABLE[uTo];
    if (defFrom && defTo && defFrom.cat === defTo.cat) {
        var outVal = (defFrom.cat === "temp")
            ? convertTemp(val, uFrom, uTo)
            : (val * defFrom.f) / defTo.f;
        var outStr = formatNumber(outVal) + " " + defTo.label;
        return {
            kind: "unit",
            value: outStr,
            formula: formatNumber(val) + " " + defFrom.label + " = " + outStr,
            badge: "CONVERT"
        };
    }

    // Currency check
    var rates = fxRatesObj && Object.keys(fxRatesObj).length > 0 ? fxRatesObj : DEFAULT_FX;
    var cFrom = convMatch[2].toUpperCase();
    var cTo = convMatch[3].toUpperCase();
    if (rates[cFrom] !== undefined && rates[cTo] !== undefined) {
        var usdVal = val / rates[cFrom];
        var targetVal = usdVal * rates[cTo];
        var formatted = targetVal.toFixed(2).replace(/\.00$/, "");
        return {
            kind: "currency",
            value: formatted + " " + cTo,
            formula: formatNumber(val) + " " + cFrom + " ≈ " + formatted + " " + cTo + " (" + (fxSource || "Offline defaults") + ")",
            badge: "CURRENCY"
        };
    }
    return null;
}

function tokenizeSpotlight(raw) {
    var out = [];
    var cur = "";
    var inQ = false;
    var s = String(raw || "").trim();
    for (var i = 0; i < s.length; i++) {
        var ch = s[i];
        if (ch === '"') {
            inQ = !inQ;
            if (!inQ && cur !== "") { out.push('"' + cur + '"'); cur = ""; }
        } else if (/\s/.test(ch) && !inQ) {
            if (cur !== "") { out.push(cur); cur = ""; }
        } else {
            cur += ch;
        }
    }
    if (cur !== "") out.push(inQ ? ('"' + cur + '"') : cur);
    return out;
}

function formatKindChip(k) {
    var m = {
        "pdf": "PDF", "img": "Images", "image": "Images", "picture": "Images",
        "doc": "Documents", "document": "Documents", "text": "Text",
        "video": "Movies", "movie": "Movies", "audio": "Music", "music": "Music",
        "folder": "Folders", "code": "Code", "archive": "Archives",
        "exe": "Windows (.exe)", "windows": "Windows (.exe)",
        "app": "Apps", "application": "Apps"
    };
    return m[String(k || "").toLowerCase()] || String(k || "").toUpperCase();
}

function parseQueryMeta(rawQuery) {
    var tokens = tokenizeSpotlight(rawQuery);
    var chips = [];
    var slashShortcutMode = "";
    var kindFilter = "";
    var needsFileBackend = false;
    var excludeTerms = [];
    var orBranches = [[]];
    var cleanTerms = [];
    var negateNext = false;

    for (var i = 0; i < tokens.length; i++) {
        var tok = tokens[i];
        if (!tok) continue;
        if (tok === "AND") {
            chips.push({ label: "AND", kind: "bool" });
            continue;
        }
        if (tok === "OR") {
            chips.push({ label: "OR", kind: "bool" });
            if (orBranches[orBranches.length - 1].length > 0) orBranches.push([]);
            negateNext = false;
            continue;
        }
        if (tok === "NOT") {
            negateNext = true;
            continue;
        }

        var tl = tok.toLowerCase();
        if (tl === "/settings") { slashShortcutMode = "settings"; chips.push({ label: "Scope: Settings", kind: "scope" }); continue; }
        if (tl === "/clip") { slashShortcutMode = "clipboard"; chips.push({ label: "Scope: Clipboard", kind: "scope" }); continue; }
        if (tl === "/web") { slashShortcutMode = "web"; chips.push({ label: "Scope: Web", kind: "scope" }); continue; }
        if (tl === "/pdf" || tl === "/img" || tl === "/doc" || tl === "/video" || tl === "/audio" || tl === "/folder" || tl === "/exe") {
            var sk = tl.slice(1);
            kindFilter = sk;
            chips.push({ label: "Kind: " + formatKindChip(sk), kind: "filter" });
            needsFileBackend = true;
            negateNext = false;
            continue;
        }

        var opMatch = tok.match(/^(kind|name|ext|contains|author|size|modified|created):(.+)$/i);
        if (opMatch) {
            var opKey = opMatch[1].toLowerCase();
            var opVal = opMatch[2].replace(/^"|"$/g, "");
            if (opKey === "kind") {
                kindFilter = opVal.toLowerCase();
                chips.push({ label: "Kind: " + formatKindChip(opVal), kind: "filter" });
                if (kindFilter !== "app" && kindFilter !== "application") needsFileBackend = true;
            } else {
                var capKey = opKey.charAt(0).toUpperCase() + opKey.slice(1);
                chips.push({ label: capKey + ": " + opVal, kind: "filter" });
                needsFileBackend = true;
            }
            negateNext = false;
            continue;
        }

        var unquoted = tok.replace(/^"|"$/g, "");
        if (negateNext || (tok.charAt(0) === "-" && tok.length > 1)) {
            var exWord = unquoted.replace(/^-+/, "").toLowerCase();
            if (exWord) {
                excludeTerms.push(exWord);
                chips.push({ label: "Exclude: " + exWord, kind: "exclude" });
            }
            negateNext = false;
            continue;
        }

        if (tok.charAt(0) === '"' && tok.charAt(tok.length - 1) === '"') {
            chips.push({ label: "Exact: \"" + unquoted + "\"", kind: "exact" });
        }
        orBranches[orBranches.length - 1].push(unquoted.toLowerCase());
        cleanTerms.push(unquoted);
    }

    var activeBranches = [];
    for (var b = 0; b < orBranches.length; b++) {
        if (orBranches[b].length > 0) activeBranches.push(orBranches[b]);
    }

    return {
        chips: chips,
        shortcutMode: slashShortcutMode,
        kindFilter: kindFilter,
        needsFiles: needsFileBackend,
        excludeTerms: excludeTerms,
        orBranches: activeBranches,
        freeText: cleanTerms.join(" ")
    };
}

function matchesBooleanHaystack(haystack, meta) {
    var h = String(haystack || "").toLowerCase();
    for (var i = 0; i < meta.excludeTerms.length; i++) {
        if (h.indexOf(meta.excludeTerms[i]) !== -1) return false;
    }
    if (!meta.orBranches || meta.orBranches.length === 0) return true;
    for (var b = 0; b < meta.orBranches.length; b++) {
        var grp = meta.orBranches[b];
        var ok = true;
        for (var t = 0; t < grp.length; t++) {
            if (h.indexOf(grp[t]) === -1) { ok = false; break; }
        }
        if (ok) return true;
    }
    return false;
}

function currentRoutineBucket() {
    var hr = new Date().getHours();
    if (hr >= 6 && hr < 12) return "morning";
    if (hr >= 12 && hr < 18) return "afternoon";
    return "evening";
}

function textMatchTier(title, query) {
    var t = String(title || "").toLowerCase();
    var q = String(query || "").toLowerCase();
    if (!q) return 0;
    if (t === q) return 0;
    if (t.indexOf(q) === 0) return 1;
    var words = t.split(/[\s\-_.]+/);
    for (var i = 0; i < words.length; i++) {
        if (words[i].indexOf(q) === 0) return 2;
    }
    if (t.indexOf(q) !== -1) return 3;
    return 4;
}

function computeItemScore(title, hay, query, freqCount, routineCount, isQuickKeyExact) {
    if (isQuickKeyExact) return -200;
    var tier = textMatchTier(title, query);
    var freqBoost = Math.min(Number(freqCount) || 0, 40) * 1.4;
    var routineBoost = Math.min(Number(routineCount) || 0, 20) * 1.2;
    var hayPenalty = (tier === 4 && query && hay.toLowerCase().indexOf(query.toLowerCase()) !== -1) ? 0 : 10;
    return tier * 100 + hayPenalty - freqBoost - routineBoost;
}
