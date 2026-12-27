#pragma once

#include <array>
#include <cstddef>

namespace paneo {

struct Vec {
    double x = 0, y = 0;
    Vec operator+(Vec b) const { return {x + b.x, y + b.y}; }
    Vec operator-(Vec b) const { return {x - b.x, y - b.y}; }
    Vec operator*(double k) const { return {x * k, y * k}; }
    double dot(Vec b) const { return x * b.x + y * b.y; }
    double squared() const { return dot(*this); }
};

struct Body {
    Vec position, velocity;
    double mass = 1, radius = 1;
    bool fixed = false;
    double lifetime = 0; // 0 = permanent, negative = expired
    double spin = 0;
    double invMass() const { return fixed ? 0 : 1 / mass; }
    bool alive() const { return lifetime >= 0; }
};

struct Spring {
    int a, b;
    double rest, stiffness, damping;
};

struct PhysicsOptions {
    double gravity = 0, softening = 1, theta = 0;
    double drag = 0, restitution = 1, friction = 0;
    bool walls = false, collisions = false;
    double cursorStrength = 0, cursorRadius = 100;
    Vec acceleration;
};

struct Viewport {
    double width, height;
    Vec cursor;
    bool active;
};

// One bounded world per playback group. No allocations during integration.
class World {
public:
    static constexpr int MaxBodies = 1024;
    static constexpr int MaxSprings = 2048;
    static constexpr double Step = 1.0 / 120;
    PhysicsOptions options;

    void clear();
    int add(Body body);
    bool link(Spring spring);
    const Body *read(int id) const;
    bool advance(double dt, Viewport viewport);
    const char *error() const { return fault; }
    // Test/diagnostic access to instantaneous accelerations before a kick.
    bool evaluateGravity();
    Vec acceleration(int id) const { return forces[id]; }

private:
    struct Node {
        Vec center, centroid;
        double half, mass;
        int begin, end, children[4];
    };
    struct Contact {
        int a, b; // -1 for a wall
        Vec normal;
        double time;
    };
    std::array<Body, MaxBodies> bodies{};
    std::array<Vec, MaxBodies> forces{};
    std::array<Spring, MaxSprings> springs{};
    std::array<double, MaxBodies> springLoad{};
    std::array<Node, 4 * MaxBodies> nodes{};
    std::array<int, MaxBodies> order{}, scratch{};
    int count = 0, links = 0, treeSize = 0;
    double pending = 0, maxLoad = 0;
    int work = 0;
    Viewport view{};
    const char *fault = nullptr;
    bool fail(const char *message) { fault = message; return false; }
    int build(int begin, int end, Vec center, double half, int depth);
    Vec sample(int body, int node);
    bool gravity();
    bool kick(double dt);
    void dissipate(double dt, bool reverse);
    void correctContacts();
    bool drift(double dt);
    void impulse(Contact hit);
    void move(double dt);
};
} // namespace paneo
