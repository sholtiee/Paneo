// Included inside PaneoScene; only this file maps script values to World.
paneo::World world;
paneo::Viewport viewport{};
double elapsed = 0;
bool stepped = false;

enum Method { Configure, Add, Link, Read, Advance, Clear };
static JSValue simulate(JSContext *ctx, JSValueConst, int argc, JSValueConst *args, int method) {
    auto &s = *static_cast<PaneoScene *>(JS_GetContextOpaque(ctx));
    auto &world = s.world;
    constexpr int arities[] = {12, 8, 5, 1, 0, 0};
    const bool mayMutate = s.phase == Frame || s.phase == Init || s.phase == Resize ||
                           s.phase == Settings || s.phase == Update;
    if (argc != arities[method] || (!mayMutate && !(s.phase == Render && method == Read)))
        return JS_ThrowTypeError(ctx, "Invalid physics call; render can only read the world");
    if (method == Advance && s.phase != Frame && s.phase != Update)
        return JS_ThrowTypeError(ctx, "Only frame or update can advance physics");
    double v[12] = {};
    for (int i = 0; i < argc; ++i) {
        const bool boolean = (method == Configure && (i == 6 || i == 7)) || (method == Add && i == 6);
        if (boolean && JS_IsBool(args[i])) v[i] = JS_ToBool(ctx, args[i]);
        else if (boolean || !scalar(ctx, args[i], v[i]))
            return JS_ThrowTypeError(ctx, "Invalid physics argument %d", i + 1);
    }
    switch (method) {
    case Configure:
        if (v[0] < 0 || v[1] < 0.001 || v[2] < 0 || v[2] > 1 || v[3] < 0 ||
            v[4] < 0 || v[4] > 1 || v[5] < 0 || v[9] < 0.001)
            return JS_ThrowRangeError(ctx, "Invalid physics options");
        world.options = {v[0], v[1], v[2], v[3], v[4], v[5], v[6] != 0, v[7] != 0,
                         v[8], v[9], {v[10], v[11]}};
        break;
    case Add: {
        const auto id = world.add({{v[0], v[1]}, {v[2], v[3]}, v[4], v[5], v[6] != 0, v[7]});
        if (id < 0) return JS_ThrowRangeError(ctx, "Invalid body or body limit exceeded");
        return JS_NewInt32(ctx, id);
    }
    case Link:
        if (v[0] != int(v[0]) || v[1] != int(v[1]) ||
            !world.link({int(v[0]), int(v[1]), v[2], v[3], v[4]}))
            return JS_ThrowRangeError(ctx, "Invalid spring or spring limit exceeded");
        break;
    case Read: {
        const auto *body = v[0] == int(v[0]) ? world.read(int(v[0])) : nullptr;
        if (!body) return JS_NULL;
        JSValue state = JS_NewObjectProto(ctx, JS_NULL);
        if (JS_IsException(state)) return JS_EXCEPTION;
        auto number = [&](const char *name, double x) { return put(ctx, state, name, JS_NewFloat64(ctx, x)); };
        if (number("x", body->position.x) && number("y", body->position.y) &&
            number("vx", body->velocity.x) && number("vy", body->velocity.y) &&
            number("radius", body->radius) && number("mass", body->mass) &&
            number("spin", body->spin) && number("life", body->lifetime)) return state;
        JS_FreeValue(ctx, state);
        return JS_EXCEPTION;
    }
    case Advance:
        if (s.stepped) return JS_ThrowTypeError(ctx, "Call physics.advance once per frame or update");
        s.stepped = true;
        if (!world.advance(s.elapsed, s.viewport)) {
            s.fail(world.error());
            return JS_ThrowRangeError(ctx, "%s", s.error);
        }
        break;
    case Clear:
        world.clear();
        break;
    }
    return JS_UNDEFINED;
}

bool installPhysics(JSValueConst global) {
    JSValue api = JS_NewObjectProto(ctx, JS_NULL);
    if (JS_IsException(api)) return false;
    const char *names[] = {"configure", "add", "spring", "read", "advance", "clear"};
    for (int i = Configure; i <= Clear; ++i) {
        if (!put(ctx, api, names[i], JS_NewCFunctionMagic(ctx, simulate, names[i], 0,
                                                         JS_CFUNC_generic_magic, i))) {
            JS_FreeValue(ctx, api);
            return false;
        }
    }
    if (!put(ctx, global, "physics", api)) return false;
    return evaluate(R"JS(
        ((native) => {
            globalThis.physics = Object.freeze({
                configure({gravity=0, softening=1, theta=0, drag=0,
                           restitution=1, friction=0, walls=false, collisions=false,
                           cursorStrength=0, cursorRadius=100, ax=0, ay=0} = {}) {
                    native.configure(gravity,softening,theta,drag,restitution,friction,
                                     walls,collisions,cursorStrength,cursorRadius,ax,ay);
                },
                add(x,y,vx=0,vy=0,mass=1,radius=1,fixed=false,life=0) {
                    return native.add(x,y,vx,vy,mass,radius,fixed,life);
                },
                spring(a,b,length,stiffness,damping=0) {
                    native.spring(a,b,length,stiffness,damping);
                },
                read: native.read, advance: native.advance, clear: native.clear
            });
        })(physics);
    )JS", "physics.js");
}
