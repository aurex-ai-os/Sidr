// Small Wine/Win32 visual probe for alpha surfaces and D3D-targeted layered windows.
// Build and run instructions are in docs/WINDOWS_TRANSPARENCY.md.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <gdiplus.h>
#include <d3d9.h>

#include <cwchar>
#include <string>

using namespace Gdiplus;
using namespace Gdiplus::DllExports;

namespace {
constexpr int kWidth = 520;
constexpr int kHeight = 330;
HWND g_host = nullptr;
HWND g_layered = nullptr;
ULONG_PTR g_gdiplusToken = 0;
IDirect3D9Ex* g_d3d = nullptr;
IDirect3DDevice9Ex* g_device = nullptr;
int g_frame = 0;
bool g_plain = false;

std::wstring executable_dir() {
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(nullptr, path, MAX_PATH);
    std::wstring result(path);
    const size_t slash = result.find_last_of(L"\\/");
    return slash == std::wstring::npos ? L"." : result.substr(0, slash);
}

void fill_rect(GpGraphics* graphics, ARGB color, int x, int y, int w, int h) {
    GpSolidFill* brush = nullptr;
    if (GdipCreateSolidFill(color, &brush) == Ok) {
        GdipFillRectangleI(graphics, reinterpret_cast<GpBrush*>(brush), x, y, w, h);
        GdipDeleteBrush(reinterpret_cast<GpBrush*>(brush));
    }
}

void render_layered() {
    GpBitmap* bitmap = nullptr;
    GpGraphics* graphics = nullptr;
    if (GdipCreateBitmapFromScan0(kWidth, kHeight, 0, PixelFormat32bppARGB,
                                  nullptr, &bitmap) != Ok)
        return;
    if (GdipGetImageGraphicsContext(reinterpret_cast<GpImage*>(bitmap), &graphics) != Ok) {
        GdipDisposeImage(reinterpret_cast<GpImage*>(bitmap));
        return;
    }
    GdipGraphicsClear(graphics, 0x00000000);

    // The host behind this translucent rounded panel remains visible through its corners.
    fill_rect(graphics, 0xC2181E2A, 12, 12, kWidth - 24, kHeight - 24);
    fill_rect(graphics, 0xDC73BEFF, 12, 12, kWidth - 24, 2);
    fill_rect(graphics, 0xDC73BEFF, 12, kHeight - 14, kWidth - 24, 2);
    fill_rect(graphics, 0xDC73BEFF, 12, 12, 2, kHeight - 24);
    fill_rect(graphics, 0xDC73BEFF, kWidth - 14, 12, 2, kHeight - 24);

    // Semi-transparent menu and popup blocks.
    fill_rect(graphics, 0xDAEEF2FA, 34, 48, 178, 235);
    for (int row = 0; row < 5; ++row)
        fill_rect(graphics, 0x55303E54, 48, 88 + row * 40, 148, 1);
    fill_rect(graphics, 0x9E0F1420, 247, 64, 228, 82);
    fill_rect(graphics, 0xBEF0F4FF, 247, 64, 228, 1);
    fill_rect(graphics, 0xBEF0F4FF, 247, 145, 228, 1);

    // Load a real RGBA PNG and move it each frame to expose stale/black damage.
    const std::wstring pngPath = executable_dir() + L"\\alpha-test.png";
    GpImage* png = nullptr;
    if (GdipLoadImageFromFile(pngPath.c_str(), &png) == Ok) {
        GdipDrawImageRectI(graphics, png, 285 + (g_frame % 110), 185, 72, 72);
        GdipDisposeImage(png);
    } else {
        fill_rect(graphics, 0xBEF06478, 310 + (g_frame % 110), 190, 66, 66);
    }

    // Alternating translucent tiles reveal premultiplication and alpha blend errors.
    for (int y = 180; y < 260; y += 16) {
        for (int x = 220; x < 460; x += 16) {
            const ARGB color = ((x / 16 + y / 16) % 2) ? 0x305ADAA0 : 0x705ADAA0;
            fill_rect(graphics, color, x, y, 16, 16);
        }
    }

    BitmapData data{};
    Rect bounds(0, 0, kWidth, kHeight);
    if (GdipBitmapLockBits(bitmap, &bounds, ImageLockModeRead,
                           PixelFormat32bppARGB, &data) != Ok) {
        GdipDeleteGraphics(graphics);
        GdipDisposeImage(reinterpret_cast<GpImage*>(bitmap));
        return;
    }

    // Clear only the pixels outside the rounded 36px panel corners.
    for (int y = 12; y < kHeight - 12; ++y) {
        BYTE* row = static_cast<BYTE*>(data.Scan0) + y * data.Stride;
        for (int x = 12; x < kWidth - 12; ++x) {
            int cx = x, cy = y;
            if (x < 48 && y < 48) { cx = 48; cy = 48; }
            else if (x >= kWidth - 48 && y < 48) { cx = kWidth - 48; cy = 48; }
            else if (x < 48 && y >= kHeight - 48) { cx = 48; cy = kHeight - 48; }
            else if (x >= kWidth - 48 && y >= kHeight - 48) {
                cx = kWidth - 48; cy = kHeight - 48;
            }
            const int dx = x - cx, dy = y - cy;
            if (dx * dx + dy * dy > 36 * 36) {
                row[x * 4 + 0] = 0;
                row[x * 4 + 1] = 0;
                row[x * 4 + 2] = 0;
                row[x * 4 + 3] = 0;
            }
        }
    }

    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = kWidth;
    info.bmiHeader.biHeight = -kHeight;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void* dibBits = nullptr;
    HDC screen = GetDC(nullptr);
    HBITMAP dib = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &dibBits, nullptr, 0);
    HDC memory = CreateCompatibleDC(screen);
    HGDIOBJ oldBitmap = SelectObject(memory, dib);

    if (dibBits) {
        for (int y = 0; y < kHeight; ++y) {
            const BYTE* src = static_cast<const BYTE*>(data.Scan0) + y * data.Stride;
            BYTE* dst = static_cast<BYTE*>(dibBits) + y * kWidth * 4;
            for (int x = 0; x < kWidth; ++x) {
                const BYTE a = src[x * 4 + 3];
                dst[x * 4 + 0] = static_cast<BYTE>((src[x * 4 + 0] * a + 127) / 255);
                dst[x * 4 + 1] = static_cast<BYTE>((src[x * 4 + 1] * a + 127) / 255);
                dst[x * 4 + 2] = static_cast<BYTE>((src[x * 4 + 2] * a + 127) / 255);
                dst[x * 4 + 3] = a;
            }
        }
        POINT dstPoint{250, 150};
        POINT srcPoint{0, 0};
        SIZE size{kWidth, kHeight};
        BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(g_layered, screen, &dstPoint, &size, memory, &srcPoint,
                            0, &blend, ULW_ALPHA);
    }

    GdipBitmapUnlockBits(bitmap, &data);
    SelectObject(memory, oldBitmap);
    DeleteDC(memory);
    DeleteObject(dib);
    ReleaseDC(nullptr, screen);
    GdipDeleteGraphics(graphics);
    GdipDisposeImage(reinterpret_cast<GpImage*>(bitmap));
}

bool start_d3d9_swapchain() {
    if (Direct3DCreate9Ex(D3D_SDK_VERSION, &g_d3d) != D3D_OK)
        return false;
    D3DPRESENT_PARAMETERS params{};
    params.Windowed = TRUE;
    params.SwapEffect = D3DSWAPEFFECT_DISCARD;
    params.BackBufferFormat = D3DFMT_UNKNOWN;
    params.BackBufferWidth = kWidth;
    params.BackBufferHeight = kHeight;
    params.hDeviceWindow = g_layered;
    if (g_d3d->CreateDeviceEx(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, g_layered,
            D3DCREATE_SOFTWARE_VERTEXPROCESSING, &params, nullptr, &g_device) != D3D_OK)
        return false;
    g_device->Clear(0, nullptr, D3DCLEAR_TARGET, D3DCOLOR_ARGB(255, 180, 32, 32), 1.0f, 0);
    g_device->PresentEx(nullptr, nullptr, nullptr, nullptr, 0);
    return true;
}

LRESULT CALLBACK host_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps{};
        HDC dc = BeginPaint(hwnd, &ps);
        RECT rect{};
        GetClientRect(hwnd, &rect);
        HBRUSH brush = CreateSolidBrush(RGB(34, 58, 82));
        FillRect(dc, &rect, brush);
        DeleteObject(brush);
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, RGB(238, 244, 255));
        DrawTextW(dc, L"Opaque control window — alpha probe should composite over this", -1,
                  &rect, DT_CENTER | DT_TOP | DT_SINGLELINE);
        EndPaint(hwnd, &ps);
        return 0;
    }
    if (msg == WM_DESTROY) {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK overlay_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_TIMER) {
        ++g_frame;
        render_layered();
        if (g_device) {
            g_device->Clear(0, nullptr, D3DCLEAR_TARGET, D3DCOLOR_ARGB(255, 180, 32, 32), 1.0f, 0);
            g_device->PresentEx(nullptr, nullptr, nullptr, nullptr, 0);
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR commandLine, int show) {
    g_plain = commandLine && wcsstr(commandLine, L"plain");
    const bool d3dMode = commandLine && wcsstr(commandLine, L"d3d9");
    GdiplusStartupInput gdiplusInput;
    if (GdiplusStartup(&g_gdiplusToken, &gdiplusInput, nullptr) != Ok)
        return 2;

    WNDCLASSW hostClass{};
    hostClass.hInstance = instance;
    hostClass.lpfnWndProc = host_proc;
    hostClass.lpszClassName = L"SidrAlphaProbeHost";
    RegisterClassW(&hostClass);
    WNDCLASSW overlayClass{};
    overlayClass.hInstance = instance;
    overlayClass.lpfnWndProc = overlay_proc;
    overlayClass.lpszClassName = L"SidrAlphaProbeLayered";
    RegisterClassW(&overlayClass);

    g_host = CreateWindowExW(0, hostClass.lpszClassName,
        L"Sidr transparency probe — opaque control", WS_OVERLAPPEDWINDOW,
        70, 70, 1050, 700, nullptr, nullptr, instance, nullptr);
    ShowWindow(g_host, show);
    UpdateWindow(g_host);

    if (!g_plain) {
        g_layered = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
            overlayClass.lpszClassName, L"Sidr alpha overlay", WS_POPUP,
            250, 150, kWidth, kHeight, nullptr, nullptr, instance, nullptr);
        if (!g_layered) return 3;
        SetWindowPos(g_layered, HWND_TOPMOST, 250, 150, kWidth, kHeight, SWP_SHOWWINDOW);
        if (d3dMode && !start_d3d9_swapchain()) {
            MessageBoxW(g_host, L"Could not create the D3D9Ex swap chain; run without d3d9 to test alpha alone.",
                        L"Sidr transparency probe", MB_ICONWARNING);
        }
        SetTimer(g_layered, 1, 100, nullptr);
        render_layered();
    }

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (g_device) g_device->Release();
    if (g_d3d) g_d3d->Release();
    GdiplusShutdown(g_gdiplusToken);
    return 0;
}
