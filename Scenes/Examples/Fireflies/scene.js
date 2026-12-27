const motes = [], grass = [];
function spark(w,h,s,first) {
    const lifetime = 5 + Math.random() * 7;
    const id = physics.add(w * Math.random(), h * (first ? Math.random() : 0.8 + 0.2 * Math.random()),
                           (Math.random() - 0.5) * 35 * s,-s * (8 + 20 * Math.random()),
                           1,(0.6 + Math.random() ** 2 * 2.4) * s,false,lifetime);
    motes.push({id,lifetime,phase:Math.random() * 6.28});
}
function frame({width:w,height:h,time,params:p}) {
    const s = Math.min(w / 960,h / 540);
    if (!motes.length) {
        for (let i = 0; i < p.count; ++i) spark(w,h,s,true);
        for (let i = 0; i < 175; ++i)
            grass.push([Math.random() * w,Math.random() ** 3 * h * 0.41 + 0.07 * h,Math.random()]);
    }
    physics.configure({drag:0.16,ax:s * (p.wind * 0.2 + 5 * Math.sin(time)),
        ay:-1.6 * s,cursorStrength:p.cursor ? -470000 : 0,cursorRadius:36 * s});
    physics.advance();
    background('#061721');
    for (let i = 24; i > 0; --i) {
        circle(0.65 * w,h * 0.62,s * i * 28,'#2C7F77',0.036);
        circle(0.58 * w,h * 0.79,s * i * 14,'#96A362',0.016);
    }
    if (p.reeds) {
        for (const [x,length,z] of grass) {
            const bend = length * (0.13 * Math.sin(time * 0.9 + x / w * 12) + (z - 0.5) * 0.5);
            let u = x, v = h;
            const color = z < 0.42 ? '#175253' : '#061722';
            for (let k = 1; k <= 5; ++k) {
                const f = k / 5;
                const xx = x + bend * f ** 2;
                const yy = h - length * f;
                line(u,v,xx,yy,s * (6 - 5 * f),color,0.8);
                u = xx; v = yy;
            }
        }
    }
    for (let i = motes.length - 1; i >= 0; --i) {
        const {id,lifetime,phase} = motes[i];
        const point = physics.read(id);
        if (!point) { motes.splice(i,1); continue; }
        const {x,y,radius:r,life} = point;
        const alpha = (0.58 + 0.42 * Math.sin(time * 1.8 + phase)) *
                      Math.min(1,life,lifetime - life);
        for (let j = 10; j > 0; --j)
            circle(x,y,r * (1 + j * 0.97),p.light,alpha * (0.1 - j * 0.008));
        circle(x,y,r,p.light,alpha);
        circle(x,y,r * 0.53,'#FFF9D1',alpha);
    }
    while (motes.length < p.count) spark(w,h,s,false);
}
