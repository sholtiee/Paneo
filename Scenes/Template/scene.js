// Rename the scene in manifest.json, then edit these synchronous callbacks.
// The examples in Examples/ show the simpler frame(state) alternative.
let phase, center, controls;
function init(state) {
    phase = 0;
}
function resize(width, height) {
    center = {x: width / 2, y: height / 2};
}
function onSettingsChanged(params) {
    controls = params;
}
function update(dt) {
    phase += dt * controls.speed;
}
function render({width, height, cursor}) {
    linearGradient(0, 0, width, height, '#091226', '#162851');
    const follow = controls.cursor && cursor.active;
    const {x, y} = follow ? cursor : center;
    const radius = Math.min(width, height) * (0.14 + 0.04 * Math.sin(phase));
    for (let i = 18; i > 0; --i)
        circle(x, y, radius * (1 + i * 0.07), controls.color, 0.04);
    circle(x, y, radius, controls.color);
}
function dispose() {
    center = controls = null;
}
