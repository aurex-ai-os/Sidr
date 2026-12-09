.pragma library

var accentSwatches = [
    { name: "Blue", color: "#3478F6" },
    { name: "Purple", color: "#8B5CF6" },
    { name: "Pink", color: "#EC4899" },
    { name: "Red", color: "#EF4444" },
    { name: "Orange", color: "#F97316" },
    { name: "Yellow", color: "#EAB308" },
    { name: "Green", color: "#22C55E" },
    { name: "Teal", color: "#14B8A6" },
    { name: "Indigo", color: "#6366F1" },
    { name: "Graphite", color: "#64748B" },
    { name: "Rose", color: "#F43F5E" },
    { name: "Emerald", color: "#059669" }
]

var tagSwatches = [
    { id: "", color: "transparent", label: "Clear" },
    { id: "red", color: "#EF4444", label: "Red" },
    { id: "orange", color: "#F97316", label: "Orange" },
    { id: "yellow", color: "#EAB308", label: "Yellow" },
    { id: "green", color: "#22C55E", label: "Green" },
    { id: "blue", color: "#3B82F6", label: "Blue" },
    { id: "purple", color: "#A855F7", label: "Purple" },
    { id: "gray", color: "#94A3B8", label: "Gray" }
]

var presets = [
    { id: "ocean-blue", name: "Ocean Blue", accent: "#3478F6", dark: ["#0A1424", "#111F35", "#1B2C46", "#F0F6FF", "#A9BEDD", "#324966"], light: ["#F3F8FF", "#FFFFFF", "#E7F0FC", "#172B45", "#536A86", "#D3DFED"] },
    { id: "royal-purple", name: "Royal Purple", accent: "#8B5CF6", dark: ["#160F24", "#211632", "#302047", "#F7F1FF", "#C4B5D8", "#493660"], light: ["#F8F4FF", "#FFFFFF", "#EEE6FB", "#2C1D42", "#6F5A87", "#E0D5EF"] },
    { id: "emerald", name: "Emerald", accent: "#059669", dark: ["#081A17", "#102821", "#1A382F", "#ECFFF7", "#A8CCBC", "#315447"], light: ["#F0FBF6", "#FFFFFF", "#E1F4EA", "#17382B", "#587768", "#CFE5D8"] },
    { id: "rose", name: "Rose", accent: "#E54875", dark: ["#211018", "#301722", "#442332", "#FFF2F6", "#D9B4C1", "#60404D"], light: ["#FFF5F7", "#FFFFFF", "#FBE7EC", "#432331", "#815968", "#EBD4DB"] },
    { id: "amber", name: "Amber", accent: "#D97706", dark: ["#20160A", "#30220F", "#443118", "#FFF8E9", "#D6C09A", "#5F4A29"], light: ["#FFF9ED", "#FFFFFF", "#F8EDD4", "#3C2B13", "#766348", "#E9DCC0"] },
    { id: "graphite", name: "Graphite", accent: "#64748B", dark: ["#101214", "#191D21", "#252B31", "#F2F4F6", "#B4BBC3", "#3A424A"], light: ["#F4F5F6", "#FFFFFF", "#E8EAEC", "#24292E", "#626B74", "#D8DCE0"] },
    { id: "arctic-white", name: "Arctic White", accent: "#168AAD", dark: ["#0A1920", "#10252E", "#19343E", "#F0FCFF", "#AFCDD5", "#34515A"], light: ["#F0FBFD", "#FFFFFF", "#DDF2F5", "#17333A", "#54757D", "#C9E1E5"] },
    { id: "midnight", name: "Midnight", accent: "#7C83FF", dark: ["#0B0D18", "#14172A", "#202440", "#F3F4FF", "#AEB2D2", "#343958"], light: ["#F4F5FF", "#FFFFFF", "#E6E8FA", "#222744", "#62698B", "#D5D8EA"] },
    { id: "sunset", name: "Sunset", accent: "#F0643B", dark: ["#21110E", "#321A15", "#48251D", "#FFF3EE", "#DAB8AA", "#643B31"], light: ["#FFF5F0", "#FFFFFF", "#FBE7DD", "#48251D", "#845F53", "#EBD5CA"] },
    { id: "lavender-light", name: "Lavender Light", accent: "#8B69D4", dark: ["#171321", "#221B30", "#322744", "#F8F4FF", "#C3B7D9", "#493B5D"], light: ["#F8F5FF", "#FFFFFF", "#EFE9FA", "#302541", "#716182", "#E0D7EF"] }
]

var legacyPresetMap = {
    "mokka": "midnight",
    "ryoku-noir": "sunset",
    "nord-slate": "ocean-blue"
}

var semanticKeys = [
    "background", "surface", "surfaceElevated", "textPrimary", "textSecondary",
    "accent", "accentHover", "accentForeground", "border", "success", "warning",
    "danger", "selection", "hover"
]

function isValidHex(value) {
    return typeof value === "string" && /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value)
}

function normalizePreset(id) {
    return legacyPresetMap[id] || id
}

function presetById(id) {
    var wanted = normalizePreset(id)
    for (var i = 0; i < presets.length; i++) {
        if (presets[i].id === wanted) return presets[i]
    }
    return presets[7]
}

function rgb(hex) {
    var value = hex.replace("#", "")
    if (value.length === 8) value = value.slice(0, 6)
    return [parseInt(value.slice(0, 2), 16), parseInt(value.slice(2, 4), 16), parseInt(value.slice(4, 6), 16)]
}

function toHex(parts) {
    return "#" + parts.map(function(part) {
        return Math.max(0, Math.min(255, Math.round(part))).toString(16).padStart(2, "0")
    }).join("").toUpperCase()
}

function mix(a, b, amount) {
    var x = rgb(a), y = rgb(b)
    return toHex([x[0] + (y[0] - x[0]) * amount, x[1] + (y[1] - x[1]) * amount, x[2] + (y[2] - x[2]) * amount])
}

function luminance(hex) {
    var channels = rgb(hex).map(function(channel) {
        var v = channel / 255
        return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
    })
    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
}

function rgba(hex, alpha) {
    var c = rgb(hex)
    return "rgba(" + c[0] + "," + c[1] + "," + c[2] + "," + alpha + ")"
}

function paletteFor(presetId, mode, accentOverride, overrides) {
    var preset = presetById(presetId)
    var light = mode === "light"
    var values = light ? preset.light : preset.dark
    var accent = isValidHex(accentOverride) ? accentOverride : preset.accent
    var palette = {
        background: values[0],
        surface: values[1],
        surfaceElevated: values[2],
        textPrimary: values[3],
        textSecondary: values[4],
        accent: accent,
        accentHover: mix(accent, light ? "#000000" : "#FFFFFF", light ? 0.12 : 0.16),
        accentForeground: contrastRatio("#FFFFFF", accent) > contrastRatio("#000000", accent)
            ? "#FFFFFF" : "#000000",
        border: values[5],
        success: light ? "#16834A" : "#43C982",
        warning: light ? "#A45B00" : "#F5B942",
        danger: light ? "#C43145" : "#FF667A"
    }
    palette.selection = rgba(accent, light ? 0.16 : 0.22)
    palette.hover = mix(values[1], accent, light ? 0.07 : 0.10)
    var safeOverrides = overrides && typeof overrides === "object" ? overrides : {}
    for (var i = 0; i < semanticKeys.length; i++) {
        var key = semanticKeys[i]
        if (isValidHex(safeOverrides[key])) palette[key] = safeOverrides[key]
    }
    return palette
}

function contrastRatio(foreground, background) {
    var a = luminance(foreground), b = luminance(background)
    var high = Math.max(a, b), low = Math.min(a, b)
    return (high + 0.05) / (low + 0.05)
}

function bestForeground(background) {
    return contrastRatio("#FFFFFF", background) > contrastRatio("#000000", background)
        ? "#FFFFFF" : "#000000"
}

var iconPresets = [
    { id: "adaptive-mono",  name: "Adaptive Mono",  mode: "theme",  dark: "#F3F4FF", light: "#222744" },
    { id: "accent-glow",    name: "Accent Glow",    mode: "accent", dark: "#7C83FF", light: "#4F46E5" },
    { id: "cyber-cyan",     name: "Cyber Cyan",     mode: "preset", dark: "#22D3EE", light: "#0369A1" },
    { id: "royal-violet",   name: "Royal Violet",   mode: "preset", dark: "#C084FC", light: "#6D28D9" },
    { id: "emerald-mint",   name: "Emerald Mint",   mode: "preset", dark: "#34D399", light: "#047857" },
    { id: "sunset-coral",   name: "Sunset Coral",   mode: "preset", dark: "#FB7185", light: "#BE123C" },
    { id: "warm-amber",     name: "Warm Amber",     mode: "preset", dark: "#FBBF24", light: "#B45309" },
    { id: "nordic-slate",   name: "Nordic Slate",   mode: "preset", dark: "#CBD5E1", light: "#334155" }
]

function iconPresetById(id) {
    for (var i = 0; i < iconPresets.length; i++) {
        if (iconPresets[i].id === id) return iconPresets[i]
    }
    return iconPresets[0]
}

function ensureReadableColor(fg, bg, minRatio) {
    var candidate = isValidHex(fg) ? fg : "#7C83FF"
    var surface = isValidHex(bg) ? bg : "#14172A"
    var ratio = contrastRatio(candidate, surface)
    if (ratio >= (minRatio || 3.0)) return candidate
    var fallback = luminance(surface) > 0.45 ? "#1A1D29" : "#F4F6FF"
    return mix(candidate, fallback, 0.55)
}

function iconColorsFor(iconPresetId, tintMode, customColor, themePalette, mode) {
    var light = mode === "light"
    var tp = themePalette || paletteFor("midnight", mode, "#7C83FF", ({}))
    var resolvedMode = tintMode || "theme"
    if (resolvedMode === "theme") {
        return {
            primary: tp.textPrimary,
            secondary: tp.textSecondary
        }
    }
    var baseHex = tp.accent
    if (resolvedMode === "preset") {
        var preset = iconPresetById(iconPresetId)
        if (preset.mode === "theme") {
            return { primary: tp.textPrimary, secondary: tp.textSecondary }
        }
        if (preset.mode === "accent") {
            baseHex = tp.accent
        } else {
            baseHex = light ? preset.light : preset.dark
        }
    } else if (resolvedMode === "custom") {
        baseHex = isValidHex(customColor) ? customColor : tp.accent
    }
    var safePrimary = ensureReadableColor(baseHex, tp.surface, 3.0)
    var safeSecondary = mix(safePrimary, tp.textSecondary, 0.42)
    return {
        primary: safePrimary,
        secondary: ensureReadableColor(safeSecondary, tp.surface, 2.8)
    }
}
