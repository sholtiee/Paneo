#include "paneo_scene.h"
#include "quickjs.h"
#include "physics.hpp"

#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <new>
#include <string>

namespace {
using Clock = std::chrono::steady_clock;
constexpr std::size_t MaxBytes = 512 * 1024;
constexpr int MaxCommands = 4096;
constexpr char Prefix[] = R"({"background":")";
constexpr int EvalFlags = JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_STRICT;

bool scalar(JSContext *ctx, JSValueConst value, double &out) {
    return JS_IsNumber(value) && JS_ToFloat64(ctx, &out, value) == 0 &&
           std::isfinite(out) && std::abs(out) <= 1e6;
}

bool color(JSContext *ctx, JSValueConst value, char *out) {
    if (!JS_IsString(value)) return false;
    size_t length = 0;
    const char *text = JS_ToCStringLen(ctx, &length, value);
    if (!text) return false;
    bool ok = length == 7 && text[0] == '#' &&
              std::strspn(text + 1, "0123456789abcdefABCDEF") == 6;
    if (ok) std::memcpy(out, text, 7);
    JS_FreeCString(ctx, text);
    return ok;
}

// Null-prototype frame objects do not inherit setters from the scene.
bool put(JSContext *ctx, JSValueConst object, const char *key, JSValue value) {
    return !JS_IsException(value) && JS_SetPropertyStr(ctx, object, key, value) >= 0;
}
} // namespace

struct PaneoScene {
    JSRuntime *runtime = nullptr;
    JSContext *ctx = nullptr;
    JSValue params = JS_UNDEFINED;
    JSValue frame = JS_UNDEFINED;
    Clock::time_point deadline;
    unsigned seed = 0;
    std::uint32_t randomState = 0;
    double previous = -1;
    char error[384] = {};
    std::string output;
    int count = 0;
    bool drawing = false;

#include "physics_js.inc"

    ~PaneoScene() {
        if (ctx) {
            JS_FreeValue(ctx, params);
            JS_FreeValue(ctx, frame);
            JS_FreeContext(ctx);
        }
        if (runtime) JS_FreeRuntime(runtime);
    }

    void fail(const char *message) {
        if (!error[0]) std::snprintf(error, sizeof(error), "%s", message);
    }

    void exception() {
        JSValue exc = JS_GetException(ctx);
        if (!error[0]) {
            const char *text = JS_ToCString(ctx, exc);
            if (text) {
                // Error strings cross a UTF-8 C boundary. Preserve the longest
                // complete prefix, even if an author throws a very long string.
                size_t n = std::strlen(text);
                if (n >= sizeof(error)) {
                    n = sizeof(error) - 1;
                    while (n && (text[n] & 0xC0) == 0x80) --n;
                }
                std::memcpy(error, text, n);
                JS_FreeCString(ctx, text);
            }
            fail("JavaScript exception");
        }
        JS_FreeValue(ctx, exc);
    }

    bool expired() {
        if (Clock::now() >= deadline) fail("Scene time limit exceeded");
        return error[0] != 0;
    }

    static int interrupt(JSContext *, void *opaque) {
        return static_cast<PaneoScene *>(opaque)->expired();
    }

    static JSValue random(JSContext *ctx, JSValueConst, int, JSValueConst *) {
        auto &x = static_cast<PaneoScene *>(JS_GetContextOpaque(ctx))->randomState;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        return JS_NewFloat64(ctx, x / 4294967296.0);
    }

    enum Shape { Background, Circle, Line, Rect };
    static JSValue draw(JSContext *ctx, JSValueConst, int argc, JSValueConst *args, int shape) {
        auto &s = *static_cast<PaneoScene *>(JS_GetContextOpaque(ctx));
        const int fields[] = {0, 3, 5, 4};
        const char *names[] = {"background", "circle", "line", "rect"};
        const int n = fields[shape];
        double values[5], opacity = 1;
        char rgb[7];
        if (!s.drawing || (argc != n + 1 && (n == 0 || argc != n + 2)) ||
            !color(ctx, args[n], rgb))
            return JS_ThrowTypeError(ctx, "%s requires #RRGGBB and valid arguments inside frame()", names[shape]);
        if (shape == Background) {
            s.output.replace(sizeof(Prefix) - 1, sizeof(rgb), rgb, sizeof(rgb));
            return JS_UNDEFINED;
        }
        for (int i = 0; i < n; ++i)
            if (!scalar(ctx, args[i], values[i]))
                return JS_ThrowRangeError(ctx, "Invalid drawing coordinate");
        if (values[n - 1] < 0 || (shape == Rect && values[2] < 0) ||
            (argc == n + 2 && (!scalar(ctx, args[n + 1], opacity) || opacity < 0 || opacity > 1)))
            return JS_ThrowRangeError(ctx, "Invalid size or opacity");

        // Construct the wire format ourselves. No scene-controlled toJSON,
        // accessors or inherited properties can influence this buffer.
        char buffer[256];
        char *p = buffer;
        if (s.count) *p++ = ',';
        *p++ = '[';
        *p++ = '"';
        const auto len = std::strlen(names[shape]);
        std::memcpy(p, names[shape], len);
        p += len;
        *p++ = '"';
        for (int i = 0; i < n; ++i) {
            *p++ = ',';
            p = std::to_chars(p, buffer + sizeof(buffer), values[i], std::chars_format::general, 10).ptr;
        }
        *p++ = ',';
        *p++ = '"';
        std::memcpy(p, rgb, 7);
        p += 7;
        *p++ = '"';
        *p++ = ',';
        p = std::to_chars(p, buffer + sizeof(buffer), opacity, std::chars_format::general, 10).ptr;
        *p++ = ']';
        const auto size = static_cast<size_t>(p - buffer);
        if (++s.count > MaxCommands || s.output.size() + size + 2 > MaxBytes) {
            s.fail("Drawing budget exceeded");
            return JS_ThrowRangeError(ctx, "%s", s.error);
        }
        s.output.append(buffer, size);
        return JS_UNDEFINED;
    }

    bool evaluate(const char *source, const char *file) {
        JSValue result = JS_Eval(ctx, source, std::strlen(source), file, EvalFlags);
        if (JS_IsException(result)) {
            exception();
            return false;
        }
        JS_FreeValue(ctx, result);
        if (JS_IsJobPending(runtime)) fail("Scene must be synchronous");
        return !expired();
    }

    void initialize(const char *source, const char *json, unsigned int initialSeed) {
        if (!source || std::strlen(source) > MaxBytes || std::strlen(json) > 65536)
            return fail("Missing scene or input size limit exceeded");
        seed = initialSeed;
        randomState = seed ? seed : 0x6d2b79f5U;
        output.reserve(MaxBytes);
        runtime = JS_NewRuntime();
        if (!runtime) return fail("Unable to allocate JS runtime");
        JS_SetMemoryLimit(runtime, 32 * 1024 * 1024);
        JS_SetMaxStackSize(runtime, 192 * 1024);
        JS_SetCanBlock(runtime, false);
        deadline = Clock::now() + std::chrono::milliseconds(150);
        JS_SetInterruptHandler(runtime, interrupt, this);
        JSDynamicCodeHooks hooks{};
        hooks.ensure_can_compile = [](JSContext *ctx, const JSCompileInfo *, void *) {
            JS_ThrowTypeError(ctx, "Dynamic code is disabled");
            return -1;
        };
        JS_SetDynamicCodeHooks(runtime, &hooks, nullptr);
        ctx = JS_NewContext(runtime);
        if (!ctx) return fail("Unable to allocate JS context");
        JS_SetContextOpaque(ctx, this);
        params = JS_ParseJSON(ctx, json, std::strlen(json), "parameters.json");
        if (JS_IsException(params)) return exception();
        if (!JS_IsObject(params) || JS_IsArray(params)) return fail("Expected a JSON parameter object");

        JSValue global = JS_GetGlobalObject(ctx);
        auto bind = [&](const char *name, int argc, int shape) {
            return put(ctx, global, name, JS_NewCFunctionMagic(ctx, draw, name, argc,
                                                               JS_CFUNC_generic_magic, shape));
        };
        JSValue math = JS_GetPropertyStr(ctx, global, "Math");
        const bool ok = put(ctx, math, "random", JS_NewCFunction(ctx, random, "random", 0)) &&
                        bind("background", 1, Background) && bind("circle", 5, Circle) &&
                        bind("line", 7, Line) && bind("rect", 6, Rect) && installPhysics(global);
        JS_FreeValue(ctx, math);
        JS_FreeValue(ctx, global);
        if (!ok) return exception();
        if (!evaluate("delete globalThis.Date; delete globalThis.performance;"
                      "delete globalThis.SharedArrayBuffer; delete globalThis.Atomics;",
                      "runtime.js") || !evaluate(source, "scene.js")) return;
        frame = JS_Eval(ctx, "frame", 5, "scene.js", EvalFlags);
        if (JS_IsException(frame)) return exception();
        if (!JS_IsFunction(ctx, frame)) fail("Define function frame(state) in scene.js");
    }

    const char *render(double t, double w, double h, double x, double y, bool active) {
        if (error[0]) return nullptr;
        JS_UpdateStackTop(runtime);
        deadline = Clock::now() + std::chrono::milliseconds(50);
        if (!std::isfinite(t) || t < 0 || t < previous || !(w > 0 && w <= 1e6 && h > 0 && h <= 1e6) ||
            (active && !(std::abs(x) <= 1e6 && std::abs(y) <= 1e6))) {
            fail("Invalid time, viewport or cursor");
            return nullptr;
        }
        if (!active) x = y = 0;
        const double dt = previous < 0 || t - previous > 0.25 ? 0 : t - previous;
        previous = t;
        elapsed = dt;
        viewport = {w, h, {x, y}, active};
        stepped = false;
        count = 0;
        output.assign(Prefix);
        output.append(R"(#000000","commands":[)");
        JSValue state = JS_NewObjectProto(ctx, JS_NULL);
        JSValue cursor = JS_NewObjectProto(ctx, JS_NULL);
        bool ok = !JS_IsException(state) && !JS_IsException(cursor) &&
                  put(ctx, cursor, "x", JS_NewFloat64(ctx, x)) &&
                  put(ctx, cursor, "y", JS_NewFloat64(ctx, y)) &&
                  put(ctx, cursor, "active", JS_NewBool(ctx, active)) &&
                  put(ctx, state, "cursor", JS_DupValue(ctx, cursor)) &&
                  put(ctx, state, "seed", JS_NewUint32(ctx, seed)) &&
                  put(ctx, state, "time", JS_NewFloat64(ctx, t)) &&
                  put(ctx, state, "dt", JS_NewFloat64(ctx, dt)) &&
                  put(ctx, state, "width", JS_NewFloat64(ctx, w)) &&
                  put(ctx, state, "height", JS_NewFloat64(ctx, h)) &&
                  put(ctx, state, "params", JS_DupValue(ctx, params));
        JS_FreeValue(ctx, cursor);
        if (ok) {
            drawing = true;
            JSValue result = JS_Call(ctx, frame, JS_UNDEFINED, 1, &state);
            drawing = false;
            ok = !JS_IsException(result);
            if (ok && (!JS_IsUndefined(result) || JS_IsJobPending(runtime)))
                fail("frame must be synchronous and return undefined");
            JS_FreeValue(ctx, result);
        }
        JS_FreeValue(ctx, state);
        if (!ok) exception();
        if (expired()) return nullptr;
        output.append("]}");
        return output.c_str();
    }
};

PaneoScene *paneo_scene_create(const char *source, const char *json, unsigned int seed) {
    auto *scene = new (std::nothrow) PaneoScene;
    if (scene) {
        try {
            scene->initialize(source, json ? json : "{}", seed);
        } catch (...) {
            scene->fail("Unable to initialize scene");
        }
    }
    return scene;
}

const char *paneo_scene_frame(PaneoScene *scene, double t, double w, double h,
                               double x, double y, int active) {
    if (!scene) return nullptr;
    try {
        return scene->render(t, w, h, x, y, active != 0);
    } catch (...) {
        scene->fail("Unable to render frame");
        return nullptr;
    }
}

const char *paneo_scene_error(const PaneoScene *scene) {
    return scene ? scene->error : "No scene";
}

void paneo_scene_destroy(PaneoScene *scene) {
    delete scene;
}
