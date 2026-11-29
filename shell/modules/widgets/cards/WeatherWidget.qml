pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../../themes"
import "../../../components"

StyledRect {
    id: card

    property var configStore: null

    variant: "popup"
    radius: 22
    implicitWidth: 316
    implicitHeight: contentCol.implicitHeight + 24

    readonly property string cityName: (card.configStore && card.configStore.weatherLocation !== "")
                                       ? card.configStore.weatherLocation
                                       : "Udaipur"
    readonly property real weatherLat: card.configStore ? card.configStore.weatherLat : 24.5854
    readonly property real weatherLon: card.configStore ? card.configStore.weatherLon : 73.7125
    readonly property string locationKey: card.cityName + "@" + card.weatherLat.toFixed(3) + "," + card.weatherLon.toFixed(3)

    readonly property string cacheDir: (Quickshell.env("HOME") || "/home/hell") + "/.cache/ai-native-shell"
    readonly property string cachePath: card.cacheDir + "/weather.json"
    readonly property string apiUrl: "https://api.open-meteo.com/v1/forecast?latitude=" + card.weatherLat
                                     + "&longitude=" + card.weatherLon
                                     + "&current=temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min&timezone=auto"

    property real tempC: NaN
    property real tempHighC: NaN
    property real tempLowC: NaN
    property real windKmh: NaN
    property int humidityPct: -1
    property int weatherCode: -1
    property bool loading: false

    readonly property string conditionLabel: {
        const c = card.weatherCode;
        if (c < 0) return "Syncing " + card.cityName + "…";
        if (c === 0) return "Clear Sky";
        if (c <= 2) return "Partly Cloudy";
        if (c === 3) return "Overcast";
        if (c === 45 || c === 48) return "Misty Fog";
        if (c >= 51 && c <= 57) return "Light Drizzle";
        if (c >= 61 && c <= 67) return "Rain Showers";
        if (c >= 71 && c <= 77) return "Snowfall";
        if (c >= 80 && c <= 82) return "Rain Squalls";
        if (c >= 95) return "Thunderstorm";
        return "Mild Breeze";
    }

    readonly property string iconKind: {
        const c = card.weatherCode;
        if (c < 0 || c <= 1) return "sun";
        if (c === 2) return "partly";
        if (c === 3 || c === 45 || c === 48) return "cloud";
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return "rain";
        if (c >= 95) return "storm";
        return "cloud";
    }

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
                if (cur.wind_speed_10m !== undefined) card.windKmh = Number(cur.wind_speed_10m);
                if (cur.relative_humidity_2m !== undefined) card.humidityPct = Math.round(Number(cur.relative_humidity_2m));
                if (cur.weather_code !== undefined) card.weatherCode = Math.round(Number(cur.weather_code));
            }
            const daily = data && data.daily ? data.daily : null;
            if (daily) {
                if (Array.isArray(daily.temperature_2m_max) && daily.temperature_2m_max.length > 0) {
                    card.tempHighC = Number(daily.temperature_2m_max[0]);
                }
                if (Array.isArray(daily.temperature_2m_min) && daily.temperature_2m_min.length > 0) {
                    card.tempLowC = Number(daily.temperature_2m_min[0]);
                }
            }
            weatherGlyph.requestPaint();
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
        card.tempHighC = NaN;
        card.tempLowC = NaN;
        card.windKmh = NaN;
        card.humidityPct = -1;
        card.weatherCode = -1;
        card.fetchWeather();
    }

    FileView {
        id: cacheFile
        path: card.cachePath
        watchChanges: false
        printErrors: false
        onLoaded: card.applyWeatherJson(cacheFile.text(), true)
    }

    Process {
        id: fetchProc
        command: [
            "sh",
            "-c",
            "mkdir -p \"$1\" && tmp=$(mktemp \"$1/.weather.XXXXXX\") && if curl -fsSL --max-time 8 \"$2\" -o \"$tmp\"; then python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d[\"_location_key\"]=sys.argv[3]; open(sys.argv[2],\"w\").write(json.dumps(d)); print(json.dumps(d))' \"$tmp\" \"$3\" \"$4\" && rm -f \"$tmp\"; else rm -f \"$tmp\"; fi",
            "sh",
            card.cacheDir,
            card.apiUrl,
            card.cachePath,
            card.locationKey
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
        interval: 900000 // 15 minutes
        running: card.visible
        repeat: true
        onTriggered: card.fetchWeather()
    }

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            Canvas {
                id: weatherGlyph
                implicitWidth: 38
                implicitHeight: 38

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const k = card.iconKind;

                    if (k === "sun" || k === "partly") {
                        const sx = k === "partly" ? 14 : 19;
                        const sy = k === "partly" ? 13 : 19;
                        const r = k === "partly" ? 6.5 : 8;
                        ctx.fillStyle = Tokens.yellow;
                        ctx.beginPath();
                        ctx.arc(sx, sy, r, 0, Math.PI * 2);
                        ctx.fill();

                        ctx.strokeStyle = Tokens.yellow;
                        ctx.lineWidth = 1.8;
                        ctx.lineCap = "round";
                        for (let i = 0; i < 8; i++) {
                            const a = (Math.PI / 4) * i;
                            ctx.beginPath();
                            ctx.moveTo(sx + Math.cos(a) * (r + 2.5), sy + Math.sin(a) * (r + 2.5));
                            ctx.lineTo(sx + Math.cos(a) * (r + 5.0), sy + Math.sin(a) * (r + 5.0));
                            ctx.stroke();
                        }
                    }

                    if (k !== "sun") {
                        ctx.fillStyle = k === "storm" ? Tokens.subtext1 : Tokens.text;
                        ctx.beginPath();
                        ctx.arc(15, 22, 6.5, Math.PI * 0.5, Math.PI * 1.6);
                        ctx.arc(22, 18, 7.5, Math.PI * 1.1, Math.PI * 1.95);
                        ctx.arc(28, 22.5, 5.5, Math.PI * 1.5, Math.PI * 0.5);
                        ctx.lineTo(15, 28.5);
                        ctx.closePath();
                        ctx.fill();
                    }

                    if (k === "rain") {
                        ctx.strokeStyle = Tokens.accentBlue;
                        ctx.lineWidth = 2.0;
                        ctx.lineCap = "round";
                        for (let dx = 14; dx <= 26; dx += 6) {
                            ctx.beginPath();
                            ctx.moveTo(dx, 30);
                            ctx.lineTo(dx - 2, 35);
                            ctx.stroke();
                        }
                    } else if (k === "storm") {
                        ctx.strokeStyle = Tokens.yellow;
                        ctx.lineWidth = 2.2;
                        ctx.lineJoin = "round";
                        ctx.beginPath();
                        ctx.moveTo(21, 28);
                        ctx.lineTo(17.5, 32.5);
                        ctx.lineTo(21.5, 32.5);
                        ctx.lineTo(18.5, 36.5);
                        ctx.stroke();
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: isNaN(card.tempC) ? "--°" : Math.round(card.tempC) + "°C"
                        color: Tokens.text
                        font.family: Tokens.fontSans
                        font.pixelSize: 22
                        font.weight: Font.Bold
                    }

                    Text {
                        text: card.cityName
                        color: Tokens.accentBlue
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        radius: 12
                        color: refreshMouse.containsMouse ? Tokens.pillHover : "transparent"

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 13
                            color: Tokens.subtext0
                            opacity: card.loading ? 0.45 : 0.9
                        }

                        MouseArea {
                            id: refreshMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.fetchWeather()
                        }
                    }
                }

                Text {
                    text: card.conditionLabel
                    color: Tokens.subtext1
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Text {
                text: (!isNaN(card.tempHighC) && !isNaN(card.tempLowC))
                    ? ("H:" + Math.round(card.tempHighC) + "°  L:" + Math.round(card.tempLowC) + "°")
                    : "H:--°  L:--°"
                color: Tokens.subtext0
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.Medium
            }

            Item { Layout.fillWidth: true }

            Text {
                text: (!isNaN(card.windKmh) ? Math.round(card.windKmh) + " km/h" : "-- km/h")
                    + " · "
                    + (card.humidityPct >= 0 ? card.humidityPct + "%" : "--%")
                color: Tokens.subtext0
                font.family: Tokens.fontSans
                font.pixelSize: 11
            }
        }
    }
}
