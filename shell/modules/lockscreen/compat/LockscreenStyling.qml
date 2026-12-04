pragma Singleton
import QtQuick
import "../../../themes"

QtObject {
    id: root

    function fontSize(offset) {
        return Math.max(8, Tokens.fontSizeSm + (Number(offset) || 0));
    }

    function radius(offset) {
        return Math.max(0, Tokens.radiusMd + (Number(offset) || 0));
    }

    function srItem(variant) {
        if (variant === "primary" || variant === "primaryfocus") return Tokens.accentText;
        if (variant === "overprimary") return Tokens.accentMauve;
        if (variant === "error") return Tokens.crust;
        return Tokens.text;
    }
}
