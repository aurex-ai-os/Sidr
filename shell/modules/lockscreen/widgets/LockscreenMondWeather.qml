pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../compat"
import "../LockscreenCustomization.js" as Customization
import "../../widgets/mond" as Mond

Item {
    id: root

    required property var settings
    property bool sample: false
    property bool interactive: true
    property real renderScale: 1

    readonly property var savedFrame: Customization.read(settings.mondWeatherFrame)
    readonly property var appearance: Customization.read(settings.mondWeatherAppearance)
    readonly property real requestedScale: {
        if (Number.isFinite(savedFrame.scale))
            return Math.max(0.5, Math.min(2.0, savedFrame.scale));
        return Math.max(0.5, Math.min(2.0, (settings.mondWeatherScale ?? 100) / 100));
    }
    readonly property color resolvedTextColor: Config.resolveColor(settings.mondWeatherTextColor, "#ffffff")
    readonly property color resolvedAccentColor: Config.resolveColor(settings.mondWeatherAccentColor, "#e87d1e")
    readonly property real _faceScale: root.renderScale >= 0.5 ? root.renderScale : 1.0
    readonly property real _downscale: root.renderScale >= 0.5 ? 1.0 : Math.max(0.01, root.renderScale)

    readonly property string customCity: String(settings.mondWeatherCity ?? "").trim()
    readonly property string shellCity: (Config.sidrConfigStore && Config.sidrConfigStore.weatherLocation !== "")
        ? String(Config.sidrConfigStore.weatherLocation)
        : "Udaipur"
    readonly property string effectiveCity: root.customCity !== "" ? root.customCity : root.shellCity
    readonly property real shellLat: Config.sidrConfigStore ? Number(Config.sidrConfigStore.weatherLat) : 24.5854
    readonly property real shellLon: Config.sidrConfigStore ? Number(Config.sidrConfigStore.weatherLon) : 73.7125

    property real customLat: NaN
    property real customLon: NaN
    readonly property real activeLat: root.customCity !== "" ? root.customLat : root.shellLat
    readonly property real activeLon: root.customCity !== "" ? root.customLon : root.shellLon
    readonly property string locationKey: {
        if (isNaN(root.activeLat) || isNaN(root.activeLon))
            return root.effectiveCity + "@pending";
        return root.effectiveCity + "@" + root.activeLat.toFixed(3) + "," + root.activeLon.toFixed(3);
    }

    readonly property string cacheDir: (Quickshell.env("HOME") || "/home/hell") + "/.cache/ai-native-shell"
    readonly property string cachePath: root.customCity !== ""
        ? (root.cacheDir + "/lockscreen-weather.json")
        : (root.cacheDir + "/weather.json")

    property real tempC: NaN
    property int weatherCode: -1
    property bool isNight: false
    property bool loading: false

    readonly property real displayTempC: !isNaN(root.tempC) ? root.tempC : (root.sample ? 21.1 : NaN)
    readonly property int displayCode: root.weatherCode >= 0 ? root.weatherCode : (root.sample ? 2 : -1)

    readonly property real baseWidth: Math.max(1, measurement.implicitWidth)
    readonly property real baseHeight: Math.max(1, measurement.implicitHeight)
    readonly property real naturalWidth: baseWidth
    readonly property real naturalHeight: baseHeight

    opacity: (appearance.opacity ?? 100) / 100
    width: baseWidth * renderScale
    height: baseHeight * renderScale

    function applyWeatherJson(rawText, fromDisk) {
        const s = (rawText || "").trim();
        if (s === "") return;
        try {
            const data = JSON.parse(s);
            if (fromDisk && data && data._location_key && data._location_key !== root.locationKey)
                return;
            const cur = data && data.current ? data.current : null;
            if (cur) {
                if (cur.temperature_2m !== undefined)
                    root.tempC = Number(cur.temperature_2m);
                if (cur.weather_code !== undefined)
                    root.weatherCode = Math.round(Number(cur.weather_code));
                if (cur.is_day !== undefined)
                    root.isNight = Number(cur.is_day) === 0;
            }
        } catch (_e) {}
    }

    function refreshWeather() {
        if (root.customCity !== "" && (isNaN(root.customLat) || isNaN(root.customLon))) {
            if (!geocodeProc.running) {
                root.loading = true;
                geocodeProc.cityQuery = root.customCity;
                geocodeProc.running = true;
            }
            return;
        }
        if (isNaN(root.activeLat) || isNaN(root.activeLon))
            return;
        if (fetchProc.running)
            return;
        root.loading = true;
        fetchProc.requestUrl = "https://api.open-meteo.com/v1/forecast?latitude=" + root.activeLat
            + "&longitude=" + root.activeLon
            + "&current=temperature_2m,weather_code,is_day&timezone=auto";
        fetchProc.running = true;
    }

    Component.onCompleted: {
        root.applyWeatherJson(cacheFile.text(), true);
        root.refreshWeather();
    }

    onCustomCityChanged: {
        root.customLat = NaN;
        root.customLon = NaN;
        root.tempC = NaN;
        root.weatherCode = -1;
        root.refreshWeather();
    }

    onLocationKeyChanged: {
        if (root.customCity === "") {
            root.applyWeatherJson(cacheFile.text(), true);
            root.refreshWeather();
        }
    }

    FileView {
        id: cacheFile
        path: root.cachePath
        watchChanges: true
        printErrors: false
        onLoaded: root.applyWeatherJson(cacheFile.text(), true)
        onFileChanged: cacheFile.reload()
    }

    Process {
        id: geocodeProc
        property string cityQuery: ""
        command: [
            "curl", "-fsSL", "--max-time", "8", "--get",
            "--data-urlencode", "name=" + geocodeProc.cityQuery,
            "--data-urlencode", "count=1",
            "https://geocoding-api.open-meteo.com/v1/search"
        ]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text || "{}");
                    const hit = data && Array.isArray(data.results) && data.results.length > 0 ? data.results[0] : null;
                    if (hit && hit.latitude !== undefined && hit.longitude !== undefined) {
                        root.customLat = Number(hit.latitude);
                        root.customLon = Number(hit.longitude);
                        root.loading = false;
                        root.refreshWeather();
                        return;
                    }
                } catch (_e) {}
                root.loading = false;
            }
        }
        onExited: function(code) {
            if (code !== 0) root.loading = false;
        }
    }

    Process {
        id: fetchProc
        property string requestUrl: ""
        command: [
            "sh", "-c",
            "mkdir -p \"$1\" && tmp=$(mktemp \"$1/.lsweather.XXXXXX\") && if curl -fsSL --max-time 8 \"$2\" -o \"$tmp\"; then python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d[\"_location_key\"]=sys.argv[3]; open(sys.argv[2],\"w\").write(json.dumps(d)); print(json.dumps(d))' \"$tmp\" \"$3\" \"$4\" && rm -f \"$tmp\"; else rm -f \"$tmp\"; fi",
            "sh",
            root.cacheDir,
            fetchProc.requestUrl,
            root.cachePath,
            root.locationKey
        ]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                if ((text || "").trim() !== "")
                    root.applyWeatherJson(text, false);
            }
        }
        onExited: root.loading = false
    }

    Timer {
        interval: 900000
        running: root.visible && !root.sample
        repeat: true
        onTriggered: root.refreshWeather()
    }

    WidgetAppearance {
        widget: root
        style: root.appearance
        renderScale: root.renderScale
    }

    Mond.MondWeatherFace {
        id: measurement
        visible: false
        scaleFactor: 1.0
        locationText: root.effectiveCity.toUpperCase()
        tempC: root.displayTempC
        weatherCode: root.displayCode
        unit: root.settings.mondWeatherUnit === "C" ? "C" : "F"
        isNight: root.isNight
        loading: root.loading
        shadowEnabled: false
    }

    Item {
        id: renderedFace
        width: face.implicitWidth
        height: face.implicitHeight
        transformOrigin: Item.TopLeft
        scale: root._downscale
        enabled: !root.sample && root.interactive

        Mond.MondWeatherFace {
            id: face
            scaleFactor: root._faceScale
            locationText: root.effectiveCity.toUpperCase()
            tempC: root.displayTempC
            weatherCode: root.displayCode
            unit: root.settings.mondWeatherUnit === "C" ? "C" : "F"
            isNight: root.isNight
            loading: root.loading
            textColor: root.resolvedTextColor
            accentColor: root.resolvedAccentColor
            shadowEnabled: root.settings.mondWeatherShadow === true

            onRefreshClicked: root.refreshWeather()
        }
    }
}
