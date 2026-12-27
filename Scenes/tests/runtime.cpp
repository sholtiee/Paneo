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

    auto hooks = make(R"(
        let log = '', previous = 0;
        function init(s) { if (s.tick !== 0) throw 'init timing'; log += 'I'; }
        function resize(w,h,state) { if (w !== state.width || h !== 360) throw 'resize'; log += 'R'; }
        function onSettingsChanged(p,state) { if(p !== state.params) throw 'params'; log += p.v; }
        function update(dt,state) {
            if(dt !== 1/120 || state.dt !== dt || state.tick !== ++previous ||
               state.time !== state.tick * dt) throw 'tick';
            log += 'U';
        }
        function render({time, tick}) {
            if (time === 0 && log !== 'IRa') throw log;
            if (time === 1/60 && log !== 'IRaDUU') throw log;
            if (time === 2/60 && log !== 'IRaDUUDRbUU') throw log;
            log += 'D';
            circle(tick,10,1,'#FFFFFF');
        }
        function dispose() { while (true) {} }
    )", R"({"v":"a"})");
    check(render(hooks), paneo_scene_error(hooks.get()));
    check(render(hooks, 1.0 / 60), paneo_scene_error(hooks.get()));
    check(paneo_scene_set_parameters(hooks.get(), R"({"v":"b"})"), "set hook parameters");
    const auto resized = paneo_scene_frame(hooks.get(), 2.0 / 60, 800, 360, 0, 0, 0);
    check(resized && std::strstr(resized, R"("circle",4,10)"), paneo_scene_error(hooks.get()));
    const auto resumed = paneo_scene_frame(hooks.get(), 12, 800, 360, 0, 0, 0);
    check(resumed && std::strstr(resumed, R"("circle",4,10)"), "no replay after a long pause");
    hooks.reset(); // a stuck disposal hook must not hold up the host

    for (int fps : {30, 60, 120, 144}) {
        for (auto manual : {"true", "false"}) {
            std::string source = std::string("const manual=") + manual + R"(;
                function init() { physics.add(1,2,120,0); }
                function update() { if (manual) physics.advance(); }
                function render({tick}) { circle(physics.read(0).x, tick, 1, '#112233'); }
            )";
            auto fixed = make(source.c_str());
            const char *packet = nullptr;
            for (int i = 0; i <= fps; ++i) {
                packet = render(fixed, double(i)/fps);
                check(packet, paneo_scene_error(fixed.get()));
            }
            check(std::strstr(packet, R"("circle",121,120,1)") != nullptr,
                  "one physics step per fixed update, at all render rates");
        }
    }

    auto art = make(R"(
        function render() {
            linearGradient(1, 2, 6, 8, '#000000', '#FFFFFF', false, 3, 0.5);
            pixelImage(10,20,2,[[null,'#FAFAFA','#FAFAFA'],['#005500',null,null]]);
        }
    )");
    const char *picture = render(art);
    check(picture && std::strcmp(picture,
        R"({"background":"#000000","commands":[["rect",1,2,2,8,"#000000",0.5],["rect",3,2,2,8,"#808080",0.5],["rect",5,2,2,8,"#ffffff",0.5],["rect",12,20,4,2,"#FAFAFA",1],["rect",10,22,2,2,"#005500",1]]})") == 0,
        "gradient strips, transparent pixels and run compression");
    check(!paneo_scene_set_parameters(art.get(), "[]") && !render(art), "invalid parameter object");
    reject("function init() { circle(1,1,1,'#123456') } function render(){}");
    reject("function render() { physics.advance() }");
    reject("function render() { linearGradient(0,0,1,1,'#123456','#222222',true,129) }");
    reject("function render() { pixelImage(0,0,1,[Array(65).fill('#222222')]) }");
    reject("function render() { pixelImage(0,0,1,[[null],[]]) }");
    reject("function render() { pixelImage(0,0,1,[['#xyzabc']]) }");
    reject("function render() { for(let i=0;i<33;i++) linearGradient(0,0,4,256,'#123456','#abcdef',true,128) }");
    reject("function render() {} const update = 12;");
    reject("async function render() {}");
    std::cout << "Scene runtime OK\n";
}
