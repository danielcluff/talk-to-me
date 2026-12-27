#!/usr/bin/env python3
"""Generate M1 Kokoro optimization graphs from the captured M1 benchmark runs.

Pure Python standard library. Reads:
  bench/results/M1_baseline.txt
  bench/results/M1_optimized.txt

Writes dark-theme SVGs to bench/social/graphs-m1/.

    python3 bench/social/generate_m1_graphs.py
"""

from __future__ import annotations

from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
OUT_DIR = HERE / "graphs-m1"
RESULTS = ROOT / "bench" / "results"

# ---------------------------------------------------------------------------
# Palette and type (same visual language as the Blood vs Zig graphs)
# ---------------------------------------------------------------------------
BG_TOP = "#0B121B"
BG_BOTTOM = "#070B11"
PANEL = "#0F1722"
PANEL_STROKE = "#223349"
CARD = "#131F2C"
CARD_STROKE = "#273B52"
TEXT = "#F3F7FB"
TEXT_SOFT = "#D7E2EE"
MUTED = "#94A8BD"
MUTED_DIM = "#73889E"
GRID = "#1B2B3C"
AXIS = "#364D67"
BASE = "#FF6275"
BASE_LIGHT = "#FF94A2"
OPT = "#3DDC97"
OPT_LIGHT = "#78F2C1"

FONT = "Inter, 'SF Pro Display', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif"
MONO = "'SF Mono', ui-monospace, Menlo, Consolas, monospace"

DOC_ORDER = ["small", "medium", "large", "xlarge"]
DOC_WORDS = {"small": 43, "medium": 154, "large": 457, "xlarge": 1012}


def read_results(path: Path) -> dict[str, dict[str, float]]:
    docs: dict[str, dict[str, float]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        parts = line.split()
        if not parts or not parts[0].endswith(".md"):
            continue
        name = parts[0][:-3]
        docs[name] = {
            "words": float(parts[1]),
            "chars": float(parts[2]),
            "blocks": float(parts[3]),
            "chunks": float(parts[4]),
            "pipe_us": float(parts[5]),
            "synth_ms": float(parts[6]),
            "first_ms": float(parts[7]),
            "audio_s": float(parts[8]),
            "rtf": float(parts[9]),
            "prompt_ms": float(parts[10]),
            "gen_ms": float(parts[11]),
            "voc_ms": float(parts[12]),
            "rss_mb": float(parts[13]),
        }
    return docs


BASELINE = read_results(RESULTS / "M1_baseline.txt")
OPTIMIZED = read_results(RESULTS / "M1_optimized.txt")

DATA: dict[str, dict[str, float]] = {}
for name in DOC_ORDER:
    b = BASELINE[name]
    o = OPTIMIZED[name]
    DATA[name] = {
        "words": b["words"],
        "audio_s": b["audio_s"],
        "baseline_s": b["synth_ms"] / 1000.0,
        "optimized_s": o["synth_ms"] / 1000.0,
        "baseline_rtf": b["rtf"],
        "optimized_rtf": o["rtf"],
        "speedup": b["synth_ms"] / o["synth_ms"],
    }

TOTAL_AUDIO_S = sum(DATA[n]["audio_s"] for n in DOC_ORDER)
TOTAL_BASE_S = sum(DATA[n]["baseline_s"] for n in DOC_ORDER)
TOTAL_OPT_S = sum(DATA[n]["optimized_s"] for n in DOC_ORDER)
TOTAL_SPEEDUP = TOTAL_BASE_S / TOTAL_OPT_S
TOTAL_BASE_RTF = TOTAL_AUDIO_S / TOTAL_BASE_S
TOTAL_OPT_RTF = TOTAL_AUDIO_S / TOTAL_OPT_S
SPEEDUP_MIN = min(DATA[n]["speedup"] for n in DOC_ORDER)
SPEEDUP_MAX = max(DATA[n]["speedup"] for n in DOC_ORDER)

TOTAL_SPEEDUP_S = f"{TOTAL_SPEEDUP:.1f}"
TOTAL_OPT_RTF_S = f"{TOTAL_OPT_RTF:.1f}"
SPEEDUP_SCALE = float(int(SPEEDUP_MAX) + 1)
RTF_PLOT_MAX = float((int(max(o["optimized_rtf"] for o in DATA.values())) // 2 + 2) * 2)
SYNTH_PLOT_MAX = float((int(max(o["baseline_s"] for o in DATA.values())) // 50 + 1) * 50)

B_S = [f"{DATA[k]['baseline_s']:.2f}" for k in DOC_ORDER]
O_S = [f"{DATA[k]['optimized_s']:.2f}" for k in DOC_ORDER]
B_RTF = [f"{DATA[k]['baseline_rtf']:.2f}" for k in DOC_ORDER]
O_RTF = [f"{DATA[k]['optimized_rtf']:.2f}" for k in DOC_ORDER]
SP = [f"{DATA[k]['speedup']:.2f}" for k in DOC_ORDER]
WORDS = [DOC_WORDS[k] for k in DOC_ORDER]


# ---------------------------------------------------------------------------
# Small SVG helpers
# ---------------------------------------------------------------------------
def n(value: float) -> str:
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return "0" if text in ("", "-0") else text


def text(
    x: float,
    y: float,
    value: str,
    *,
    size: float = 20,
    fill: str = TEXT,
    weight: int = 500,
    anchor: str = "start",
    family: str = FONT,
    spacing: float | None = None,
    opacity: float | None = None,
) -> str:
    extra = ""
    if spacing is not None:
        extra += f' letter-spacing="{n(spacing)}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return (
        f'<text x="{n(x)}" y="{n(y)}" font-family="{family}" '
        f'font-size="{n(size)}" font-weight="{weight}" fill="{fill}" '
        f'text-anchor="{anchor}"{extra}>{escape(value)}</text>'
    )


def rect(
    x: float,
    y: float,
    w: float,
    h: float,
    *,
    fill: str,
    rx: float = 0,
    stroke: str | None = None,
    stroke_width: float = 1.5,
    opacity: float | None = None,
) -> str:
    extra = ""
    if stroke:
        extra += f' stroke="{stroke}" stroke-width="{n(stroke_width)}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return (
        f'<rect x="{n(x)}" y="{n(y)}" width="{n(w)}" height="{n(h)}" '
        f'rx="{n(rx)}" fill="{fill}"{extra}/>'
    )


def line(
    x1: float,
    y1: float,
    x2: float,
    y2: float,
    *,
    stroke: str = GRID,
    width: float = 1.5,
    dash: str | None = None,
    opacity: float | None = None,
) -> str:
    extra = ""
    if dash:
        extra += f' stroke-dasharray="{dash}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return (
        f'<line x1="{n(x1)}" y1="{n(y1)}" x2="{n(x2)}" y2="{n(y2)}" '
        f'stroke="{stroke}" stroke-width="{n(width)}" stroke-linecap="round"{extra}/>'
    )


def circle(
    cx: float,
    cy: float,
    r: float,
    *,
    fill: str,
    stroke: str | None = None,
    stroke_width: float = 0,
) -> str:
    extra = ""
    if stroke:
        extra += f' stroke="{stroke}" stroke-width="{n(stroke_width)}"'
    return f'<circle cx="{n(cx)}" cy="{n(cy)}" r="{n(r)}" fill="{fill}"{extra}/>'


def bar(x: float, y: float, w: float, h: float, *, optimized: bool, r: float = 12) -> str:
    fill = "url(#optFill)" if optimized else "url(#baseFill)"
    return (
        f'<rect x="{n(x)}" y="{n(y)}" width="{n(w)}" height="{n(h)}" '
        f'rx="{n(r)}" fill="{fill}"/>'
    )


DEFS = f"""<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{BG_TOP}"/>
    <stop offset="1" stop-color="{BG_BOTTOM}"/>
  </linearGradient>
  <radialGradient id="glowA" cx="0.10" cy="0" r="0.85">
    <stop offset="0" stop-color="#1F3C5B" stop-opacity="0.40"/>
    <stop offset="0.62" stop-color="#1F3C5B" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="glowB" cx="1" cy="1" r="0.72">
    <stop offset="0" stop-color="#1E4A3C" stop-opacity="0.22"/>
    <stop offset="0.66" stop-color="#1E4A3C" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="baseFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{BASE_LIGHT}"/>
    <stop offset="1" stop-color="{BASE}"/>
  </linearGradient>
  <linearGradient id="optFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{OPT_LIGHT}"/>
    <stop offset="1" stop-color="{OPT}"/>
  </linearGradient>
</defs>"""


def backdrop(w: int, h: int) -> str:
    return (
        f'<rect width="{w}" height="{h}" fill="url(#bg)"/>'
        f'<rect width="{w}" height="{h}" fill="url(#glowA)"/>'
        f'<rect width="{w}" height="{h}" fill="url(#glowB)"/>'
    )


def svg_doc(w: int, h: int, title: str, desc: str, body: list[str]) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
        f'viewBox="0 0 {w} {h}" role="img" aria-labelledby="chart-title chart-desc">\n'
        f'  <title id="chart-title">{escape(title)}</title>\n'
        f'  <desc id="chart-desc">{escape(desc)}</desc>\n'
        f"  {DEFS}\n"
        + "\n".join(f"  {part}" for part in body)
        + "\n</svg>\n"
    )


def panel(x: float, y: float, w: float, h: float, rx: float = 26) -> str:
    return rect(x, y, w, h, fill=PANEL, rx=rx, stroke=PANEL_STROKE, stroke_width=1.5, opacity=0.94)


def kicker(y: float = 50) -> list[str]:
    return [
        rect(56, y - 15, 10, 17, fill=BASE, rx=4),
        rect(69, y - 15, 10, 17, fill=OPT, rx=4),
        text(
            92,
            y,
            "TALK TO ME  ·  KOKORO OPTIMIZATION  ·  APPLE M1 BENCHMARK",
            size=15.5,
            fill=MUTED,
            weight=700,
            spacing=2.1,
        ),
    ]


def pill(label: str, width: float, *, right: float = 1544, y: float = 24, h: float = 42) -> list[str]:
    x = right - width
    return [
        rect(x, y, width, h, fill="#121D29", rx=h / 2, stroke="#2A3D53", stroke_width=1.4),
        text(x + width / 2, y + h / 2 + 6.2, label, size=16.5, fill=TEXT_SOFT, weight=600, anchor="middle"),
    ]


def header(title: str, subtitle: str, pill_label: str, pill_w: float) -> list[str]:
    return [
        *kicker(),
        *pill(pill_label, pill_w),
        text(56, 112, title, size=56, fill=TEXT, weight=800, spacing=-1.4),
        text(56, 157, subtitle, size=22.5, fill=MUTED, weight=500),
    ]


def footer(lines: list[str]) -> list[str]:
    out = []
    for i, item in enumerate(lines):
        out.append(text(56, 926 + i * 32, item, size=18.5, fill=MUTED_DIM, weight=500))
    return out


def legend_right(right_x: float, cy: float, *, size: float = 21, gap: float = 26) -> list[str]:
    items = [("Baseline", BASE), ("Optimized", OPT)]
    out: list[str] = []
    cursor = right_x
    for label, color in reversed(items):
        text_w = len(label) * size * 0.60
        tx = cursor - text_w
        r = size * 0.35
        out.append(circle(tx - r - 9, cy, r, fill=color))
        out.append(text(tx, cy + size * 0.34, label, size=size, fill=TEXT_SOFT, weight=600))
        cursor = tx - 2 * r - 9 - gap
    return out


def doc_blocks() -> list[dict[str, str | float]]:
    rows = []
    for name in DOC_ORDER:
        d = DATA[name]
        rows.append(
            {
                "name": name,
                "words": f"{int(d['words'])} words",
                "audio": f"{d['audio_s']:.1f} s audio",
            }
        )
    return rows


# ---------------------------------------------------------------------------
# Graph 01: synthesis time
# ---------------------------------------------------------------------------
ALT_01 = (
    "Grouped bar chart of synthesis wall time on an Apple M1 for four Markdown documents, "
    f"baseline versus optimized. Baseline: {B_S[0]} seconds for small ({WORDS[0]} words), "
    f"{B_S[1]} seconds for medium ({WORDS[1]} words), {B_S[2]} seconds for large ({WORDS[2]} words), "
    f"and {B_S[3]} seconds for xlarge ({WORDS[3]} words). Optimized: {O_S[0]}, {O_S[1]}, "
    f"{O_S[2]}, and {O_S[3]} seconds. All runs are on an Apple M1 MacBook Pro 17,1 with 8 GB "
    "RAM; single run per document, audio counted, not played."
)


def graph_synthesis() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        f"Synthesis time: {TOTAL_SPEEDUP_S}× faster on an M1",
        "Apple M1 · 8 GB · macOS 27.2.1 · Kokoro 82M + llama.cpp/Metal · af_heart · speed 1.0 · seed 42",
        "Apple M1 · 8 GB",
        212,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "SYNTHESIS WALL TIME (SECONDS) · LOWER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend_right(1510, 226.5)

    x_l, x_r = 150, 1510
    y_top, y_bottom = 272, 772
    y_max = SYNTH_PLOT_MAX

    for tick in range(0, int(y_max) + 1, 50):
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2.2 if tick == 0 else 1.5))
        parts.append(text(x_l - 20, y + 7, str(tick), size=21, fill=MUTED, weight=500, anchor="end"))

    bar_w = 86
    for i, doc in enumerate(doc_blocks()):
        name = str(doc["name"])
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOC_ORDER)
        for j, key in enumerate(("baseline_s", "optimized_s")):
            val = DATA[name][key]
            bx = cx + (-50 if j == 0 else 50) - bar_w / 2
            bh = val / y_max * (y_bottom - y_top)
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, optimized=(j == 1), r=10))
            parts.append(text(bx + bar_w / 2, by - 12, f"{val:.2f} s", size=26.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 814, name, size=26, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 842, f'{doc["words"]}  ·  {doc["audio"]}', size=18.5, fill=MUTED, weight=500, anchor="middle"))

    parts += footer(
        [
            "Methods: single run per document · audio counted, not played · baseline = unmodified vendor engine; optimized = tiled Metal kernels + fewer copies + NEON prosody + fused Snake/AdaIN.",
            "All numbers measured on Apple M1 (MacBook Pro 17,1 · 8-core CPU/GPU · 8 GB RAM), macOS 27.2.1, AC power, precompiled Metal shaders.",
        ]
    )
    return svg_doc(w, h, f"Synthesis time: {TOTAL_SPEEDUP_S}× faster on an M1", ALT_01, parts)


# ---------------------------------------------------------------------------
# Graph 02: real-time factor
# ---------------------------------------------------------------------------
ALT_02 = (
    "Grouped bar chart of real-time factor on an Apple M1. "
    f"Baseline: {B_RTF[0]}× for small, {B_RTF[1]}× for medium, {B_RTF[2]}× for large, {B_RTF[3]}× for xlarge. "
    f"Optimized: {O_RTF[0]}×, {O_RTF[1]}×, {O_RTF[2]}×, and {O_RTF[3]}×. "
    "RTF is audio seconds divided by synthesis seconds; higher is faster. "
    "A dashed line marks 1× real time. All runs are on an Apple M1, macOS 27.2.1; single "
    "run per document."
)


def graph_rtf() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        f"Real-time factor: {TOTAL_BASE_RTF:.1f}× → {TOTAL_OPT_RTF_S}× on an M1",
        "RTF = audio seconds ÷ synthesis seconds · higher is faster · Apple M1 · single run per document",
        f"Apple M1 · {TOTAL_BASE_RTF:.1f}× → {TOTAL_OPT_RTF_S}×",
        288,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "REAL-TIME FACTOR (× FASTER THAN PLAYBACK) · HIGHER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend_right(1510, 226.5)

    x_l, x_r = 150, 1510
    y_top, y_bottom = 272, 772
    y_max = RTF_PLOT_MAX

    for tick in range(0, int(y_max), 2):
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2.2 if tick == 0 else 1.5))
        label = "0" if tick == 0 else f"{tick}×"
        parts.append(text(x_l - 20, y + 7, label, size=21, fill=MUTED, weight=500, anchor="end"))

    one_x_y = y_bottom - 1.0 / y_max * (y_bottom - y_top)
    parts.append(line(x_l, one_x_y, x_r, one_x_y, stroke="#6E879F", width=2, dash="7 9", opacity=0.9))
    gap_x = x_l + (x_r - x_l) * 2.0 / len(DOC_ORDER)
    parts.append(text(gap_x, one_x_y - 10, "1× real time", size=16, fill="#9BB2C9", weight=600, anchor="middle"))

    bar_w = 86
    for i, doc in enumerate(doc_blocks()):
        name = str(doc["name"])
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOC_ORDER)
        for j, key in enumerate(("baseline_rtf", "optimized_rtf")):
            val = DATA[name][key]
            bx = cx + (-50 if j == 0 else 50) - bar_w / 2
            bh = val / y_max * (y_bottom - y_top)
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, optimized=(j == 1), r=10))
            parts.append(text(bx + bar_w / 2, by - 12, f"{val:.2f}×", size=26.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 814, name, size=26, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 842, f'{doc["words"]}  ·  {doc["audio"]}', size=18.5, fill=MUTED, weight=500, anchor="middle"))

    parts += footer(
        [
            "Methods: single run per document · Apple M1 (MacBook Pro 17,1 · 8-core CPU/GPU · 8 GB RAM) · macOS 27.2.1 · precompiled Metal shaders.",
            f"Optimized is ~{TOTAL_SPEEDUP_S}× faster than baseline and >{int(TOTAL_OPT_RTF)}× faster than real-time on every document · audio counted, not played.",
        ]
    )
    return svg_doc(w, h, f"Real-time factor: {TOTAL_BASE_RTF:.1f}× → {TOTAL_OPT_RTF_S}× on an M1", ALT_02, parts)


# ---------------------------------------------------------------------------
# Graph 03: speedup by document
# ---------------------------------------------------------------------------
ALT_03 = (
    "Horizontal bar chart of speedup on an Apple M1, baseline synthesis time divided by "
    f"optimized synthesis time. Small: {SP[0]}×, {B_S[0]} to {O_S[0]} seconds. "
    f"Medium: {SP[1]}×, {B_S[1]} to {O_S[1]} seconds. Large: {SP[2]}×, {B_S[2]} to {O_S[2]} seconds. "
    f"Xlarge: {SP[3]}×, {B_S[3]} to {O_S[3]} seconds. "
    f"Summary card: across all four documents {TOTAL_BASE_S:.1f} seconds to "
    f"{TOTAL_OPT_S:.1f} seconds, {TOTAL_SPEEDUP:.2f}× faster; compute per audio second "
    f"{TOTAL_BASE_S / TOTAL_AUDIO_S:.2f} to {TOTAL_OPT_S / TOTAL_AUDIO_S:.2f} seconds; average "
    f"real-time factor {TOTAL_BASE_RTF:.2f}× to {TOTAL_OPT_RTF:.2f}×. All numbers are from the Apple M1 benchmark."
)


def graph_speedup() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        f"{TOTAL_SPEEDUP_S}× less synthesis time on an M1",
        "Speedup = baseline synthesis time ÷ optimized synthesis time · higher is better · all four documents",
        "Apple M1 · all 4 documents",
        312,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "SPEEDUP BY DOCUMENT (×) · HIGHER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))

    row_cys = [338, 458, 578, 698]
    bar_x, max_bar_w, max_speedup = 500, 500, SPEEDUP_SCALE
    for name, cy in zip(DOC_ORDER, row_cys):
        d = DATA[name]
        speedup = d["speedup"]
        parts.append(text(150, cy - 8, name, size=28, fill=TEXT_SOFT, weight=750))
        parts.append(text(150, cy + 17, f"{int(d['words'])} words · {d['audio_s']:.1f} s audio", size=15, fill=MUTED, weight=500))
        parts.append(
            text(
                150,
                cy + 42,
                f"{d['baseline_s']:.2f} s → {d['optimized_s']:.2f} s",
                size=15.5,
                fill=TEXT_SOFT,
                weight=600,
            )
        )
        bw = speedup / max_speedup * max_bar_w
        parts.append(bar(bar_x, cy - 29, bw, 58, optimized=True, r=14))
        parts.append(text(bar_x + bw + 16, cy + 10, f"{speedup:.2f}×", size=32, fill=TEXT, weight=800))

    # Summary card
    sx, sy, sw, sh = 1118, 286, 392, 356
    parts.append(rect(sx, sy, sw, sh, fill=CARD, rx=22, stroke=CARD_STROKE, stroke_width=1.5))
    parts.append(text(sx + 28, sy + 34, "ALL 4 DOCUMENTS", size=14.5, fill=MUTED, weight=700, spacing=1.6))
    parts.append(text(sx + 24, sy + 122, f"{TOTAL_SPEEDUP:.2f}×", size=82, fill=TEXT, weight=800, spacing=-2))
    parts.append(text(sx + 30, sy + 158, "faster total synthesis", size=20, fill=MUTED, weight=500))
    parts.append(line(sx + 28, sy + 188, sx + sw - 28, sy + 188, stroke="#24374D", width=1.4))
    parts.append(text(sx + 30, sy + 222, "Baseline", size=17, fill=MUTED, weight=500))
    parts.append(text(sx + sw - 30, sy + 222, f"{TOTAL_BASE_S:.1f} s", size=21, fill=TEXT_SOFT, weight=700, anchor="end"))
    parts.append(text(sx + 30, sy + 254, "Optimized", size=17, fill=MUTED, weight=500))
    parts.append(text(sx + sw - 30, sy + 254, f"{TOTAL_OPT_S:.1f} s", size=21, fill=OPT_LIGHT, weight=700, anchor="end"))
    parts.append(text(sx + 30, sy + 292, "Compute / audio s", size=16.5, fill=MUTED, weight=500))
    parts.append(
        text(
            sx + sw - 30,
            sy + 292,
            f"{TOTAL_BASE_S / TOTAL_AUDIO_S:.2f} → {TOTAL_OPT_S / TOTAL_AUDIO_S:.2f} s",
            size=19,
            fill=TEXT_SOFT,
            weight=700,
            anchor="end",
        )
    )
    parts.append(text(sx + 30, sy + 326, "Average RTF", size=16.5, fill=MUTED, weight=500))
    parts.append(
        text(
            sx + sw - 30,
            sy + 326,
            f"{TOTAL_BASE_RTF:.2f}× → {TOTAL_OPT_RTF:.2f}×",
            size=19,
            fill=TEXT_SOFT,
            weight=700,
            anchor="end",
        )
    )

    parts += footer(
        [
            f"Baseline → optimized: {B_S[0]}→{O_S[0]} · {B_S[1]}→{O_S[1]} · {B_S[2]}→{O_S[2]} · {B_S[3]}→{O_S[3]} s ({SPEEDUP_MIN:.2f}×–{SPEEDUP_MAX:.2f}×).",
            "All numbers: Apple M1 (MacBook Pro 17,1 · 8-core CPU/GPU · 8 GB RAM) · macOS 27.2.1 · precompiled Metal shaders · single run per document.",
        ]
    )
    return svg_doc(w, h, f"{TOTAL_SPEEDUP_S}× less synthesis time on an M1", ALT_03, parts)


# ---------------------------------------------------------------------------
# Combined overview
# ---------------------------------------------------------------------------
ALT_OVERVIEW = (
    "Four-panel dark benchmark infographic for Talk to Me's Kokoro optimization on an "
    f"Apple M1. Verdict: {TOTAL_SPEEDUP_S}× faster synthesis on M1. Panel 1: synthesis time, "
    f"baseline versus optimized, {B_S[0]} to {O_S[0]}, {B_S[1]} to {O_S[1]}, {B_S[2]} to {O_S[2]}, "
    f"and {B_S[3]} to {O_S[3]} seconds. Panel 2: real-time factor, {B_RTF[0]} to {O_RTF[0]}, "
    f"{B_RTF[1]} to {O_RTF[1]}, {B_RTF[2]} to {O_RTF[2]}, and {B_RTF[3]} to {O_RTF[3]} times. "
    f"Panel 3: speedup by document {SP[0]}×, {SP[1]}×, {SP[2]}×, and {SP[3]}×. "
    "Panel 4: Apple M1, 8 GB, macOS 27.2.1, single run per document, and the optimizations: "
    "tiled Metal kernels, fewer copies, NEON prosody matvec, fused Snake/AdaIN. All figures "
    "are M1-only."
)


def combined_synthesis(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Synthesis time: baseline vs optimized", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "Wall time in seconds · lower is better · Apple M1", size=15.5, fill=MUTED, weight=500))
    out += legend_right(px + pw - 28, py + 28, size=17, gap=20)

    x_l, x_r = px + 72, px + pw - 28
    y_top, y_bottom = py + 104, py + ph - 100
    y_max = SYNTH_PLOT_MAX
    plot_h = y_bottom - y_top

    for tick in range(0, int(y_max) + 1, 50):
        y = y_bottom - tick / y_max * plot_h
        out.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2 if tick == 0 else 1.3))
        out.append(text(x_l - 12, y + 5.5, str(tick), size=15.5, fill=MUTED, weight=500, anchor="end"))

    group_w = (x_r - x_l) / len(DOC_ORDER)
    bar_w = 42
    offset = bar_w / 2 + 4.5
    for i, doc in enumerate(doc_blocks()):
        name = str(doc["name"])
        cx = x_l + group_w * (i + 0.5)
        for j, key in enumerate(("baseline_s", "optimized_s")):
            val = DATA[name][key]
            bx = cx + (-offset if j == 0 else offset) - bar_w / 2
            bh = val / y_max * plot_h
            by = y_bottom - bh
            out.append(bar(bx, by, bar_w, bh, optimized=(j == 1), r=6))
            out.append(text(bx + bar_w / 2, by - 10, f"{val:.2f}", size=15.5, fill=TEXT, weight=750, anchor="middle"))
        out.append(text(cx, y_bottom + 38, name, size=18.5, fill=TEXT_SOFT, weight=700, anchor="middle"))
        out.append(text(cx, y_bottom + 57, str(doc["words"]), size=13.5, fill=MUTED, weight=500, anchor="middle"))
        out.append(text(cx, y_bottom + 75, str(doc["audio"]), size=13.5, fill=MUTED, weight=500, anchor="middle"))
    return out


def combined_rtf(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Real-time factor", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "RTF = audio ÷ synthesis · higher is faster · dashed = 1× playback", size=15.5, fill=MUTED, weight=500))
    out += legend_right(px + pw - 28, py + 28, size=17, gap=20)

    x_l, x_r = px + 72, px + pw - 28
    y_top, y_bottom = py + 104, py + ph - 100
    y_max = RTF_PLOT_MAX
    plot_h = y_bottom - y_top

    for tick in range(0, int(y_max), 2):
        y = y_bottom - tick / y_max * plot_h
        out.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2 if tick == 0 else 1.3))
        label = "0" if tick == 0 else f"{tick}×"
        out.append(text(x_l - 12, y + 5.5, label, size=15.5, fill=MUTED, weight=500, anchor="end"))

    one_x_y = y_bottom - 1.0 / y_max * plot_h
    out.append(line(x_l, one_x_y, x_r, one_x_y, stroke="#6E879F", width=1.8, dash="6 8", opacity=0.9))

    group_w = (x_r - x_l) / len(DOC_ORDER)
    bar_w = 42
    offset = bar_w / 2 + 4.5
    for i, doc in enumerate(doc_blocks()):
        name = str(doc["name"])
        cx = x_l + group_w * (i + 0.5)
        for j, key in enumerate(("baseline_rtf", "optimized_rtf")):
            val = DATA[name][key]
            bx = cx + (-offset if j == 0 else offset) - bar_w / 2
            bh = val / y_max * plot_h
            by = y_bottom - bh
            out.append(bar(bx, by, bar_w, bh, optimized=(j == 1), r=6))
            out.append(text(bx + bar_w / 2, by - 10, f"{val:.2f}×", size=14.5, fill=TEXT, weight=750, anchor="middle"))
        out.append(text(cx, y_bottom + 39, name, size=18.5, fill=TEXT_SOFT, weight=700, anchor="middle"))
        out.append(text(cx, y_bottom + 62, str(doc["audio"]), size=13.5, fill=MUTED, weight=500, anchor="middle"))
    gap_x = x_l + (x_r - x_l) * 2.0 / len(DOC_ORDER)
    out.append(text(gap_x, one_x_y - 8, "1×", size=14, fill="#9BB2C9", weight=600, anchor="middle"))
    return out


def combined_speedup(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Speedup by document", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "Baseline ÷ optimized synthesis time · higher is better", size=15.5, fill=MUTED, weight=500))

    row_cys = [py + 122, py + 198, py + 274, py + 350]
    bar_x = px + 188
    max_w = 338
    for name, cy in zip(DOC_ORDER, row_cys):
        d = DATA[name]
        out.append(text(px + 28, cy - 2, name, size=21, fill=TEXT_SOFT, weight=700))
        out.append(
            text(
                px + 28,
                cy + 20,
                f"{d['baseline_s']:.1f}→{d['optimized_s']:.1f} s",
                size=12.5,
                fill=MUTED,
                weight=500,
            )
        )
        bw = d["speedup"] / SPEEDUP_SCALE * max_w
        out.append(bar(bar_x, cy - 22, bw, 44, optimized=True, r=11))
        out.append(text(bar_x + bw + 10, cy + 8, f"{d['speedup']:.2f}×", size=22, fill=TEXT, weight=750))
    return out


def combined_setup(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Apple M1 test setup", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "All figures in this graphic are M1-only", size=15.5, fill=MUTED, weight=500))

    cards = [
        (px + 28, py + 84, "Apple M1 · 8 GB", "MacBook Pro 17,1 · 8-core CPU/GPU"),
        (px + 374, py + 84, "macOS 27.2.1", "Xcode 27.3 · Metal Toolchain 27C47"),
        (px + 28, py + 186, "Kokoro 82M · Metal", "af_heart · speed 1.0 · seed 42"),
        (px + 374, py + 186, "1 run per document", "audio counted, not played"),
    ]
    cw, ch = 330, 88
    for cx, cy, main, sub in cards:
        out.append(rect(cx, cy, cw, ch, fill=CARD, rx=15, stroke=CARD_STROKE, stroke_width=1.3))
        out.append(text(cx + 18, cy + 35, main, size=20, fill=TEXT_SOFT, weight=700))
        out.append(text(cx + 18, cy + 61, sub, size=13.8, fill=MUTED, weight=500))

    by = py + 304
    out.append(rect(px + 28, by, pw - 56, 142, fill=CARD, rx=18, stroke=CARD_STROKE, stroke_width=1.4))
    out.append(rect(px + 44, by + 20, 4, 28, fill=BASE, rx=2))
    out.append(rect(px + 44, by + 52, 4, 28, fill=OPT, rx=2))
    out.append(text(px + 62, by + 39, f"{TOTAL_SPEEDUP_S}× less compute, same voice", size=21, fill=TEXT, weight=750))
    out.append(text(px + 62, by + 68, "Tiled Metal kernels • fewer copies • NEON prosody • fused Snake/AdaIN", size=14.2, fill=MUTED, weight=500))
    out.append(text(px + 62, by + 92, f"Total synthesis {TOTAL_BASE_S:.1f} s → {TOTAL_OPT_S:.1f} s · average RTF {TOTAL_BASE_RTF:.2f}× → {TOTAL_OPT_RTF:.2f}×", size=15.5, fill=TEXT_SOFT, weight=600))
    out.append(text(px + 62, by + 120, "Apple M1 only — no M4 numbers in this graphic", size=14.5, fill=MUTED, weight=500))
    return out


def graph_overview() -> str:
    w, h = 1600, 1380
    parts: list[str] = [backdrop(w, h)]

    parts += kicker(48)
    parts.append(text(56, 112, f"{TOTAL_SPEEDUP_S}× faster TTS on an Apple M1", size=55, fill=TEXT, weight=800, spacing=-1.5))
    parts.append(
        text(
            56,
            155,
            "Baseline vs optimized Kokoro 82M · llama.cpp/Metal · Apple M1 (8 GB) · macOS 27.2.1 · af_heart · speed 1.0 · seed 42",
            size=20.5,
            fill=MUTED,
            weight=500,
        )
    )

    vx, vy, vw, vh = 1130, 24, 414, 86
    parts.append(rect(vx, vy, vw, vh, fill="#121D29", rx=20, stroke="#2A3F56", stroke_width=1.4))
    parts.append(rect(vx, vy + 16, 4, vh - 32, fill=BASE, rx=2))
    parts.append(rect(vx, vy + 44, 4, vh - 60, fill=OPT, rx=2))
    parts.append(text(vx + 24, vy + 28, "VERDICT", size=12.5, fill=MUTED, weight=700, spacing=1.8))
    parts.append(text(vx + 24, vy + 60, f"{TOTAL_SPEEDUP_S}× faster synthesis on M1", size=22.5, fill=TEXT, weight=750, spacing=-0.2))

    p1x, p1y, pw, ph1 = 56, 184, 732, 548
    p2x = p1x + pw + 24
    parts.append(panel(p1x, p1y, pw, ph1, rx=24))
    parts += combined_synthesis(p1x, p1y, pw, ph1)
    parts.append(panel(p2x, p1y, pw, ph1, rx=24))
    parts += combined_rtf(p2x, p1y, pw, ph1)

    p3y, ph2 = 756, 484
    parts.append(panel(p1x, p3y, pw, ph2, rx=24))
    parts += combined_speedup(p1x, p3y, pw, ph2)
    parts.append(panel(p2x, p3y, pw, ph2, rx=24))
    parts += combined_setup(p2x, p3y, pw, ph2)

    parts.append(line(56, 1268, 1544, 1268, stroke="#213247", width=1.3))
    footer_lines = [
        "All numbers measured on Apple M1 (MacBook Pro 17,1 · 8-core CPU/GPU · 8 GB RAM), macOS 27.2.1, AC power, precompiled Metal shaders.",
        "Baseline = unmodified vendor engine; optimized = tiled conv_transpose_1d + 1D im2col + skip redundant copies + tiled transpose + NEON matvec + fused Snake/AdaIN.",
        "Single run per document · audio counted, not played · sources: bench/results/M1_baseline.txt and M1_optimized.txt.",
    ]
    for i, item in enumerate(footer_lines):
        parts.append(text(56, 1298 + i * 25, item, size=15.5, fill=MUTED_DIM, weight=500))

    return svg_doc(w, h, f"{TOTAL_SPEEDUP_S}× faster TTS on an Apple M1", ALT_OVERVIEW, parts)


# ---------------------------------------------------------------------------
# Entrypoint
# ---------------------------------------------------------------------------
def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    outputs = {
        "m1-01-synthesis-time.svg": graph_synthesis(),
        "m1-02-real-time-factor.svg": graph_rtf(),
        "m1-03-speedup.svg": graph_speedup(),
        "m1-00-overview.svg": graph_overview(),
    }
    for name, content in outputs.items():
        path = OUT_DIR / name
        path.write_text(content, encoding="utf-8")
        print(f"wrote {path.relative_to(HERE)} ({len(content):,} bytes)")
    print(
        f"speedups: "
        + ", ".join(f"{doc} {DATA[doc]['speedup']:.2f}x" for doc in DOC_ORDER)
        + f"; total {TOTAL_SPEEDUP:.2f}x; RTF {TOTAL_BASE_RTF:.2f}x -> {TOTAL_OPT_RTF:.2f}x"
    )


if __name__ == "__main__":
    main()
