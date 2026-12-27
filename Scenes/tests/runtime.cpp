#include "paneo_scene.h"

#include <cstdlib>
#include <cstring>
#include <iostream>
#include <limits>
#include <memory>
#include <string>

namespace {
using Scene = std::unique_ptr<PaneoScene, decltype(&paneo_scene_destroy)>;
Scene make(const char *source, const char *json = nullptr) {
    return Scene(paneo_scene_create(source, json, 42), paneo_scene_destroy);
}
void check(bool ok, const char *message) {
    if (!ok) {
        std::cerr << "runtime test failed: " << message << '\n';
        std::exit(1);
    }
}
const char *render(const Scene &s, double t = 0) {
    return paneo_scene_frame(s.get(), t, 640, 360, 12, 34, 1);
}
void reject(const char *source, const char *json = nullptr) {
    auto s = make(source, json);
    check(!render(s) && *paneo_scene_error(s.get()), source);
    check(!render(s, 1), "failed scene must stay stopped");
}
}

int main() {
    auto scene = make(R"(
        function frame({time, dt, params, width, height, cursor, seed}) {
            if (seed !== 42 || !cursor.active || !params.enabled) throw Error("bad inputs");
            background(params.color);
            circle(cursor.x, cursor.y, params.radius, '#FFFFFF');
            rect(0, 0, width, height, '#123456', 0.75);
            line(time, dt, 3, 4, 5, '#aBcDeF', 0.25);
        })", R"({"color":"#010203","enabled":true,"radius":2.5})");
    const char *first = render(scene);
    check(first, paneo_scene_error(scene.get()));
    check(std::strcmp(first, R"({"background":"#010203","commands":[["circle",12,34,2.5,"#FFFFFF",1],["rect",0,0,640,360,"#123456",0.75],["line",0,0,3,4,5,"#aBcDeF",0.25]]})") == 0, first);
    check(std::strstr(render(scene, 0.1), "0.1,0.1,3,4") != nullptr, "frame delta");
    check(std::strstr(render(scene, 3), "3,0,3,4") != nullptr, "pause handling");
    check(!render(scene, 2), "backwards time");
    auto a = make("function frame(){ circle(Math.random(),0,1,'#FFFFFF'); }");
    auto b = make("function frame(){ circle(Math.random(),0,1,'#FFFFFF'); }");
    check(std::strcmp(render(a), render(b)) == 0, "seeded random");
    check(!render(a, std::numeric_limits<double>::quiet_NaN()), "nonfinite time");
    auto safe = make(R"(
        function frame() {
            for (const k of ['Date','performance','Atomics','SharedArrayBuffer',
                             'std','os','require','fetch','process','XMLHttpRequest'])
                if (typeof globalThis[k] !== 'undefined') throw Error(k);
            JSON.stringify = () => 'bogus';
            Object.prototype.toJSON = () => 'bogus';
        })");
    check(render(safe) && std::strcmp(render(safe), R"({"background":"#000000","commands":[]})") == 0,
          "no system APIs or script-controlled JSON serialization");
    reject("function frame(){eval('1')}");
    reject("function frame(){Function('return 1')()}");
    reject("function frame(){for(;;){}}");
    reject("while(true){}");
    reject("async function frame(){}");
    reject("function frame(){ throw new Error('test'); }");
    reject("function frame(){return frame()}");
    reject("function frame(){ new ArrayBuffer(64 * 1024 * 1024); }");
    reject("function frame(){}", "[]");
    reject("function frame(){}", "{");
    reject("function frame(){circle(1,1,1,'#000000\\\\');}");
    reject("function frame(){circle(1,NaN,1,'#FFFFFF')}");
    reject("function frame(){circle(1,1,-1,'#FFFFFF')}");
    reject("function frame(){rect(0,0,1,1,'#FFFFFF',1.1)}");
    reject("function frame(){for(let i=0;i<4097;i++) circle(0,0,1,'#abcdef')}");
    reject("function frame(){");
    reject("const n = 0;");
    reject(nullptr);
    std::cout << "Scene runtime OK\n";
}
