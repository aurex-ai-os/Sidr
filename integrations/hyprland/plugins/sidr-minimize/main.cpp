#include <hyprland/src/plugins/PluginAPI.hpp>
#include <lua.hpp>
#include <GLES3/gl3.h>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/desktop/view/window/WindowEffectsController.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/history/WindowHistoryTracker.hpp>
#include <hyprland/src/desktop/rule/windowRule/WindowRuleApplicator.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/render/transformer/Transformer.hpp>
#include <hyprland/src/render/transformer/TransformerList.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/render/Texture.hpp>
#include <hyprland/src/render/pass/ClearPassElement.hpp>
#include <hyprland/src/helpers/DeformableMesh.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

    inline HANDLE                           g_handle = nullptr;
    constexpr const char*                   TAG_MINIMIZED     = "sidr-minimized";
    constexpr double                        PI                = 3.14159265358979323846;
    constexpr double                        MINIMIZE_DUR_MS   = 320.0;
    constexpr double                        RESTORE_DUR_MS    = 340.0;
    constexpr size_t                        MESH_COLS         = 24;
    constexpr size_t                        MESH_ROWS         = 28;

    CHyprSignalListener                     g_renderPreChecksListener;
    CHyprSignalListener                     g_tickListener;
    CHyprSignalListener                     g_windowCloseListener;
    CHyprSignalListener                     g_windowDestroyListener;

    struct SMinimizedState {
        PHLWINDOWREF window;
        bool         wasFloating = false;
        Vector2D     dockLogical = {0.0, 0.0};
        uint64_t     order       = 0;
        bool         hidden      = false;
        bool         minimizing  = false;
    };

    inline uint64_t                         g_orderCounter = 0;
    inline std::unordered_map<uintptr_t, SMinimizedState> g_states;

    double clamp01(double v) {
        return std::clamp(v, 0.0, 1.0);
    }

    double smoothstep01(double edge0, double edge1, double x) {
        if (edge1 <= edge0)
            return x >= edge1 ? 1.0 : 0.0;
        const double t = clamp01((x - edge0) / (edge1 - edge0));
        return t * t * (3.0 - 2.0 * t);
    }

    double easeInOutCubic(double t) {
        t = clamp01(t);
        return t < 0.5 ? 4.0 * t * t * t : 1.0 - std::pow(-2.0 * t + 2.0, 3.0) * 0.5;
    }

    double easeOutCubic(double t) {
        t = clamp01(t);
        return 1.0 - std::pow(1.0 - t, 3.0);
    }

    uintptr_t winKey(const PHLWINDOW& w) {
        return reinterpret_cast<uintptr_t>(w.get());
    }

    bool isWindowMapped(const PHLWINDOW& w) {
        return w && w->backend().isMapped();
    }

    PHLWINDOW findWindowByAddrStr(const std::string& addrToken) {
        std::string hex = addrToken;
        if (hex.rfind("address:", 0) == 0)
            hex = hex.substr(8);
        if (hex.rfind("0x", 0) == 0 || hex.rfind("0X", 0) == 0)
            hex = hex.substr(2);
        if (hex.empty())
            return nullptr;

        char* endPtr = nullptr;
        const auto parsed = static_cast<uintptr_t>(std::strtoull(hex.c_str(), &endPtr, 16));
        if (!endPtr || *endPtr != '\0' || parsed == 0)
            return nullptr;

        for (const auto& w : Desktop::windowState()->windows()) {
            if (w && winKey(w) == parsed)
                return w;
        }
        return nullptr;
    }

    struct SParsedArgs {
        PHLWINDOW              target;
        std::optional<Vector2D> dockTarget;
    };

    SParsedArgs parseDispatchArgs(const std::string& arg, bool isMinimize) {
        SParsedArgs out;
        if (!arg.empty()) {
            std::vector<std::string> parts;
            std::stringstream        ss(arg);
            std::string              tok;
            while (std::getline(ss, tok, ',')) {
                while (!tok.empty() && tok.front() == ' ')
                    tok.erase(tok.begin());
                while (!tok.empty() && tok.back() == ' ')
                    tok.pop_back();
                parts.push_back(tok);
            }

            size_t coordStartIdx = 0;
            if (!parts.empty() && (parts[0].rfind("address:", 0) == 0 || parts[0].rfind("0x", 0) == 0 || parts[0].rfind("0X", 0) == 0)) {
                out.target    = findWindowByAddrStr(parts[0]);
                coordStartIdx = 1;
            } else if (!parts.empty() && parts[0].rfind("dock:", 0) == 0) {
                parts[0]      = parts[0].substr(5);
                coordStartIdx = 0;
            }

            if (parts.size() >= coordStartIdx + 2) {
                char*  e1 = nullptr;
                char*  e2 = nullptr;
                double dx = std::strtod(parts[coordStartIdx].c_str(), &e1);
                double dy = std::strtod(parts[coordStartIdx + 1].c_str(), &e2);
                if (e1 && *e1 == '\0' && e2 && *e2 == '\0')
                    out.dockTarget = Vector2D{dx, dy};
            }
        }

        if (!out.target && isMinimize)
            out.target = Desktop::focusState()->window();

        return out;
    }

    Vector2D defaultDockLogicalForWindow(const PHLWINDOW& w) {
        if (auto mon = w ? w->m_monitor.lock() : nullptr)
            return Vector2D{mon->m_position.x + mon->m_size.x * 0.5, mon->m_position.y + mon->m_size.y - 42.0};
        if (auto mon = Desktop::focusState()->monitor())
            return Vector2D{mon->m_position.x + mon->m_size.x * 0.5, mon->m_position.y + mon->m_size.y - 42.0};
        return Vector2D{960.0, 1038.0};
    }

    Vector2D resolveDockLogical(const PHLWINDOW& w, const std::optional<Vector2D>& explicitDock) {
        Vector2D pt = defaultDockLogicalForWindow(w);
        if (explicitDock.has_value()) {
            pt = *explicitDock;
        } else if (auto it = w ? g_states.find(winKey(w)) : g_states.end();
                   it != g_states.end() && it->second.dockLogical.x > 0.0 && it->second.dockLogical.y > 0.0) {
            pt = it->second.dockLogical;
        }

        if (auto mon = w ? w->m_monitor.lock() : Desktop::focusState()->monitor()) {
            pt.x = std::clamp(pt.x, mon->m_position.x + 24.0, mon->m_position.x + std::max(48.0, mon->m_size.x - 24.0));
            pt.y = std::clamp(pt.y, mon->m_position.y + 24.0, mon->m_position.y + std::max(48.0, mon->m_size.y - 28.0));
        }
        return pt;
    }

    void setMinimizedTag(const PHLWINDOW& w, bool enabled) {
        if (!w || !w->m_ruleApplicator)
            return;
        w->m_ruleApplicator->m_tagKeeper.applyTag(enabled ? "+sidr-minimized" : "-sidr-minimized", true);
        w->updateWindowData();
    }

    bool isWindowCurrentlyMinimized(const PHLWINDOW& w);

    void focusNextVisibleOnWorkspace(const PHLWORKSPACE& ws, const PHLWINDOW& excluded) {
        if (!ws)
            return;
        auto history = Desktop::History::windowTracker()->historyForWorkspace(ws);
        for (auto it = history.rbegin(); it != history.rend(); ++it) {
            auto candidate = it->lock();
            if (!isWindowMapped(candidate) || candidate == excluded || candidate->isHidden() || isWindowCurrentlyMinimized(candidate))
                continue;
            Desktop::focusState()->fullWindowFocus(candidate, Desktop::FOCUS_REASON_DESKTOP_STATE_CHANGE);
            return;
        }
        for (const auto& candidate : Desktop::windowState()->windows()) {
            if (!isWindowMapped(candidate) || candidate == excluded || candidate->m_workspace != ws || candidate->isHidden() || isWindowCurrentlyMinimized(candidate))
                continue;
            Desktop::focusState()->fullWindowFocus(candidate, Desktop::FOCUS_REASON_DESKTOP_STATE_CHANGE);
            return;
        }
        if (Desktop::focusState()->window() == excluded)
            Desktop::focusState()->resetWindowFocus();
    }

    void finalizeMinimize(const PHLWINDOW& w);
    void finalizeRestore(const PHLWINDOW& w);

    class CGenieMinimizeTransformer : public Render::IWindowTransformer {
      public:
        explicit CGenieMinimizeTransformer(PHLWINDOWREF window) : m_window(std::move(window)) {}
        ~CGenieMinimizeTransformer() override = default;

        void startMinimize(const Vector2D& dockLogical) {
            m_dockLogical = dockLogical;
            const auto now = std::chrono::steady_clock::now();
            if (m_active && !m_minimizing) {
                // Reverse smoothly from current progress without resetting
                m_startTime = now - std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                                        std::chrono::duration<double, std::milli>(m_progress * MINIMIZE_DUR_MS));
            } else {
                m_progress  = 0.0;
                m_startTime = now;
            }
            m_minimizing = true;
            m_active     = true;
            damageAndSchedule();
        }

        void startRestore(const Vector2D& dockLogical) {
            m_dockLogical = dockLogical;
            const auto now = std::chrono::steady_clock::now();
            if (m_active && m_minimizing) {
                const double elapsedRestore = (1.0 - m_progress) * RESTORE_DUR_MS;
                m_startTime = now - std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                                        std::chrono::duration<double, std::milli>(elapsedRestore));
            } else {
                m_progress  = 1.0;
                m_startTime = now;
            }
            m_minimizing = false;
            m_active     = true;
            damageAndSchedule();
        }

        void cancelImmediate() {
            m_active = false;
        }

        bool isMinimizing() const {
            return m_minimizing;
        }

        bool stepAnimation(const std::chrono::steady_clock::time_point& now) {
            if (!m_active)
                return false;

            auto w = m_window.lock();
            if (!isWindowMapped(w)) {
                m_active = false;
                return false;
            }

            const auto   mon    = w->m_monitor.lock();
            const double durMs  = m_minimizing ? MINIMIZE_DUR_MS : RESTORE_DUR_MS;
            const double elMs   = std::chrono::duration<double, std::milli>(now - m_startTime).count();
            const double prevT  = m_progress;
            if (m_minimizing)
                m_progress = clamp01(elMs / durMs);
            else
                m_progress = clamp01(1.0 - (elMs / durMs));

            const CBox localCur  = currentWindowLocalBox(w, mon);
            const CBox extLocal  = transformedExtents(localCur);
            if (mon) {
                CBox globalExt = extLocal;
                globalExt.translate(mon->m_position);
                globalExt.expand(8.0);
                g_pHyprRenderer->damageBox(globalExt);
                mon->scheduleFrame();
            }

            if (m_minimizing && m_progress >= 1.0) {
                m_active = false;
                finalizeMinimize(w);
                return false;
            }
            if (!m_minimizing && m_progress <= 0.0) {
                m_active = false;
                finalizeRestore(w);
                return false;
            }

            (void)prevT;
            return true;
        }

        int priority() const override {
            return 120;
        }

        bool active() const override {
            return m_active;
        }

        bool blocksDirectScanout() const override {
            return m_active;
        }

        CBox transformedExtents(const CBox& currentBox) const override {
            auto w   = m_window.lock();
            auto mon = w ? w->m_monitor.lock() : nullptr;

            Vector2D dockLocal = m_dockLogical;
            if (mon)
                dockLocal = m_dockLogical - mon->m_position;

            const double mouthHalfW = std::clamp(currentBox.w * 0.038, 12.0, 24.0);
            const double pad        = 24.0;

            const double minX = std::min(currentBox.x, dockLocal.x - mouthHalfW) - pad;
            const double minY = std::min(currentBox.y, dockLocal.y - pad) - pad;
            const double maxX = std::max(currentBox.x + currentBox.w, dockLocal.x + mouthHalfW) + pad;
            const double maxY = std::max(currentBox.y + currentBox.h, dockLocal.y + pad) + pad;

            CBox out{minX, minY, std::max(1.0, maxX - minX), std::max(1.0, maxY - minY)};
            if (mon) {
                const double limitW = std::max(1.0, mon->m_size.x + 256.0);
                const double limitH = std::max(1.0, mon->m_size.y + 256.0);
                const double cx0    = std::max(-128.0, out.x);
                const double cy0    = std::max(-128.0, out.y);
                const double cx1    = std::min(limitW, out.x + out.w);
                const double cy1    = std::min(limitH, out.y + out.h);
                out                 = CBox{cx0, cy0, std::max(2.0, cx1 - cx0), std::max(2.0, cy1 - cy0)};
            }
            return out;
        }

        CBox sourceBoxForOutput(const CBox& /*outputBox*/, const CBox& inputBox) const override {
            // Genie warps the entire window surface on every frame.
            return inputBox;
        }

        CBox transformBoxForDamage(const CBox& currentBox) const override {
            return transformedExtents(currentBox);
        }

        Render::SWindowTransformBuffer transform(Render::CRenderContext& ctx, const Render::SWindowTransformBuffer& in,
                                                 const Render::SWindowTransformContext& context) override {
            if (!m_active || !in.framebuffer)
                return in;

            auto srcTex = in.framebuffer->getTexture();
            if (!srcTex || srcTex->m_size.x <= 0.0 || srcTex->m_size.y <= 0.0 || in.box.w <= 0.0 || in.box.h <= 0.0)
                return in;

            auto mon = context.monitor.lock();
            if (!mon)
                return in;

            const double scale = std::max(0.5, static_cast<double>(mon->m_scale));
            CBox         outPx = context.outputBox;
            if (outPx.empty())
                outPx = Render::pixelBoxForLogical(transformedExtents(context.currentBox), scale);
            if (outPx.w < 2.0 || outPx.h < 2.0)
                return in;

            auto fb = g_pHyprRenderer->getWorkBuffer(ctx, outPx.size());
            if (!fb)
                return in;

            const CBox    localBox{0.0, 0.0, outPx.w, outPx.h};
            const CRegion damageRegion{localBox};

            auto drawScope = ctx.saveDrawState();
            auto fbScope   = g_pHyprRenderer->bindTempFB(ctx, fb);
            ctx.m_data.fbSize = fb->m_size;
            ctx.m_data.damage = CRegion{0.0, 0.0, fb->m_size.x, fb->m_size.y};
            g_pHyprRenderer->setProjectionType(ctx, Render::RPT_EXPORT);

            glDisable(GL_SCISSOR_TEST);
            glClearColor(0.0F, 0.0F, 0.0F, 0.0F);
            glClear(GL_COLOR_BUFFER_BIT);

            const CBox     winPx  = in.box;
            const Vector2D dockPx = (m_dockLogical - mon->m_position) * scale;

            // True 2-stage macOS Genie S-curve:
            //   1) Sides sweep inward into an hourglass chute before top glides down.
            //   2) Top accelerates along the curved chute down into the Dock mouth.
            double yTopProg = 0.0;
            double yBotProg = 0.0;
            double pinch    = 0.0;
            double alpha    = 1.0;

            if (m_minimizing) {
                const double t = m_progress;
                pinch          = smoothstep01(0.0, 0.32, t);
                yTopProg       = easeInOutCubic(clamp01((t - 0.22) / 0.78));
                yBotProg       = easeOutCubic(clamp01(t / 0.58));
                alpha          = 1.0 - smoothstep01(0.78, 1.0, t);
            } else {
                const double u = 1.0 - m_progress; // 0 -> 1 as window expands back out of dock
                yTopProg       = 1.0 - easeOutCubic(clamp01(u / 0.64));
                yBotProg       = 1.0 - easeInOutCubic(clamp01((u - 0.22) / 0.78));
                pinch          = 1.0 - smoothstep01(0.42, 1.0, u);
                alpha          = smoothstep01(0.0, 0.16, u);
            }

            const double mouthHalfW = std::clamp(winPx.w * 0.032, 11.0 * scale, 20.0 * scale);
            const double yTop       = std::lerp(winPx.y, dockPx.y - 6.0 * scale, yTopProg);
            const double yBot       = std::max(yTop + 1.0, std::lerp(winPx.y + winPx.h, dockPx.y, yBotProg));

            const bool   dockBelow  = dockPx.y > (winPx.y + 12.0 * scale);
            const double chuteTopY  = winPx.y;
            const double chuteSpanY = dockBelow ? std::max(12.0 * scale, dockPx.y - winPx.y) : std::max(12.0 * scale, winPx.h);

            const double texScaleU  = in.box.w / srcTex->m_size.x;
            const double texScaleV  = in.box.h / srcTex->m_size.y;

            const size_t gridW = MESH_COLS + 1;
            const size_t gridH = MESH_ROWS + 1;
            std::vector<SMeshRenderVertex> grid(gridW * gridH);

            for (size_t row = 0; row < gridH; ++row) {
                const double nv    = static_cast<double>(row) / static_cast<double>(MESH_ROWS);
                // Elastic stretch bias toward the mouth
                const double vBias = std::lerp(nv, std::pow(nv, 0.85), std::max(yBotProg, yTopProg) * 0.55);
                const double py    = std::lerp(yTop, yBot, vBias);

                const double s     = dockBelow ? clamp01((py - chuteTopY) / chuteSpanY) : clamp01(nv);
                // Asymmetric raised-cosine waist: flared top edge, dramatic curved waist, parallel dock neck
                const double sWarp = std::pow(s, 1.38);
                const double bell  = 0.5 - 0.5 * std::cos(PI * sWarp);

                const double chuteLeft  = std::lerp(winPx.x, dockPx.x - mouthHalfW, bell);
                const double chuteRight = std::lerp(winPx.x + winPx.w, dockPx.x + mouthHalfW, bell);

                const double rowLeft  = std::lerp(winPx.x, chuteLeft, pinch);
                const double rowRight = std::max(rowLeft + 1.0, std::lerp(winPx.x + winPx.w, chuteRight, pinch));

                const float vyNorm = static_cast<float>((py - outPx.y) / outPx.h);
                const float tvNorm = static_cast<float>(nv * texScaleV);

                for (size_t col = 0; col < gridW; ++col) {
                    const double nu     = static_cast<double>(col) / static_cast<double>(MESH_COLS);
                    const double px     = std::lerp(rowLeft, rowRight, nu);

                    auto& vert          = grid[row * gridW + col];
                    vert.x              = static_cast<float>((px - outPx.x) / outPx.w);
                    vert.y              = vyNorm;
                    vert.u              = static_cast<float>(nu * texScaleU);
                    vert.v              = tvNorm;
                }
            }

            std::vector<SMeshRenderVertex> tris;
            tris.reserve(MESH_COLS * MESH_ROWS * 6);
            for (size_t row = 0; row < MESH_ROWS; ++row) {
                for (size_t col = 0; col < MESH_COLS; ++col) {
                    const auto& v00 = grid[row * gridW + col];
                    const auto& v10 = grid[row * gridW + (col + 1)];
                    const auto& v01 = grid[(row + 1) * gridW + col];
                    const auto& v11 = grid[(row + 1) * gridW + (col + 1)];

                    tris.push_back(v00);
                    tris.push_back(v01);
                    tris.push_back(v10);

                    tris.push_back(v10);
                    tris.push_back(v01);
                    tris.push_back(v11);
                }
            }

            Render::GL::CHyprOpenGLImpl::STextureRenderData texData;
            texData.damage        = &damageRegion;
            texData.a             = static_cast<float>(std::clamp(alpha, 0.0, 1.0));
            texData.overallA      = 1.0F;
            texData.allowCustomUV = true;
            texData.allowDim      = true;

            Render::GL::g_pHyprOpenGL->renderTextureMesh(ctx, srcTex, localBox, tris, texData);

            return Render::SWindowTransformBuffer{
                .framebuffer = fb,
                .box         = outPx,
                .success     = true,
            };
        }

      private:
        static CBox currentWindowLocalBox(const PHLWINDOW& w, const PHLMONITOR& mon) {
            CBox b = w->geometricBox(Desktop::View::IGeometric::GEOMETRIC_CURRENT);
            if (mon)
                b.translate(-mon->m_position);
            return b;
        }

        void damageAndSchedule() const {
            auto w = m_window.lock();
            if (!w)
                return;
            auto mon = w->m_monitor.lock();
            if (!mon)
                return;
            CBox ext = transformedExtents(currentWindowLocalBox(w, mon));
            ext.translate(mon->m_position);
            ext.expand(16.0);
            g_pHyprRenderer->damageBox(ext);
            mon->scheduleFrame();
        }

        PHLWINDOWREF                          m_window;
        bool                                  m_active     = false;
        bool                                  m_minimizing = true;
        double                                m_progress   = 0.0;
        Vector2D                              m_dockLogical;
        std::chrono::steady_clock::time_point m_startTime;
    };

    CGenieMinimizeTransformer* getOrCreateGenieTransformer(const PHLWINDOW& w) {
        if (!w)
            return nullptr;
        const auto& list = w->effects().transformers();
        if (!list)
            return nullptr;
        if (auto* existing = list->get<CGenieMinimizeTransformer>())
            return existing;
        return list->emplace<CGenieMinimizeTransformer>(PHLWINDOWREF{w});
    }

    CGenieMinimizeTransformer* findGenieTransformer(const PHLWINDOW& w) {
        if (!w)
            return nullptr;
        const auto& list = w->effects().transformers();
        return list ? list->get<CGenieMinimizeTransformer>() : nullptr;
    }

    void finalizeMinimize(const PHLWINDOW& w) {
        if (!w)
            return;

        const auto ws  = w->m_workspace;
        const auto mon = w->m_monitor.lock();
        const auto key = winKey(w);

        auto& st = g_states[key];
        if (!st.minimizing)
            return;

        st.window     = w;
        st.minimizing = false;
        st.hidden     = true;
        if (st.order == 0)
            st.order = ++g_orderCounter;

        setMinimizedTag(w, true);
        w->backend().setMinimized(true);

        w->setHidden(true);

        if (!st.wasFloating && w->layoutTarget() && w->layoutTarget()->space()) {
            g_layoutManager->removeTarget(w->layoutTarget());
            if (mon)
                g_layoutManager->recalculateMonitor(mon);
        }

        focusNextVisibleOnWorkspace(ws, w);
        Event::bus()->m_events.window.minimize.emit(w, true);

        if (mon) {
            g_pHyprRenderer->damageMonitor(mon);
            mon->scheduleFrame();
        }
    }

    void finalizeRestore(const PHLWINDOW& w) {
        if (!w)
            return;
        if (auto mon = w->m_monitor.lock()) {
            g_pHyprRenderer->damageWindow(w, true);
            mon->scheduleFrame();
        }
    }

    bool isWindowCurrentlyMinimized(const PHLWINDOW& w) {
        if (!w)
            return false;
        auto it = g_states.find(winKey(w));
        if (it != g_states.end() && (it->second.hidden || it->second.minimizing))
            return true;
        if (auto xf = findGenieTransformer(w); xf && xf->active() && xf->isMinimizing())
            return true;
        return w->isHidden() && w->m_ruleApplicator && w->m_ruleApplicator->m_tagKeeper.isTagged(TAG_MINIMIZED, true);
    }

    PHLWINDOW pickRestoreCandidate(const PHLWINDOW& explicitTarget) {
        if (explicitTarget)
            return isWindowCurrentlyMinimized(explicitTarget) ? explicitTarget : nullptr;

        const auto focusedMon = Desktop::focusState()->monitor();
        const auto activeWs   = focusedMon ? focusedMon->m_activeWorkspace : nullptr;

        PHLWINDOW bestSameWs  = nullptr;
        uint64_t  bestOrderWs = 0;

        PHLWINDOW bestAny     = nullptr;
        uint64_t  bestOrder   = 0;

        for (auto it = g_states.begin(); it != g_states.end();) {
            auto w = it->second.window.lock();
            if (!isWindowMapped(w)) {
                it = g_states.erase(it);
                continue;
            }
            if (it->second.hidden || it->second.minimizing) {
                if (activeWs && w->m_workspace == activeWs && it->second.order >= bestOrderWs) {
                    bestOrderWs = it->second.order;
                    bestSameWs  = w;
                }
                if (it->second.order >= bestOrder) {
                    bestOrder = it->second.order;
                    bestAny   = w;
                }
            }
            ++it;
        }

        if (bestSameWs)
            return bestSameWs;
        if (bestAny)
            return bestAny;

        // Fallback if window carries sidr-minimized tag + hidden even without map entry
        for (const auto& w : Desktop::windowState()->windows()) {
            if (isWindowMapped(w) && isWindowCurrentlyMinimized(w)) {
                if (activeWs && w->m_workspace == activeWs)
                    return w;
                bestAny = w;
            }
        }
        return bestAny;
    }

    SDispatchResult onMinimizeDispatch(std::string arg) {
        const auto parsed = parseDispatchArgs(arg, true);
        const auto w      = parsed.target;
        if (!isWindowMapped(w))
            return SDispatchResult{};

        if (w->m_workspace && std::holds_alternative<Workspace::SWorkspaceSpecialID>(w->m_workspace->id())) {
            // Keep special workspaces intact without double-hiding
            return SDispatchResult{};
        }

        if (isWindowCurrentlyMinimized(w))
            return SDispatchResult{};

        // If fullscreened, leave fullscreen cleanly so Genie funnel and post-minimize state match normal window bounds
        if (Fullscreen::controller() && Fullscreen::controller()->isFullscreen(w))
            Fullscreen::controller()->setFullscreenMode(w, Fullscreen::FSMODE_NONE, Fullscreen::FSMODE_NONE);

        const auto key  = winKey(w);
        const auto dock = resolveDockLogical(w, parsed.dockTarget);

        auto& st       = g_states[key];
        st.window      = w;
        st.wasFloating = w->isFloating();
        st.dockLogical = dock;
        st.order       = ++g_orderCounter;
        st.hidden      = false;
        st.minimizing  = true;

        auto xf = getOrCreateGenieTransformer(w);
        if (!xf) {
            finalizeMinimize(w);
            return SDispatchResult{};
        }

        // Tag immediately so Dock reveals the target icon cleanly at 0ms and restore can reverse mid-flight,
        // while keeping focus and Z-order on w until finalizeMinimize so window.active rules do not raise
        // sibling floating windows over the Genie warp.
        setMinimizedTag(w, true);
        Desktop::windowState()->raise(w);
        w->finishAnimation();

        xf->startMinimize(dock);
        return SDispatchResult{};
    }

    SDispatchResult onRestoreDispatch(std::string arg) {
        const auto parsed = parseDispatchArgs(arg, false);
        const auto w      = pickRestoreCandidate(parsed.target);
        if (!isWindowMapped(w))
            return SDispatchResult{};

        const auto key  = winKey(w);
        const auto dock = resolveDockLogical(w, parsed.dockTarget);

        bool wasFloating = w->isFloating();
        if (auto it = g_states.find(key); it != g_states.end()) {
            wasFloating            = it->second.wasFloating;
            it->second.hidden      = false;
            it->second.minimizing  = false;
        }

        const auto ws  = w->m_workspace;
        const auto mon = w->m_monitor.lock();

        // If minimized window lives on another workspace, bring that workspace into view rather than moving the window across workspaces
        if (mon && ws && mon->m_activeWorkspace != ws)
            mon->changeWorkspace(ws);

        setMinimizedTag(w, false);
        w->backend().setMinimized(false);

        if (!wasFloating && ws && w->layoutTarget() && !w->layoutTarget()->space()) {
            g_layoutManager->newTarget(w->layoutTarget(), ws->space());
            if (mon)
                g_layoutManager->recalculateMonitor(mon);
            if (w->layoutTarget())
                w->layoutTarget()->warpPositionSize();
        }

        w->setHidden(false);
        w->finishAnimation();

        Event::bus()->m_events.window.minimize.emit(w, false);
        Desktop::windowState()->raise(w);
        Desktop::focusState()->fullWindowFocus(w, Desktop::FOCUS_REASON_DESKTOP_STATE_CHANGE);

        if (auto xf = getOrCreateGenieTransformer(w))
            xf->startRestore(dock);

        if (mon) {
            g_pHyprRenderer->damageMonitor(mon);
            mon->scheduleFrame();
        }

        return SDispatchResult{};
    }

    void stepAnimationsForMonitor(const PHLMONITOR& filterMon) {
        const auto now = std::chrono::steady_clock::now();
        for (const auto& w : Desktop::windowState()->windows()) {
            if (!w)
                continue;
            if (filterMon && w->m_monitor.lock() != filterMon)
                continue;
            if (auto xf = findGenieTransformer(w); xf && xf->active())
                xf->stepAnimation(now);
        }
    }

    void cleanupWindowState(const PHLWINDOW& w) {
        if (!w)
            return;
        g_states.erase(winKey(w));
    }

    void restoreAllOnUnload() {
        std::vector<PHLWINDOW> toRestore;
        toRestore.reserve(g_states.size());
        for (const auto& [_, st] : g_states) {
            if (auto w = st.window.lock())
                toRestore.push_back(w);
        }

        for (const auto& w : toRestore) {
            if (auto xf = findGenieTransformer(w))
                xf->cancelImmediate();

            if (isWindowCurrentlyMinimized(w)) {
                setMinimizedTag(w, false);
                w->backend().setMinimized(false);
                if (w->m_workspace && w->layoutTarget() && !w->layoutTarget()->space() && !w->isFloating())
                    g_layoutManager->newTarget(w->layoutTarget(), w->m_workspace->space());
                w->setHidden(false);
            }
            if (auto mon = w->m_monitor.lock()) {
                g_layoutManager->recalculateMonitor(mon);
                g_pHyprRenderer->damageMonitor(mon);
            }
        }
        g_states.clear();
    }

    int luaMinimize(lua_State* L) {
        std::string arg;
        if (lua_gettop(L) >= 1 && lua_isstring(L, 1)) {
            const char* s = lua_tostring(L, 1);
            if (s)
                arg = s;
        }
        onMinimizeDispatch(arg);
        lua_pushboolean(L, 1);
        return 1;
    }

    int luaRestore(lua_State* L) {
        std::string arg;
        if (lua_gettop(L) >= 1 && lua_isstring(L, 1)) {
            const char* s = lua_tostring(L, 1);
            if (s)
                arg = s;
        }
        onRestoreDispatch(arg);
        lua_pushboolean(L, 1);
        return 1;
    }

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;

    const std::string serverHash = __hyprland_api_get_hash();
    const std::string clientHash = __hyprland_api_get_client_hash();
    if (serverHash != clientHash) {
        HyprlandAPI::addNotification(handle, "[sidr-minimize] ABI hash mismatch vs running Hyprland!", CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[sidr-minimize] Version mismatch");
    }

    HyprlandAPI::addDispatcherV2(handle, "sidr:minimize", onMinimizeDispatch);
    HyprlandAPI::addDispatcherV2(handle, "sidr:restore", onRestoreDispatch);
    HyprlandAPI::addLuaFunction(handle, "sidr", "minimize", luaMinimize);
    HyprlandAPI::addLuaFunction(handle, "sidr", "restore", luaRestore);

    g_renderPreChecksListener = Event::bus()->m_events.render.preChecks.listen([](PHLMONITOR mon) {
        stepAnimationsForMonitor(mon);
    });

    g_tickListener = Event::bus()->m_events.tick.listen([]() {
        stepAnimationsForMonitor(nullptr);
    });

    g_windowCloseListener = Event::bus()->m_events.window.close.listen([](PHLWINDOW w) {
        cleanupWindowState(w);
    });

    g_windowDestroyListener = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF wref) {
        if (auto w = wref.lock())
            cleanupWindowState(w);
    });

    return {
        "sidr-minimize",
        "True in-workspace minimize with macOS-style curved Genie warp animation",
        "Sidr / Aurex AI",
        "1.0.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    HyprlandAPI::removeLuaFunction(g_handle, "sidr", "minimize");
    HyprlandAPI::removeLuaFunction(g_handle, "sidr", "restore");
    HyprlandAPI::removeDispatcher(g_handle, "sidr:minimize");
    HyprlandAPI::removeDispatcher(g_handle, "sidr:restore");

    g_renderPreChecksListener.reset();
    g_tickListener.reset();
    g_windowCloseListener.reset();
    g_windowDestroyListener.reset();

    restoreAllOnUnload();
}
