#include "physics.hpp"
#include "paneo_scene.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <memory>
#include <random>

using namespace paneo;
namespace {
constexpr double Pi = 3.14159265358979323846;
constexpr Viewport view{1920, 1080, {60, 10}, false};
void check(bool good, const char *why) {
    if (!good) {
        std::cerr << "Physics test failed: " << why << '\n';
        std::exit(1);
    }
}
void tick(World &world, double dt = World::Step, Viewport display = view) {
    if (!world.advance(dt, display)) check(false, world.error());
}

void orbit() {
    World world;
    constexpr double radius = 30, eps = 0.1, mass = 10;
    constexpr int steps = 600;
    const auto omega = 2 * Pi / (World::Step * steps);
    const auto g = omega * omega * std::pow(4 * radius * radius + eps * eps, 1.5) / (2 * mass);
    world.options.gravity = g;
    world.options.softening = eps;
    world.add({{-radius, 0}, {0, -omega * radius}, mass});
    world.add({{radius, 0}, {0, omega * radius}, mass});
    auto &a = *world.read(0), &b = *world.read(1);
    auto energy = [&] {
        return mass * (a.velocity.squared() + b.velocity.squared()) / 2 -
               g * mass * mass / std::sqrt((a.position - b.position).squared() + eps * eps);
    };
    const auto initial = energy();
    double drift = 0;
    for (int i = 0; i < steps * 100; ++i) {
        tick(world);
        drift = std::max(drift, std::abs((energy() - initial) / initial));
        check((a.velocity + b.velocity).squared() < 1e-18, "pair momentum");
    }
    std::cout << "100 orbits, maximum relative energy drift " << drift << '\n';
    check(drift <= 0.0001, "energy drift");
}

void spring() {
    World world;
    world.add({{0, 0}, {}, 1, 1, true});
    world.add({{110, 0}, {}, 2});
    check(world.link({0, 1, 100, 50, 0}), "spring creation");
    const auto &moving = *world.read(1);
    double first = -1, period = 0;
    for (int i = 0; i < 400; ++i) {
        double before = moving.position.x - 100;
        tick(world);
        double after = moving.position.x - 100;
        if (before > 0 && after <= 0) {
            double t = (i + before / (before - after)) * World::Step;
            if (first < 0) first = t;
            else { period = t - first; break; }
        }
    }
    const auto error = std::abs(period / (2 * Pi * std::sqrt(2.0 / 50)) - 1);
    std::cout << "Spring relative period error " << error << '\n';
    check(error < 0.005, "analytic spring period");
    check(world.read(0)->position.squared() == 0, "locked anchor");
    check(world.link({0, 1, 100, 1e6, 0}), "stiff spring input");
    check(!world.advance(World::Step, view), "refuse unstable spring");
}

void barnesHut(bool clustered) {
    World world;
    world.options.gravity = 10;
    world.options.softening = 5;
    world.options.theta = 0.25;
    std::mt19937 rng(481);
    auto u = [&] { return double(rng()) / rng.max(); };
    for (int i = 0; i < World::MaxBodies; ++i) {
        Vec p{u() * 900, u() * 900};
        if (clustered) p = p * 0.12 + Vec{400.0 * (i % 3), 400.0 * (i % 2)};
        if (i < 10) p = {240, 240}; // coincident points
        check(world.add({p, {}, 1 + 8 * u()}) == i, "tree body creation");
    }
    check(world.evaluateGravity(), "tree traversal");
    double total = 0, diff = 0;
    for (int i = 0; i < World::MaxBodies; ++i) {
        Vec direct;
        for (int j = 0; j < World::MaxBodies; ++j) {
            const Vec r = world.read(j)->position - world.read(i)->position;
            direct = direct + r * (10 * world.read(j)->mass / std::pow(r.squared() + 25, 1.5));
        }
        total += direct.squared();
        diff += (direct - world.acceleration(i)).squared();
    }
    const auto nrmse = std::sqrt(diff / total);
    std::cout << "Barnes-Hut " << (clustered ? "clustered" : "uniform") << " NRMSE " << nrmse << '\n';
    check(nrmse < 0.01, "Barnes-Hut reference");
}

void contacts() {
    World world;
    world.options.collisions = true;
    world.add({{0, 0}, {18000, 0}, 1, 1});
    world.add({{100, 0}, {}, 3, 1});
    tick(world);
    check(std::abs(world.read(0)->velocity.x + 9000) < 1e-6 &&
          std::abs(world.read(1)->velocity.x - 9000) < 1e-6, "continuous unequal-mass impact");
    check(world.read(0)->position.x < world.read(1)->position.x, "no tunnelling");
    world.clear();
    world.options.walls = true;
    world.options.restitution = 0.5;
    world.options.friction = 0.4;
    world.add({{1.1, 20}, {-240, 30}});
    tick(world);
    const auto &a = *world.read(0);
    check(a.position.x > 1 && std::abs(a.velocity.x - 120) < 1e-6 &&
          std::abs(a.velocity.y - 20) < 1e-6 && std::abs(a.spin - 20) < 1e-6, "friction and spin");
}

Vec atRate(int fps) {
    World world;
    world.options.cursorStrength = 5000;
    world.options.cursorRadius = 20;
    world.options.drag = 0.3;
    auto input = view;
    input.active = true;
    world.add({{10, 10}, {}});
    for (int frame = 0; frame < 5 * fps; ++frame) tick(world, 1.0 / fps, input);
    return world.read(0)->position;
}

void frameRateAndParticles() {
    Vec reference = atRate(120);
    check(reference.x > 10 && reference.y == 10, "cursor field");
    for (int fps : {30, 60, 144})
        check((atRate(fps) - reference).squared() < 1e-18, "frame-rate independence");
    World world;
    world.add({{0, 0}, {1, 0}, 1, 1, false, 0.1});
    tick(world, 0.05);
    check(world.read(0) && std::abs(world.read(0)->position.x - 0.05) < 1e-12, "particle drift");
    tick(world, 0.05);
    check(!world.read(0) && world.add({}) == 0, "expired particle reuse");
}

void script() {
    auto *s = paneo_scene_create(R"(
        function frame({time}) {
            if (!time) {
                physics.configure({walls: true, drag: 0});
                physics.add(10,10,120,0);
            }
            physics.advance();
            const p = physics.read(0);
            circle(p.x,p.y,p.radius,'#eeddcc');
        })", nullptr, 3);
    check(paneo_scene_frame(s, 0, 640, 480, 0, 0, 0), paneo_scene_error(s));
    const auto frame = paneo_scene_frame(s, 1.0 / 60, 640, 480, 0, 0, 0);
    check(frame && std::strstr(frame, R"("circle",12,10,1)"), "script integration");
    paneo_scene_destroy(s);
}
} // namespace

int main() {
    orbit();
    spring();
    barnesHut(false);
    barnesHut(true);
    contacts();
    frameRateAndParticles();
    script();
}
