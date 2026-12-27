// Distances in logical pixels; the orbit plane is projected onto the sky.
let bodies = [], stars = [], rings = [];
const tau = 2 * Math.PI;
function setup(w, h, p) {
    const s = Math.min(w / 960, h / 540);
    for (let i = 0; i < 380; ++i)
        stars.push([Math.random() * w, Math.random() * h, Math.random(), Math.random() * tau]);
    const g = p.gravity * s * s;
    const total = 5300 * s;
    physics.configure({ gravity: g, softening: Math.max(0.01, 2 * s) });
    function body(x, y, vx, vy, mass, radius, color) {
        const id = physics.add(x, y, vx, vy, mass, radius);
        bodies.push({ id, radius, color, history: [] });
    }
    const separation = 93 * s;
    const omega = Math.sqrt(g * total / (separation ** 3));
    const a = -omega * 2 - 0.3;
    for (let i = 0; i < 2; ++i) {
        const d = separation * (i === 0 ? -0.37 : 0.63);
        const x = d * Math.cos(a), y = d * Math.sin(a);
        body(x, y, -omega * y, omega * x, total * (i ? 0.37 : 0.63),
             (i ? 12 : 22) * s, i ? p.accent : '#FFBD78');
    }
    const colors = [p.accent, '#FFA183', '#BAA1FF', '#A2D8F7', '#EBD8AA'];
    for (let i = 0; i < p.planets; ++i) {
        const radius = (175 + 270 * i / (p.planets - 1)) * s;
        const angle = 1.1 + i * 2.45;
        const v = Math.sqrt(g * total / radius);
        body(radius * Math.cos(angle), radius * Math.sin(angle),
             -v * Math.sin(angle), v * Math.cos(angle),
             (0.9 + i * 0.35) * s, (3.5 + (i * 3) % 6) * s, colors[i % colors.length]);
        rings.push(radius);
    }
}
function frame({width: w, height: h, time, params: p}) {
    if (!bodies.length) setup(w, h, p);
    physics.advance();
    background('#070C1B');
    const s = Math.min(w / 960, h / 540);
    const project = (x,y) => [w / 2 + 0.978 * x + 0.11 * y, h / 2 - 0.207 * x + 0.51 * y];
    for (let i = 30; i > 0; --i) circle(w / 2, h / 2, i * 18 * s, '#33366E', 0.024);
    for (const [x,y,z,phase] of stars)
        circle(x,y,s * (0.35 + z * z), '#BBD9FF', 0.45 + 0.34 * Math.sin(phase + time));
    if (p.trails) {
        for (const r of rings) {
            let from = project(r,0);
            for (let i = 1; i <= 160; ++i) {
                const a = i / 160 * tau;
                const to = project(r * Math.cos(a), r * Math.sin(a));
                line(...from,...to,0.8 * s,'#969ADB',0.32);
                from = to;
            }
        }
    }
    for (let i = 0; i < bodies.length; ++i) {
        const {id,radius:r,color:c,history} = bodies[i];
        const state = physics.read(id);
        const [x,y] = project(state.x,state.y);
        if (p.trails) {
            if (!history.length || time - history[history.length - 1][2] >= 1 / 48)
                history.push([x,y,time]);
            while (history.length > 72 || time - history[0][2] > 1.5) history.shift();
            for (let j = 1; j < history.length; ++j) {
                const [u,v] = history[j - 1], [xx,yy] = history[j];
                line(u,v,xx,yy,1.8 * s,c,0.56 * j / history.length);
            }
        }
        const lights = i < 2 ? 40 : 10;
        for (let j = lights; j > 0; --j)
            circle(x,y,r * (1 + j * 0.135),c,0.01 + 0.08 * (1 - j / lights) ** 3);
        circle(x,y,r,c);
        if (i < 2) {
            for (let j = 16; j > 0; --j)
                circle(x,y,r * j / 16,'#FFF9E5',0.18);
        } else {
            circle(x + r * 0.2,y + r * 0.18,r * 0.85,'#181A39',0.47);
            circle(x - r * 0.34,y - r * 0.36,r * 0.25,'#FFFFFF',0.66);
        }
    }
}
