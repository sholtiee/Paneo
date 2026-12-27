// Rename the scene in manifest.json, then edit this function.
function frame({width, height, time, params, cursor}) {
    background('#0A1630');
    const follow = params.cursor && cursor.active;
    const x = follow ? cursor.x : width / 2;
    const y = follow ? cursor.y : height / 2;
    const radius = Math.min(width, height) * (0.14 + 0.04 * Math.sin(time * params.speed));
    for (let i = 18; i > 0; --i)
        circle(x, y, radius * (1 + i * 0.07), params.color, 0.04);
    circle(x, y, radius, params.color);
}
