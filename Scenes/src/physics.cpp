#include "physics.hpp"

#include <algorithm>
#include <cmath>

namespace paneo {
namespace {
constexpr int MaxWork = 6000000;
constexpr double Epsilon = 1e-10;
bool bounded(double x, double limit = 1e6) {
    return std::abs(x) <= limit;
}
bool bounded(Vec v) { return bounded(v.x) && bounded(v.y); }
Vec unit(Vec v) {
    const double d = std::sqrt(v.squared());
    return d > Epsilon ? v * (1 / d) : Vec{1, 0};
}
Vec field(Vec delta, double strength, double softening) {
    const double d2 = delta.squared() + softening * softening;
    return delta * (strength / (d2 * std::sqrt(d2)));
}
}

void World::clear() {
    count = links = 0;
    maxLoad = pending = 0;
    options = {};
    fault = nullptr;
}

int World::add(Body body) {
    if (!bounded(body.position) || !bounded(body.velocity) ||
        !(body.radius >= 0.001 && body.radius <= 1e6) ||
        !(body.mass >= 0.0001 && body.mass <= 1e6) ||
        !(body.lifetime >= 0 && body.lifetime <= 1e6) ||
        (body.fixed && (body.velocity.squared() || body.lifetime))) return -1;
    int id = 0;
    while (id < count && bodies[id].alive()) ++id;
    if (id == MaxBodies) return -1;
    if (id == count) ++count;
    bodies[id] = body;
    springLoad[id] = 0;
    return id;
}

const Body *World::read(int id) const {
    return id >= 0 && id < count && bodies[id].alive() ? &bodies[id] : nullptr;
}

bool World::link(Spring s) {
    if (links == MaxSprings || !read(s.a) || !read(s.b) || s.a == s.b ||
        bodies[s.a].lifetime || bodies[s.b].lifetime ||
        !(s.rest >= 0 && s.rest <= 1e6 && s.stiffness > 0 && s.stiffness <= 1e6 &&
          s.damping >= 0 && s.damping <= 1e6)) return false;
    springs[links++] = s;
    for (int id : {s.a, s.b}) {
        springLoad[id] += s.stiffness * bodies[id].invMass();
        maxLoad = std::max(maxLoad, springLoad[id]);
    }
    return true;
}

int World::build(int begin, int end, Vec center, double half, int depth) {
    const int id = treeSize++;
    auto &node = nodes[id];
    node = {center, {}, half, 0, begin, end, {-1, -1, -1, -1}};
    int group[4]{};
    auto quadrant = [&](int body) {
        const auto p = bodies[body].position;
        return (p.x >= center.x) + 2 * (p.y >= center.y);
    };
    for (int i = begin; i < end; ++i) {
        const Body &body = bodies[order[i]];
        node.mass += body.mass;
        node.centroid = node.centroid + body.position * body.mass;
        ++group[quadrant(order[i])];
    }
    node.centroid = node.centroid * (1 / node.mass);
    // Duplicate and almost coincident centers terminate as exact leaf buckets.
    if (end - begin <= 4 || depth == 24 || half < 1e-8 ||
        treeSize + 4 * (depth + 1) >= static_cast<int>(nodes.size())) return id;
    int offsets[] = {begin, begin + group[0], begin + group[0] + group[1], end - group[3]};
    for (int i = begin; i < end; ++i)
        scratch[offsets[quadrant(order[i])]++] = order[i];
    std::copy(scratch.begin() + begin, scratch.begin() + end, order.begin() + begin);
    node.end = 0; // internal node
    for (int i = 0; i < 4; ++i) {
        if (!group[i]) continue;
        const Vec shift{(i & 1) ? half / 2 : -half / 2, (i & 2) ? half / 2 : -half / 2};
        node.children[i] = build(offsets[i] - group[i], offsets[i], center + shift, half / 2, depth + 1);
    }
    return id;
}

Vec World::sample(int id, int cell) {
    const auto &node = nodes[cell];
    const auto p = bodies[id].position;
    const Vec r = node.centroid - p, offset = p - node.center;
    ++work;
    const bool outside = std::max(std::abs(offset.x), std::abs(offset.y)) > node.half;
    if (outside && 4 * node.half * node.half < options.theta * options.theta * r.squared())
        return field(r, options.gravity * node.mass, options.softening);
    Vec result;
    if (node.end) {
        for (int i = node.begin; i < node.end; ++i) {
            if (order[i] == id) continue;
            const auto &b = bodies[order[i]];
            result = result + field(b.position - p, options.gravity * b.mass, options.softening);
            ++work;
        }
    } else {
        for (int child : node.children)
            if (child >= 0) result = result + sample(id, child);
    }
    return result;
}

bool World::evaluateGravity() {
    work = 0;
    return gravity();
}

bool World::gravity() {
    std::fill_n(forces.begin(), count, Vec{});
    if (options.gravity == 0) return true;
    if (!(options.softening >= 0.001 && options.softening <= 1e6 &&
          options.gravity > 0 && options.gravity <= 1e6 &&
          options.theta >= 0 && options.theta <= 1)) return fail("Invalid gravity options");
    if (options.theta == 0) {
        if (count > 256) return fail("Use Barnes-Hut (theta > 0) above 256 gravitating bodies");
        // Pairwise antisymmetry avoids accumulating a spurious net force.
        for (int i = 0; i < count; ++i) {
            if (!bodies[i].alive()) continue;
            for (int j = i + 1; j < count; ++j) {
                if (!bodies[j].alive()) continue;
                const Vec r = bodies[j].position - bodies[i].position;
                const auto f = field(r, options.gravity, options.softening);
                forces[i] = forces[i] + f * bodies[j].mass;
                forces[j] = forces[j] - f * bodies[i].mass;
                ++work;
            }
        }
        return work <= MaxWork || fail("Physics work budget exceeded");
    }
    int alive = 0;
    Vec lo{1e6, 1e6}, hi{-1e6, -1e6};
    for (int i = 0; i < count; ++i) {
        if (!bodies[i].alive()) continue;
        const Vec p = bodies[i].position;
        lo = {std::min(lo.x, p.x), std::min(lo.y, p.y)};
        hi = {std::max(hi.x, p.x), std::max(hi.y, p.y)};
        order[alive++] = i;
    }
    if (!alive) return true;
    treeSize = 0;
    build(0, alive, (lo + hi) * 0.5, 0.5 * std::max(hi.x - lo.x, hi.y - lo.y) + 1e-8, 0);
    for (int i = 0; i < count; ++i) {
        if (bodies[i].alive()) forces[i] = sample(i, 0);
        if (work > MaxWork) return fail("Physics work budget exceeded");
    }
    return true;
}

bool World::kick(double dt) {
    if (!gravity()) return false;
    for (int i = 0; i < links; ++i) {
        const auto &s = springs[i];
        const Body &a = bodies[s.a], &b = bodies[s.b];
        const Vec delta = b.position - a.position;
        const auto distance = std::sqrt(delta.squared());
        const Vec force = unit(delta) * (s.stiffness * (distance - s.rest));
        forces[s.a] = forces[s.a] + force * a.invMass();
        forces[s.b] = forces[s.b] - force * b.invMass();
    }
    for (int i = 0; i < count; ++i) {
        auto &b = bodies[i];
        if (!b.alive() || b.fixed) continue;
        auto a = forces[i] + options.acceleration;
        if (view.active && options.cursorStrength)
            a = a + field(view.cursor - b.position, options.cursorStrength, options.cursorRadius);
        b.velocity = b.velocity + a * dt;
        if (!bounded(b.velocity)) return fail("Velocity outside world limits");
    }
    return true;
}

void World::dissipate(double dt, bool reverse) {
    if (options.drag > 0) {
        const double factor = std::exp(-options.drag * dt);
        for (int i = 0; i < count; ++i) bodies[i].velocity = bodies[i].velocity * factor;
    }
    // Exact exponential decay of the relative velocity along each dashpot.
    for (int i = 0; i < links; ++i) {
        const auto &s = springs[reverse ? links - 1 - i : i];
        if (!s.damping) continue;
        auto &a = bodies[s.a], &b = bodies[s.b];
        const double inv = a.invMass() + b.invMass();
        if (!inv) continue;
        const Vec n = unit(b.position - a.position);
        const double j = (b.velocity - a.velocity).dot(n) * (-std::expm1(-s.damping * dt * inv)) / inv;
        a.velocity = a.velocity + n * (j * a.invMass());
        b.velocity = b.velocity - n * (j * b.invMass());
    }
}

void World::correctContacts() {
    for (int i = 0; i < count; ++i) {
        Body &a = bodies[i];
        if (!a.alive()) continue;
        if (options.collisions) {
            for (int j = i + 1; j < count; ++j) {
                Body &b = bodies[j];
                if (!b.alive()) continue;
                Vec d = a.position - b.position;
                const double r = a.radius + b.radius;
                const double inv = a.invMass() + b.invMass();
                if (inv == 0 || d.squared() >= r * r) continue;
                const Vec shift = unit(d) * ((r - std::sqrt(d.squared())) / inv);
                a.position = a.position + shift * a.invMass();
                b.position = b.position - shift * b.invMass();
            }
        }
        if (options.walls && !a.fixed) {
            a.position.x = std::clamp(a.position.x, a.radius, view.width - a.radius);
            a.position.y = std::clamp(a.position.y, a.radius, view.height - a.radius);
        }
    }
}

void World::move(double dt) {
    for (int i = 0; i < count; ++i) {
        auto &b = bodies[i];
        if (!b.fixed && b.alive()) b.position = b.position + b.velocity * dt;
    }
}

void World::impulse(Contact hit) {
    auto &a = bodies[hit.a];
    Body wall;
    wall.fixed = true;
    Body &b = hit.b >= 0 ? bodies[hit.b] : wall;
    const Vec n = hit.normal, tangent{-n.y, n.x}, relative = a.velocity - b.velocity;
    const double inv = a.invMass() + b.invMass();
    const double normal = -(1 + options.restitution) * relative.dot(n) / inv;
    if (normal <= 0) return;
    const double slip = relative.dot(tangent) - a.spin * a.radius - b.spin * b.radius;
    const double friction = options.friction * normal;
    // Solid disks have I = m r² / 2. Tangential contact includes both spins.
    const double along = std::clamp(-slip / (3 * inv), -friction, friction);
    const Vec j = n * normal + tangent * along;
    a.velocity = a.velocity + j * a.invMass();
    b.velocity = b.velocity - j * b.invMass();
    a.spin -= 2 * along * a.invMass() / a.radius;
    b.spin -= 2 * along * b.invMass() / b.radius;
}

bool World::drift(double dt) {
    if (!options.walls && !options.collisions) {
        move(dt);
        return true;
    }
    correctContacts();
    for (int event = 0; dt > Epsilon; ++event) {
        if (event >= 128 || work > MaxWork) return fail("Contact solver budget exceeded");
        Contact hit{-1, -1, {}, dt};
        for (int i = 0; i < count; ++i) {
            const Body &a = bodies[i];
            if (!a.alive()) continue;
            if (options.walls && !a.fixed) {
                auto wall = [&](double distance, double v, Vec normal) {
                    if (v >= -Epsilon) return;
                    const double time = std::max(0.0, -distance / v);
                    if (time <= hit.time) hit = {i, -1, normal, time};
                };
                wall(a.position.x - a.radius, a.velocity.x, {1, 0});
                wall(a.position.y - a.radius, a.velocity.y, {0, 1});
                wall(view.width - a.radius - a.position.x, -a.velocity.x, {-1, 0});
                wall(view.height - a.radius - a.position.y, -a.velocity.y, {0, -1});
            }
            if (!options.collisions) continue;
            for (int j = i + 1; j < count; ++j) {
                const auto &b = bodies[j];
                if (!b.alive() || (a.fixed && b.fixed)) continue;
                ++work;
                const Vec p = a.position - b.position, v = a.velocity - b.velocity;
                const double approach = -p.dot(v);
                if (approach <= Epsilon) continue;
                const double r = a.radius + b.radius;
                const double gap = std::max(0.0, p.squared() - r * r);
                const double disc = approach * approach - v.squared() * gap;
                if (disc <= 0) continue;
                // Smaller root of |p + tv|² = r², stable at near-contact.
                const double time = gap / (approach + std::sqrt(disc));
                if (time > hit.time) continue;
                const auto normal = unit(p + v * time);
                if (v.dot(normal) < -Epsilon) hit = {i, j, normal, time};
            }
        }
        move(hit.time);
        if (hit.a < 0) break;
        dt -= hit.time;
        impulse(hit);
    }
    return true;
}

bool World::advance(double dt, Viewport viewport) {
    if (fault) return false;
    if (!(dt >= 0 && dt <= 0.25 && viewport.width > 0 && viewport.height > 0 &&
          options.drag >= 0 && options.friction >= 0 && options.restitution >= 0 &&
          options.restitution <= 1 && options.cursorRadius >= 0.001))
        return fail("Invalid physics options");
    if (options.collisions && count > 128) return fail("Disk collisions limited to 128 bodies");
    if (options.walls)
        for (int i = 0; i < count; ++i)
            if (bodies[i].alive() && 2 * bodies[i].radius >= std::min(viewport.width, viewport.height))
                return fail("Disk must fit within the viewport");
    view = viewport;
    work = 0;
    // Gershgorin bound on the mass-normalized spring matrix. Refuse
    // configurations that would require an unbounded number of substeps.
    const auto substeps = std::max(1, int(std::ceil(Step * std::sqrt(2 * maxLoad) / 0.25)));
    if (substeps > 8) return fail("Spring too stiff for this mass and time step");
    const double h = Step / substeps;
    pending += dt;
    while (pending + 1e-12 >= Step) {
        pending = std::max(0.0, pending - Step);
        for (int part = 0; part < substeps; ++part) {
            dissipate(h / 2, false);
            if (!kick(h / 2) || !drift(h)) return false;
            for (int i = 0; i < count; ++i)
                if (!bounded(bodies[i].position)) return fail("Body outside world limits");
            if (!kick(h / 2)) return false;
            dissipate(h / 2, true);
        }
        for (int i = 0; i < count; ++i) {
            auto &life = bodies[i].lifetime;
            if (life > 0) life = life <= Step + 1e-12 ? -1 : life - Step;
        }
    }
    return true;
}
} // namespace paneo
