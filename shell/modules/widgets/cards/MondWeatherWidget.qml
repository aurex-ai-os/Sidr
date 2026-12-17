pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../../../themes"
import "../../../components"
import "../mond"

Item {
    id: card

    property var configStore: null
    property string sizePreset: "medium"

    readonly property bool frameless: (card.configStore && card.configStore.mondStyleFrameless !== undefined)
                                      ? Boolean(card.configStore.mondStyleFrameless)
                                      : true
    readonly property color accentColor: (card.configStore && card.configStore.mondAccentColor && card.configStore.mondAccentColor !== "")
                                         ? card.configStore.mondAccentColor
                                         : "#e87d1e"
    readonly property color textColor: (card.configStore && card.configStore.mondTextColor && card.configStore.mondTextColor !== "")
                                       ? card.configStore.mondTextColor
                                       : (card.frameless ? "#ffffff" : Tokens.text)
    readonly property string weatherUnit: (card.configStore && card.configStore.mondWeatherUnit === "C") ? "C" : "F"
    readonly property real scaleFactor: card.sizePreset === "compact" ? 0.84 : (card.sizePreset === "expanded" ? 1.16 : 1.0)
    readonly property int pad: card.frameless ? 6 : 16

    readonly property string overrideCity: (card.configStore && card.configStore.mondWeatherCity)
                                           ? String(card.configStore.mondWeatherCity).trim()
                                           : ""
    readonly property string baseCity: (card.configStore && card.configStore.weatherLocation !== "")
                                       ? String(card.configStore.weatherLocation).trim()
                                       : "Udaipur"
    readonly property string cityName: card.overrideCity !== "" ? card.overrideCity : card.baseCity
    readonly property bool usingOverrideCity: card.overrideCity !== ""
                                              && card.overrideCity.toLowerCase() !== card.baseCity.toLowerCase()

    readonly property real weatherLat: card.configStore ? card.configStore.weatherLat : 24.5854
    readonly property real weatherLon: card.configStore ? card.configStore.weatherLon : 73.7125
    readonly property string locationKey: card.usingOverrideCity
                                          ? ("city:" + card.cityName.toLowerCase())
                                          : (card.cityName + "@" + card.weatherLat.toFixed(3) + "," + card.weatherLon.toFixed(3))

    readonly property string cacheDir: (Quickshell.env("HOME") || "/home/hell") + "/.cache/ai-native-shell"
    readonly property string cachePath: card.cacheDir + (card.usingOverrideCity ? "/weather-mond.json" : "/weather.json")

    property real tempC: NaN
    property int weatherCode: -1
    property bool isNight: false
    property bool loading: false

    function applyWeatherJson(rawText, fromDisk) {
        const s = (rawText || "").trim();
        if (s === "") return;
        try {
            const data = JSON.parse(s);
            if (fromDisk && data && data._location_key !== card.locationKey) {
                return;
            }
            const cur = data && data.current ? data.current : null;
            if (cur) {
                if (cur.temperature_2m !== undefined) card.tempC = Number(cur.temperature_2m);
                if (cur.weather_code !== undefined) card.weatherCode = Math.round(Number(cur.weather_code));
                if (cur.is_day !== undefined) card.isNight = Number(cur.is_day) === 0;
            }
        } catch (e) {
            // Keep cached values on malformed response
        }
    }

    function fetchWeather() {
        if (fetchProc.running) return;
        card.loading = true;
        fetchProc.running = true;
    }

    Component.onCompleted: {
        card.applyWeatherJson(cacheFile.text(), true);
        card.fetchWeather();
    }

    onLocationKeyChanged: {
        card.tempC = NaN;
        card.weatherCode = -1;
        card.isNight = false;
        card.applyWeatherJson(cacheFile.text(), true);
        card.fetchWeather();
    }

    FileView {
        id: cacheFile
        path: card.cachePath
        watchChanges: true
        printErrors: false
        onLoaded: card.applyWeatherJson(cacheFile.text(), true)
        onFileChanged: cacheFile.reload()
    }

    Process {
        id: fetchProc
        command: [
            "python3", "-c",
            "import json, os, sys, urllib.parse, urllib.request\n"
            + "cache_dir, cache_path, loc_key, city, lat_s, lon_s, use_geo = sys.argv[1:8]\n"
            + "lat, lon = float(lat_s), float(lon_s)\n"
            + "if use_geo == '1' and city:\n"
            + "    gurl = 'https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name=' + urllib.parse.quote(city)\n"
            + "    with urllib.request.urlopen(gurl, timeout=8) as r:\n"
            + "        gdata = json.loads(r.read().decode('utf-8'))\n"
            + "    res = (gdata or {}).get('results') or []\n"
            + "    if not res:\n"
            + "        sys.exit(0)\n"
            + "    lat = float(res[0]['latitude'])\n"
            + "    lon = float(res[0]['longitude'])\n"
            + "url = f'https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}&current=temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m,is_day&daily=temperature_2m_max,temperature_2m_min&timezone=auto'\n"
            + "with urllib.request.urlopen(url, timeout=8) as r:\n"
            + "    data = json.loads(r.read().decode('utf-8'))\n"
            + "data['_location_key'] = loc_key\n"
            + "os.makedirs(cache_dir, exist_ok=True)\n"
            + "tmp = cache_path + '.tmp'\n"
            + "with open(tmp, 'w', encoding='utf-8') as f:\n"
            + "    json.dump(data, f)\n"
            + "os.replace(tmp, cache_path)\n"
            + "print(json.dumps(data))",
            card.cacheDir,
            card.cachePath,
            card.locationKey,
            card.cityName,
            String(card.weatherLat),
            String(card.weatherLon),
            card.usingOverrideCity ? "1" : "0"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                card.loading = false;
                if ((text || "").trim() !== "") {
                    card.applyWeatherJson(text, false);
                }
            }
        }

        onExited: card.loading = false
    }

    Timer {
        interval: 900000
        running: card.visible
        repeat: true
        onTriggered: card.fetchWeather()
    }

    implicitWidth: Math.max(Math.round(240 * card.scaleFactor), weatherFace.implicitWidth + card.pad * 2)
    implicitHeight: weatherFace.implicitHeight + card.pad * 2

    StyledRect {
        anchors.fill: parent
        variant: "popup"
        radius: 22
        visible: !card.frameless
    }

    MondWeatherFace {
        id: weatherFace
        anchors.fill: parent
        anchors.margins: card.pad
        locationText: card.cityName
        tempC: card.tempC
        weatherCode: card.weatherCode
        unit: card.weatherUnit
        isNight: card.isNight
        loading: card.loading
        scaleFactor: card.scaleFactor
        textColor: card.textColor
        accentColor: card.accentColor
        shadowEnabled: card.frameless
        onRefreshClicked: card.fetchWeather()
    }
}
