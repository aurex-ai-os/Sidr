# Windows transparency on Wayland

Sidr-managed Wine prefixes prefer Wine's native Wayland graphics driver when all of
these are true: the Wayland socket exists, the installed Wine is 11.11 or newer,
and the matching `winewayland.drv` binaries are installed. Sidr writes
`HKCU\Software\Wine\Drivers\Graphics = "wayland,x11"` into each managed app
prefix. The driver list keeps Wine's X11 driver as a fallback. Existing explicit
per-prefix `Graphics` settings are preserved; set `SIDR_WINE_GRAPHICS_DRIVER=x11`
to skip Sidr's automatic preference.

The fast-path schema is bumped so an old launcher falls back through the prefix
manager once and receives the registry setting. The prefix registry setting
continues to select the graphics driver on later fast-path launches.

## Diagnosis

On the affected host, `DISPLAY` and `WAYLAND_DISPLAY` were both set, Wine 11.23
and both graphics drivers were installed, and the Opera prefix had no explicit
`Graphics` selection. Wine gives X11 precedence when both drivers are available,
so the app was taking the Wine X11 driver through XWayland.

Two Wine X11 driver reports match the symptoms and describe different failure
modes:

- [Wine bug 60173](https://bugs.winehq.org/show_bug.cgi?id=60173): a Direct3D
  swap chain can create an opaque child X window over a `WS_EX_LAYERED` window,
  hiding otherwise correct `UpdateLayeredWindow` pixels behind black.
- [Wine bug 60556](https://bugs.winehq.org/show_bug.cgi?id=60556): XWayland's
  bounding shape can prevent updated pixels from reaching the compositor after a
  per-pixel-alpha window changes shape or size, leaving stale or black areas.

Wine 11.11 added layered-window support to `winewayland.drv` ([Wine release
notes](https://list.winehq.org/hyperkitty/list/wine-releases%40list.winehq.org/thread/S7ZATYQUJD5MPSKPFCNFCW4F53RCSCI3/)). Preferring that driver avoids these
X11/XWayland surface paths. Sidr does not change alpha bytes, paint over damaged
regions, change opacity, or turn off compositor effects.

The two Wine issues are distinct. The affected host's exact black patch was not
reproduced inside this coding session: its sandbox cannot connect to the host
Wayland/X11 sockets or wineserver. The pipeline evidence identifies the
problematic X11 path, and the graphics-driver preference routes supported Wine
prefixes around it; the manual smoke checks below are still required to confirm
the visual result on the desktop.

## Win32 visual probe

The small `services/tests/fixtures/layered-alpha-probe.cpp` program creates an
opaque host window and a `WS_EX_LAYERED` window containing rounded transparent
corners, a translucent menu-like panel, a semi-transparent popup, a real RGBA PNG,
and an animated PNG overlay. Its `d3d9` mode creates a D3D9Ex swap chain targeting
the layered HWND; `plain` displays only the opaque control window.

Build it with Wine's compiler:

```bash
wineg++ -m64 -municode services/tests/fixtures/layered-alpha-probe.cpp \
  -o /tmp/layered-alpha-probe.exe -lgdiplus -ld3d9 -lgdi32 -luser32
cp services/tests/fixtures/alpha-test.png /tmp/alpha-test.png
```

Run the layered and control modes through the same managed prefix:

```bash
WINEPREFIX="$HOME/.local/share/sidr/prefixes/opera-air-140-0-6074-79-b5504a" \
  /tmp/layered-alpha-probe.exe
WINEPREFIX="$HOME/.local/share/sidr/prefixes/opera-air-140-0-6074-79-b5504a" \
  /tmp/layered-alpha-probe.exe d3d9
WINEPREFIX="$HOME/.local/share/sidr/prefixes/opera-air-140-0-6074-79-b5504a" \
  /tmp/layered-alpha-probe.exe plain
```

The layered modes should show the host through rounded corners and transparent
PNG areas, retain the menu and popup colors, and leave no trails as the PNG
moves. The D3D9 mode checks layered-window behavior with a swap chain attached.
The `plain` mode verifies an ordinary opaque window. A visual run must be done
from a desktop terminal, outside a sandbox that blocks the display socket.

## Opera desktop smoke check

1. Close every Opera Air window and wait for its Wine server to exit.
2. Launch **Opera Air** from Spotlight so it uses its Sidr-managed prefix.
3. Confirm the client is using the native Wayland backend:

   ```bash
   hyprctl clients -j | jq -r '.[] | select(.title | contains("Opera Air")) | {title, class, xwayland}'
   ```

   The Opera client should report `xwayland: false`.
4. Open Opera's main menu, a page context menu, a tooltip, and Ctrl+Tab. Inspect
   the welcome page and a page containing the supplied transparent PNG. Repeatedly
   move/rescale a translucent overlay and check for black fills or trails.
5. Verify window switching, multiple Opera windows, rounded window corners, and
   shadows/blur. Open an ordinary opaque Windows app from Spotlight as a control.
6. Run the Win32 probe above in its layered, `d3d9`, and `plain` modes.

The Tier-2 VM path is not changed by this Wine driver selection. Its windows are
streamed from a Windows guest over RDP, so the VM path must be checked separately;
this document makes no VM transparency claim.
