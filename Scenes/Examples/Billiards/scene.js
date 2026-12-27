let discs = [];
const tau = 2 * Math.PI;
function setup(w,h,p) {
    const colors = [p.accent,'#FEBD54','#20B9A5','#EEE2C3','#7270E9'];
    const cols = Math.max(1, Math.round(Math.sqrt(p.count * w / h)));
    const rows = Math.ceil(p.count / cols);
    const pitch = Math.min(w / cols,h / rows);
    const scale = Math.min(w / 960,h / 540);
    for (let i = 0; i < p.count; ++i) {
        const x = ((i % cols) + 0.5) * w / cols;
        const y = (Math.floor(i / cols) + 0.5) * h / rows;
        const a = tau * Math.random(), speed = p.speed * scale * (0.6 + Math.random());
        const r = pitch * (0.14 + 0.31 * Math.random());
        const id = physics.add(x,y,speed * Math.cos(a),speed * Math.sin(a),r * r / 100,r);
        discs.push({id,color:colors[i % colors.length],angle:a});
    }
}
function frame({width:w,height:h,params:p,dt}) {
    if (!discs.length) setup(w,h,p);
    const s = Math.min(w / 960,h / 540);
    physics.configure({walls:true,collisions:true,restitution:p.bounce,friction:0.018,
                       cursorStrength:p.cursor ? -840000 : 0,cursorRadius:38 * s});
    physics.advance();
    background('#151932');
    for (let i = 0; i < 25; ++i) {
        circle(w * 0.16,h, (25 - i) * s * 27,'#373873',0.035);
        circle(w * 0.86,0, (25 - i) * s * 21,'#385671',0.024);
    }
    for (const d of discs) {
        const {x,y,radius:r,spin} = physics.read(d.id);
        d.angle += spin * dt;
        for (let j = 12; j > 0; --j)
            circle(x + 0.09 * r,y + 0.16 * r,r * (1 + j / 55),'#06091F',0.065);
        circle(x,y,r,d.color);
        for (let j = 12; j > 0; --j) {
            const offset = (1 - j / 12) * r;
            circle(x - 0.55 * offset,y - 0.68 * offset,r * j / 12,'#FFFFFF',0.035);
        }
        const dx = Math.cos(d.angle), dy = Math.sin(d.angle);
        if (d.id % 3 === 0) {
            for (let j = -3; j <= 3; ++j) {
                const a = r * 0.19 * j, b = Math.sqrt(0.7 * r * r - a * a);
                line(x + dx*a - dy*b,y + dy*a + dx*b,x + dx*a + dy*b,y + dy*a - dx*b,
                     r * 0.052,'#161933',0.67);
            }
        } else if (d.id % 3 === 1) {
            circle(x + dx * r * 0.27,y + dy * r * 0.27,r * 0.46,'#141C39',0.9);
            circle(x + dx * r * 0.27,y + dy * r * 0.27,r * 0.26,d.color);
        }
    }
}
