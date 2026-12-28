// Optional artwork export on macOS. From the repository root:
// npm install --prefix .build/artwork sharp@0.35.6
// NODE_PATH="$PWD/.build/artwork/node_modules" node blood/Artwork/export-icon.cjs
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const sharp = require("sharp");

const source = fs.readFileSync(path.join(__dirname, "AppIcon.svg"), "utf8");
const resources = path.join(__dirname, "../Resources");
const iconset = path.join(resources, "AppIcon.iconset");

function artwork(pixels) {
    if (pixels > 64) return source;

    // Match the alternate waveforms' pixel grids and enlarge the tile slightly.
    const viewBox = pixels === 64 ? "24 24 976 976" : "40 40 944 944";
    return source.replace('viewBox="0 0 1024 1024"', `viewBox="${viewBox}"`)
        .replaceAll('"#waveform"', `"#waveform-${pixels}"`);
}

async function exportIcon() {
    fs.mkdirSync(iconset, { recursive: true });
    for (const points of [16, 32, 128, 256, 512]) {
        for (const scale of [1, 2]) {
            const pixels = points * scale;
            const name = `icon_${points}x${points}${scale === 2 ? "@2x" : ""}.png`;
            await sharp(Buffer.from(artwork(pixels)), { density: 144 })
                .resize(pixels).png({ compressionLevel: 9 }).toFile(path.join(iconset, name));
        }
    }
    execFileSync("iconutil", ["-c", "icns", "-o", path.join(resources, "AppIcon.icns"), iconset]);
}

exportIcon();
