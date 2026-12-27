let threads = [];
const points = 29, strands = 17;
function mix(a,b,x) {
    let c = '#';
    for (let i = 1; i < 7; i += 2) {
        const u = parseInt(a.slice(i,i+2),16), v = parseInt(b.slice(i,i+2),16);
        c += Math.round((1-x) * u + x * v).toString(16).padStart(2,'0');
    }
    return c;
}
function setup(w,h,p) {
    const pitch = (w * 1.12) / (points - 1);
    for (let j = 0; j < strands; ++j) {
        const k = j / (strands - 1);
        let ids = [];
        for (let i = 0; i < points; ++i) {
            const t = i / (points - 1);
            const pinned = i === 0 || i === points - 1;
            const y = h * (0.25 + 0.39 * k + 0.18 * Math.sin(6.6 * t + k * 2.95)
                                + 0.098 * Math.cos(13 * t - k * 1.7));
            const vy = pinned ? 0 : h * 0.08 * Math.cos(8 * t + k * 4);
            const id = physics.add(i * pitch - w * 0.06,y,0,vy,1,1,pinned);
            if (i) physics.spring(ids[i - 1],id,pitch * 0.91,p.tension,1.4);
            ids.push(id);
        }
        threads.push({ids,color:mix(p.top,p.bottom,k)});
    }
}
function frame({width:w,height:h,time,params:p}) {
    if (!threads.length) setup(w,h,p);
    const s = Math.min(w / 960,h / 540);
    physics.configure({drag:0.14,ay:s * p.flow * Math.sin(1.7*time + 2.4),
                       cursorStrength:p.cursor ? -980000 : 0,cursorRadius:45 * s});
    physics.advance();
    background('#090E20');
    for (let i = 23; i > 0; --i) {
        circle(w * 0.22,h * 0.34,i * 24 * s,p.top,0.008);
        circle(w * 0.76,h * 0.65,i * 28 * s,p.bottom,0.01);
    }
    for (const {ids,color} of threads) {
        const nodes = ids.map(id => physics.read(id));
        let u = nodes[0].x, v = nodes[0].y;
        for (let i = 1; i < nodes.length - 1; ++i) {
            const a = nodes[i - 1], b = nodes[i], c = nodes[i + 1];
            for (let j = 1; j <= 3; ++j) {
                const f = j / 3, left = 0.5 * (1-f)**2, right = 0.5 * f*f;
                const x = a.x*left + b.x*(1-left-right) + c.x*right;
                const y = a.y*left + b.y*(1-left-right) + c.y*right;
                line(u,v,x,y,s * 12,color,0.07);
                line(u,v,x,y,s * 1.65,color,0.88);
                u = x; v = y;
            }
        }
    }
}
