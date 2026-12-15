import QtQuick
import QtTest
import "../../../shell/modules/display/DisplayLogic.js" as DisplayLogic
import "../../../shell/modules/lockscreen/LockscreenPlacement.js" as Placement

TestCase {
    name: "ShellLogic"

    function raisesError(callback) {
        try {
            callback()
        } catch (error) {
            return true
        }
        return false
    }

    function test_display_output_selection_and_classification() {
        const panel = { name: "eDP-1", width: 1920, height: 1080, scale: 1, x: 0, y: 0 }
        const external = { name: "DP-1", width: 2560, height: 1440, scale: 1, x: 1920, y: 0 }

        verify(DisplayLogic.isInternalPanel(panel))
        compare(DisplayLogic.internal([external, panel]).name, "eDP-1")
        verify(DisplayLogic.enabled(panel))
        compare(DisplayLogic.mode([panel], "DP-1"), 0)
        compare(DisplayLogic.mode([panel, external], "DP-1"), 2)
        verify(!DisplayLogic.mirrored(external, panel))

        const mirrored = Object.assign({}, external, { mirrorOf: "eDP-1" })
        compare(DisplayLogic.mode([panel, mirrored], "DP-1"), 1)

        const disabledPanel = Object.assign({}, panel, { disabled: true, width: 0, height: 0 })
        compare(DisplayLogic.mode([disabledPanel, external], "DP-1"), 3)
        compare(DisplayLogic.external([panel, external]).length, 1)
    }

    function test_display_specs_reject_unsafe_names_and_modes() {
        verify(DisplayLogic.spec({ name: "DP-1", width: 0, height: 0, availableModes: ["1920x1080@60Hz"] },
                                 { disabled: false }).mode === "1920x1080@60")
        verify(raisesError(function() { DisplayLogic.safeName("DP-1;exec") }))
        verify(raisesError(function() {
            DisplayLogic.spec({ name: "DP-1", width: 0, height: 0, availableModes: ["not-a-mode"] },
                              { disabled: false })
        }))
    }

    function test_lockscreen_placement_bounds_and_alignment() {
        compare(Placement.fit(800, 600, 432, 332, 1), 0.5)
        compare(Placement.offset("left", 500, 100, 32), 32)
        compare(Placement.offset("right", 500, 100, 32), 368)
        compare(Placement.localUrl("file:///tmp/wallpaper.png"), "file:///tmp/wallpaper.png")
        compare(Placement.localUrl("https://example.test/image.png"), "")
        compare(Placement.fileUrl("/tmp/a b.png"), "file:///tmp/a%20b.png")

        const snapped = Placement.snap(105, [0, 50], [100, 150], 0, 300, 8)
        compare(snapped.position, 100)
        compare(snapped.guide, 100)
        compare(snapped.distance, 5)
    }
}
