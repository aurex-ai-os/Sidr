pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"

// Renders 2D SMILES-solved atoms & covalent bonds using Sidr palette tokens
ColumnLayout {
    id: molRoot
    property var blockData: ({})
    spacing: 4

    RowLayout {
        Layout.fillWidth: true
        Text {
            visible: !!(molRoot.blockData && molRoot.blockData.formula)
            text: "Formula: " + String((molRoot.blockData && molRoot.blockData.formula) || "")
            font.family: Tokens.fontMono
            font.pixelSize: 10
            font.weight: Font.DemiBold
            color: Tokens.teal
        }
        Item { Layout.fillWidth: true }
        Text {
            visible: !!(molRoot.blockData && molRoot.blockData.smiles)
            text: String((molRoot.blockData && molRoot.blockData.smiles) || "")
            font.family: Tokens.fontMono
            font.pixelSize: 9
            color: Tokens.subtext0
            elide: Text.ElideRight
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 180
        radius: 8
        color: Tokens.glassRecessed
        border.color: Tokens.rimSubtle
        border.width: 1

        Canvas {
            id: molCanvas
            anchors.fill: parent
            anchors.margins: 8
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                const atoms = (molRoot.blockData && Array.isArray(molRoot.blockData.atoms)) ? molRoot.blockData.atoms : [];
                const bonds = (molRoot.blockData && Array.isArray(molRoot.blockData.bonds)) ? molRoot.blockData.bonds : [];

                for (let i = 0; i < bonds.length; i++) {
                    const b = bonds[i];
                    if (b.a >= atoms.length || b.b >= atoms.length) continue;
                    const aa = atoms[b.a], ab = atoms[b.b];
                    const x1 = Number(aa.x || 0.5) * width, y1 = Number(aa.y || 0.5) * height;
                    const x2 = Number(ab.x || 0.5) * width, y2 = Number(ab.y || 0.5) * height;
                    const dx = x2 - x1, dy = y2 - y1;
                    const dist = Math.max(1, Math.hypot(dx, dy));
                    const nx = -dy / dist * 3.0, ny = dx / dist * 3.0;
                    ctx.strokeStyle = b.aromatic ? Tokens.mauve : Tokens.subtext1;
                    ctx.lineWidth = 2.0;
                    const ord = Number(b.order || 1);
                    if (ord === 2) {
                        ctx.beginPath(); ctx.moveTo(x1 + nx, y1 + ny); ctx.lineTo(x2 + nx, y2 + ny); ctx.stroke();
                        ctx.beginPath(); ctx.moveTo(x1 - nx, y1 - ny); ctx.lineTo(x2 - nx, y2 - ny); ctx.stroke();
                    } else if (ord === 3) {
                        ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke();
                        ctx.beginPath(); ctx.moveTo(x1 + nx * 1.4, y1 + ny * 1.4); ctx.lineTo(x2 + nx * 1.4, y2 + ny * 1.4); ctx.stroke();
                        ctx.beginPath(); ctx.moveTo(x1 - nx * 1.4, y1 - ny * 1.4); ctx.lineTo(x2 - nx * 1.4, y2 - ny * 1.4); ctx.stroke();
                    } else {
                        ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke();
                    }
                }

                for (let i = 0; i < atoms.length; i++) {
                    const a = atoms[i];
                    const ax = Number(a.x || 0.5) * width;
                    const ay = Number(a.y || 0.5) * height;
                    const el = String(a.element || "C");
                    const col = el === "O" ? Tokens.red
                              : (el === "N" ? Tokens.blue
                              : (el === "S" ? Tokens.yellow
                              : (el === "F" || el === "Cl" ? Tokens.green : Tokens.mauve)));
                    ctx.fillStyle = Tokens.mantle;
                    ctx.strokeStyle = col;
                    ctx.lineWidth = 1.8;
                    ctx.beginPath();
                    ctx.arc(ax, ay, 10, 0, Math.PI * 2);
                    ctx.fill();
                    ctx.stroke();

                    ctx.fillStyle = Tokens.text;
                    ctx.font = "bold 10px \"" + Tokens.fontMono + "\"";
                    ctx.textAlign = "center";
                    ctx.textBaseline = "middle";
                    ctx.fillText(el, ax, ay);
                }
            }
        }
    }
}
