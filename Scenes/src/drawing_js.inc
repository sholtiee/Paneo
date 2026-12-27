// Registered before author code. These conveniences only emit validated
// rectangles, so both native renderers and the CLI use the same scene packet.
R"JS(
((draw) => {
    const color = rgb => typeof rgb === 'string' && /^#[\da-fA-F]{6}$/.test(rgb);
    const coordinate = x => Number.isFinite(x) && Math.abs(x) <= 1e6;
    const alpha = x => Number.isFinite(x) && x >= 0 && x <= 1;

    globalThis.linearGradient = function(x, y, w, h, start, end, vertical=true, bands=48, opacity=1) {
        if (![x,y,w,h].every(coordinate) || w < 0 || h < 0 ||
            !color(start) || !color(end) || typeof vertical !== 'boolean' ||
            !Number.isInteger(bands) || bands < 2 || bands > 128 || !alpha(opacity))
            throw new RangeError('Invalid linearGradient');
        if (!w || !h || !opacity) return;
        const span = vertical ? h : w;
        const edge = i => Number.isInteger(span) ? Math.round(i * span / bands) : i * span / bands;
        const a = parseInt(start.slice(1),16), b = parseInt(end.slice(1),16);
        for (let i=0; i<bands; ++i) {
            const from = edge(i), length = edge(i+1) - from;
            if (length === 0) continue;
            const f = i / (bands-1);
            let rgb = '#';
            for (let shift=16; shift>=0; shift-=8) {
                const value = Math.round(((a >> shift)&255) * (1-f) + ((b >> shift)&255) * f);
                rgb += value.toString(16).padStart(2,'0');
            }
            if (vertical) draw(x,y+from,w,length,rgb,opacity);
            else draw(x+from,y,length,h,rgb,opacity);
        }
    };

    globalThis.pixelImage = function(x, y, scale, rows, opacity=1) {
        if (![x,y,scale].every(coordinate) || scale <= 0 || !alpha(opacity) ||
            !Array.isArray(rows) || rows.length < 1 || rows.length > 64 || !Array.isArray(rows[0]))
            throw new RangeError('Invalid pixelImage');
        const width = rows[0].length, height = rows.length;
        if (width < 1 || width > 64) throw new RangeError('Image limit is 64 x 64');
        for (let j=0; j<height; ++j) {
            const row = rows[j];
            if (!Array.isArray(row) || row.length !== width) throw new RangeError('Uneven pixel rows');
            for (let i=0; i<width;) {
                const rgb = row[i];
                let end = i+1;
                while (end < width && row[end] === rgb) ++end;
                if (rgb !== null) {
                    if (!color(rgb)) throw new TypeError('Expected #RRGGBB or null');
                    draw(x + i*scale, y + j*scale, (end-i)*scale, scale, rgb, opacity);
                }
                i = end;
            }
        }
    };
})(rect);
)JS"
