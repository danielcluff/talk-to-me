#!/usr/bin/env python3
"""Generate dark-theme SVG graphs for the Original / Optimized Swift / Optimized Blood
Talk to Me benchmark. Reads bench/results/threeway/summary.json.

    python3 bench/social/generate_threeway_graphs.py
    ./bench/social/render_threeway_pngs.sh
"""
from __future__ import annotations

import json
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).resolve().parent
OUT_DIR = HERE / "graphs-threeway"
SUMMARY = HERE.parent / "results" / "threeway" / "summary.json"
S = json.loads(SUMMARY.read_text())
ENG = S["engine"]
SHELL = S["app_shell"]
PACK = S["packaging_M4"]

# Palette (three-series extension of the earlier Zig/Blood social style)
BG_TOP, BG_BOTTOM = "#0B121B", "#070B11"
PANEL, PANEL_STROKE = "#0F1722", "#223349"
CARD, CARD_STROKE = "#131F2C", "#273B52"
TEXT, TEXT_SOFT = "#F3F7FB", "#D7E2EE"
MUTED, MUTED_DIM = "#94A8BD", "#73889E"
GRID, AXIS = "#1B2B3C", "#364D67"
ORIG, ORIG_LIGHT = "#8FA6BC", "#B7CCDF"
OPT, OPT_LIGHT = "#FFB224", "#FFD06B"
BLOOD, BLOOD_LIGHT = "#FF506E", "#FF8398"
FONT = "Inter, 'SF Pro Display', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif"
MONO = "'SF Mono', ui-monospace, Menlo, Consolas, monospace"

SERIES = [
    ("original", "Original", ORIG, "origFill"),
    ("optimized", "Optimized Swift", OPT, "optFill"),
    ("blood", "Blood", BLOOD, "bloodFill"),
]
DOCS = [
    ("small.md", "small", "43 words", "15.3 s audio", 15.325),
    ("medium.md", "medium", "154 words", "58.5 s audio", 58.475),
    ("large.md", "large", "457 words", "172.7 s audio", 172.700),
    ("xlarge.md", "xlarge", "1,012 words", "377.8 s audio", 377.775),
]


def n(value: float) -> str:
    t = f"{value:.2f}".rstrip("0").rstrip(".")
    return "0" if t in ("", "-0") else t


def text(x, y, value, *, size=20, fill=TEXT, weight=500, anchor="start", family=FONT, spacing=None, opacity=None):
    extra = ""
    if spacing is not None:
        extra += f' letter-spacing="{n(spacing)}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return (f'<text x="{n(x)}" y="{n(y)}" font-family="{family}" font-size="{n(size)}" '
            f'font-weight="{weight}" fill="{fill}" text-anchor="{anchor}"{extra}>{escape(str(value))}</text>')


def rect(x, y, w, h, *, fill, rx=0, stroke=None, sw=1.5, opacity=None):
    extra = ""
    if stroke:
        extra += f' stroke="{stroke}" stroke-width="{n(sw)}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return f'<rect x="{n(x)}" y="{n(y)}" width="{n(w)}" height="{n(h)}" rx="{n(rx)}" fill="{fill}"{extra}/>'


def line(x1, y1, x2, y2, *, stroke=GRID, width=1.5, dash=None, opacity=None):
    extra = ""
    if dash:
        extra += f' stroke-dasharray="{dash}"'
    if opacity is not None:
        extra += f' opacity="{n(opacity)}"'
    return (f'<line x1="{n(x1)}" y1="{n(y1)}" x2="{n(x2)}" y2="{n(y2)}" '
            f'stroke="{stroke}" stroke-width="{n(width)}" stroke-linecap="round"{extra}/>')


def circle(cx, cy, r, *, fill, stroke=None, sw=0):
    extra = f' stroke="{stroke}" stroke-width="{n(sw)}"' if stroke else ""
    return f'<circle cx="{n(cx)}" cy="{n(cy)}" r="{n(r)}" fill="{fill}"{extra}/>'


DEFS = f"""<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{BG_TOP}"/><stop offset="1" stop-color="{BG_BOTTOM}"/>
  </linearGradient>
  <radialGradient id="glowA" cx="0.10" cy="0" r="0.85">
    <stop offset="0" stop-color="#1F3C5B" stop-opacity="0.40"/><stop offset="0.62" stop-color="#1F3C5B" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="glowB" cx="1" cy="1" r="0.72">
    <stop offset="0" stop-color="#4C1F30" stop-opacity="0.22"/><stop offset="0.66" stop-color="#4C1F30" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="origFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{ORIG_LIGHT}"/><stop offset="1" stop-color="{ORIG}"/>
  </linearGradient>
  <linearGradient id="optFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{OPT_LIGHT}"/><stop offset="1" stop-color="{OPT}"/>
  </linearGradient>
  <linearGradient id="bloodFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{BLOOD_LIGHT}"/><stop offset="1" stop-color="{BLOOD}"/>
  </linearGradient>
</defs>"""


def backdrop(w, h):
    return (f'<rect width="{w}" height="{h}" fill="url(#bg)"/>'
            f'<rect width="{w}" height="{h}" fill="url(#glowA)"/>'
            f'<rect width="{w}" height="{h}" fill="url(#glowB)"/>')


def svg_doc(w, h, title, desc, body):
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" '
            f'role="img" aria-labelledby="chart-title chart-desc">\n'
            f'  <title id="chart-title">{escape(title)}</title>\n'
            f'  <desc id="chart-desc">{escape(desc)}</desc>\n  {DEFS}\n' +
            "\n".join(f"  {p}" for p in body) + "\n</svg>\n")


def panel(x, y, w, h, rx=26, fill=PANEL, stroke=PANEL_STROKE):
    return rect(x, y, w, h, fill=fill, rx=rx, stroke=stroke, sw=1.5, opacity=0.94)


def card(x, y, w, h, fill=CARD, stroke=CARD_STROKE, rx=16):
    return rect(x, y, w, h, fill=fill, rx=rx, stroke=stroke, sw=1.35)


def pill(x, y, w, h, label, *, size=16, fill="#121D29", stroke="#2A3D53", color=TEXT_SOFT, weight=650):
    return [rect(x, y, w, h, fill=fill, rx=h / 2, stroke=stroke, sw=1.35),
            text(x + w / 2, y + h / 2 + size * 0.36, label, size=size, fill=color, weight=weight, anchor="middle")]


def header(title, subtitle, pill_label, pill_w, *, kicker="TALK TO ME  ·  THREE-WAY PERFORMANCE  ·  ORIGINAL → OPTIMIZED → BLOOD", pill_fill="#121D29", pill_stroke="#2A3D53", pill_color=TEXT_SOFT):
    parts = [
        rect(56, 35, 10, 17, fill=ORIG, rx=4),
        rect(69, 35, 10, 17, fill=OPT, rx=4),
        rect(82, 35, 10, 17, fill=BLOOD, rx=4),
        text(105, 50, kicker, size=15.5, fill=MUTED, weight=700, spacing=2.0),
    ]
    px = 1544 - pill_w
    parts += pill(px, 24, pill_w, 42, pill_label, fill=pill_fill, stroke=pill_stroke, color=pill_color)
    parts.append(text(56, 112, title, size=54, fill=TEXT, weight=800, spacing=-1.25))
    parts.append(text(56, 157, subtitle, size=22, fill=MUTED, weight=500))
    return parts


def footer(lines, y0=926, *, size=18, line_gap=31, x=56):
    return [text(x, y0 + i * line_gap, line, size=size, fill=MUTED_DIM, weight=500) for i, line in enumerate(lines)]


def legend(x_right, cy, *, size=19, gap=24):
    parts = []
    cursor = x_right
    for _, label, color, _ in reversed(SERIES):
        tw = len(label) * size * 0.59
        tx = cursor - tw
        parts.append(circle(tx - size * 0.34 - 8, cy, size * 0.34, fill=color))
        parts.append(text(tx, cy + size * 0.34, label, size=size, fill=TEXT_SOFT, weight=600))
        cursor = tx - 2 * size * 0.34 - 8 - gap
    return parts


def legend_inline(x, y, *, size=17, gap=22):
    parts = []
    cursor = x
    for _, label, color, _ in SERIES:
        parts.append(circle(cursor + 6, y, 5.5, fill=color))
        parts.append(text(cursor + 18, y + size * 0.34, label, size=size, fill=TEXT_SOFT, weight=600))
        cursor += 18 + len(label) * size * 0.59 + gap
    return parts


def bar(x, y, w, h, key, *, horizontal=False, r=9):
    fill = {"original": "url(#origFill)", "optimized": "url(#optFill)", "blood": "url(#bloodFill)"}[key]
    if horizontal and w < 4:
        w = 4
    return rect(x, y, w, h, fill=fill, rx=r)


def fmt_sec(v):
    return f"{v:.2f}" if v < 100 else f"{v:.1f}"


def fmt_compact(v):
    if v >= 10:
        return f"{v:.1f}"
    return f"{v:.2f}"


def draw_y_axis(parts, x_l, x_r, y_top, y_bottom, ticks, label_fmt, *, grid=True, size=19):
    y_max = max(ticks)
    for tick in ticks:
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        if grid:
            parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2.2 if tick == 0 else 1.4))
        parts.append(text(x_l - 18, y + size * 0.34, label_fmt(tick), size=size, fill=MUTED, weight=500, anchor="end"))
    return y_max


def synthesis_graph(tag: str) -> str:
    w, h = 1600, 1000
    e = ENG[tag]
    is_m1 = tag == "M1"
    title = ("5.7× faster synthesis. Same voice. Same Mac." if is_m1
             else "M4 cool rerun: 6.2–6.4× faster")
    subtitle = ("Apple M1 (placeholder) · AC power · four fixed Markdown documents · Kokoro 82M + llama.cpp/Metal · af_heart · speed 1.0 · seed 42"
                if is_m1 else
                "Apple M4 MacBook Air · battery 36–41% · 75 s cooldowns between variants · single pass per document")
    pill_label = "Original → optimized Swift → Blood" if is_m1 else "Clean cool run · earlier hot run in report"
    alt = (f"Grouped bar chart of synthesis time on {tag}: original versus optimized Swift versus optimized Blood. "
           + "; ".join(f"{doc[1]} {e['original']['docs'][doc[0]]['synth_ms']/1000:.2f} / {e['optimized']['docs'][doc[0]]['synth_ms']/1000:.2f} / {e['blood']['docs'][doc[0]]['synth_ms']/1000:.2f} seconds" for doc in DOCS)
           + ".")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, pill_label, 358)
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "SYNTHESIS WALL TIME (SECONDS) · LOWER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend(1510, 226.5)
    x_l, x_r = 150, 1510
    y_top, y_bottom = 286, 752
    ticks = [0, 50, 100, 150, 200, 250] if is_m1 else [0, 40, 80, 120, 160, 200]
    y_max = draw_y_axis(parts, x_l, x_r, y_top, y_bottom, ticks, lambda v: str(v))
    bar_w = 52
    for i, doc in enumerate(DOCS):
        key = doc[0]
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOCS)
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["docs"][key]["synth_ms"] / 1000.0
            bx = cx + (j - 1) * 68 - bar_w / 2
            bh = max(3, v / y_max * (y_bottom - y_top))
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, skey, r=9))
            parts.append(text(bx + bar_w / 2, by - 11, fmt_sec(v), size=20.5 if is_m1 else 18.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 792, doc[1], size=25, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 818, f"{doc[2]}  ·  {doc[3]}", size=17.5, fill=MUTED, weight=500, anchor="middle"))
        opt_sp = e["optimized"]["docs"][key]["speedup_vs_original"]
        bl_sp = e["blood"]["docs"][key]["speedup_vs_original"]
        parts.append(text(cx, 848, f"Opt {opt_sp:.1f}×  ·  Blood {bl_sp:.1f}×", size=16.5, fill=MUTED_DIM, weight=600, anchor="middle"))
    total_opt = e["optimized"]["total_speedup_vs_original"]
    total_bl = e["blood"]["total_speedup_vs_original"]
    if is_m1:
        foot = [
            f"Fresh paired run on M1 (AC): total synthesis 374.1 s → 65.5 s optimized ({total_opt:.2f}×) → 63.6 s Blood ({total_bl:.2f}×). Small/medium medians; large 1 run; xlarge 1 run.",
            "Both optimized builds link the same C engine archive and shaders; measured front-end overhead is microseconds, so the gain is in the TTS engine, not the UI shell.",
        ]
    else:
        hist = S["historical_M4"]
        foot = [
            f"Cool M4 rerun: total 261.9 s → 42.1 s optimized ({total_opt:.2f}×) → 40.8 s Blood ({total_bl:.2f}×); one pass per document after cooldowns.",
            f"Earlier hot M4 run: 277.2 → 57.5 / 59.3 s (4.7–4.8×); earlier AC capture: 338.7 → 47.8 s ({hist['total_speedup']:.1f}×). Power/thermal state swings absolute times heavily.",
        ]
    parts += footer(foot)
    return svg_doc(w, h, "Synthesis time: original vs optimized Swift vs Blood", alt, parts)


def graph_rtf() -> str:
    w, h = 1600, 1060
    e = ENG["M1"]
    title = "More than 9× faster than playback"
    subtitle = "Real-time factor (audio seconds per synthesis second) on Apple M1 · higher is better · all four fixed documents"
    alt = ("Grouped bar chart of real-time factor on Apple M1 for original, optimized Swift and optimized Blood across four documents. "
           "Original is about 1.66–1.67×; optimized Swift 9.22–9.60×; Blood 9.59–9.89×. "
           "Average compute falls from about 0.60 s per second of audio to 0.10 s.")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, "6× less compute per audio second", 364)
    parts.append(panel(56, 190, 1488, 760))
    parts.append(text(150, 234, "REAL-TIME FACTOR (× PLAYBACK SPEED) · HIGHER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend(1510, 226.5)
    x_l, x_r = 150, 1510
    y_top, y_bottom = 286, 724
    y_max = draw_y_axis(parts, x_l, x_r, y_top, y_bottom, [0, 2, 4, 6, 8, 10], lambda v: str(v))
    # 1x real-time dashed line
    y_one = y_bottom - 1.0 / 11.0 * (y_bottom - y_top)
    parts.append(line(x_l, y_one, x_r, y_one, stroke="#6E859D", width=1.6, dash="7 7", opacity=0.85))
    parts.append(text(150, 266, "dashed line = 1× real-time playback", size=13.5, fill=MUTED_DIM, weight=500))
    bar_w = 52
    for i, doc in enumerate(DOCS):
        key = doc[0]
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOCS)
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["docs"][key]["rtf"]
            bx = cx + (j - 1) * 68 - bar_w / 2
            bh = max(3, v / 11.0 * (y_bottom - y_top))
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, skey, r=9))
            parts.append(text(bx + bar_w / 2, by - 10, f"{v:.2f}×", size=18.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 764, doc[1], size=24, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 789, f"{doc[2]}  ·  {doc[3]}", size=17, fill=MUTED, weight=500, anchor="middle"))
    # bottom cards
    cards = [
        ("original", "Original average", f"{sum(e['original']['docs'][d[0]]['rtf'] for d in DOCS)/4:.2f}×", "~0.60 s compute per 1 s audio"),
        ("optimized", "Optimized Swift average", f"{sum(e['optimized']['docs'][d[0]]['rtf'] for d in DOCS)/4:.2f}×", "~0.106 s compute per 1 s audio"),
        ("blood", "Optimized Blood average", f"{sum(e['blood']['docs'][d[0]]['rtf'] for d in DOCS)/4:.2f}×", "~0.102 s compute per 1 s audio"),
    ]
    for idx, (key, label, value, sub) in enumerate(cards):
        x = 98 + idx * 474
        y = 830
        parts.append(card(x, y, 452, 88))
        color = dict((k, c) for k, _, c, _ in SERIES)[key]
        parts.append(circle(x + 26, y + 29, 8, fill=color))
        parts.append(text(x + 44, y + 35, label, size=17.5, fill=TEXT_SOFT, weight=650))
        parts.append(text(x + 44, y + 68, sub, size=15.5, fill=MUTED, weight=500))
        parts.append(text(x + 430, y + 41, value, size=31, fill=TEXT, weight=800, anchor="end"))
    parts += footer([
        "Audio duration is fixed by the voice and document (15.3–377.8 s). RTF = audio seconds ÷ synthesis seconds; higher means more headroom.",
        "The optimized kernel work cuts synthesis time ~5.7–5.9× on M1: at 9.5–9.9× realtime a 1-minute clip is rendered in about 6 seconds.",
    ], y0=992)
    return svg_doc(w, h, "Real-time factor: original vs optimized Swift vs Blood", alt, parts)


def graph_first_sound() -> str:
    w, h = 1600, 1000
    e = ENG["M1"]
    title = "Sound starts ~6× sooner"
    subtitle = "First-chunk latency on Apple M1 · time until the first synthesized chunk is ready to play · lower is better"
    alt = ("First-chunk latency falls from about 1.07–1.15 seconds in the original engine to 0.18–0.22 seconds in optimized Swift and Blood. "
           "Warm-up drops from 0.80 s to 0.14 s, while model load stays about 0.6 s for all three. Ready-to-speak falls from ~1.76 s to ~0.81 / 0.77 s.")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, "First chunk ready ~6× sooner", 332)
    # left chart panel
    parts.append(panel(56, 190, 880, 690))
    parts.append(text(112, 234, "FIRST-CHUNK LATENCY (MILLISECONDS) · LOWER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.3))
    parts.append(card(640, 205, 262, 42, fill="#121D29", stroke="#2A3D53", rx=21))
    parts.append(text(771, 232, "M1 · 3-run medians", size=15.5, fill=TEXT_SOFT, weight=600, anchor="middle"))
    x_l, x_r = 126, 876
    y_top, y_bottom = 300, 700
    y_max = draw_y_axis(parts, x_l, x_r, y_top, y_bottom, [0, 250, 500, 750, 1000, 1250], lambda v: str(v))
    bar_w = 37
    for i, doc in enumerate(DOCS):
        key = doc[0]
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOCS)
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["docs"][key]["first_chunk_ms"]
            bx = cx + (j - 1) * 49 - bar_w / 2
            bh = max(3, v / y_max * (y_bottom - y_top))
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, skey, r=7))
            lbl = f"{v:.0f}" if skey == "original" else f"{v:.0f}"
            parts.append(text(bx + bar_w / 2, by - 9, lbl, size=16, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 738, doc[1], size=23, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 762, f"{doc[2]}", size=16, fill=MUTED, weight=500, anchor="middle"))
    parts.append(text(112, 815, "First chunk is the latency before playback can begin; later chunks overlap playback.", size=16.5, fill=MUTED, weight=500))
    # right cards
    rx, rw = 960, 584
    parts.append(panel(rx, 190, rw, 690))
    parts.append(text(rx + 32, 234, "STARTUP LATENCY BREAKDOWN", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    warm = {k: e[k]["warmup_s"] for k in ("original", "optimized", "blood")}
    load = {k: e[k]["model_load_s"] for k in ("original", "optimized", "blood")}
    first = {k: e[k]["docs"]["small.md"]["first_chunk_ms"] / 1000 for k in ("original", "optimized", "blood")}
    cards_data = [
        ("MODEL LOAD", "weights dominate · unchanged", load, lambda v: f"{v:.2f}s"),
        ("WARM-UP CALL", f"Metal/kernels first run · {warm['original']/warm['optimized']:.1f}× faster", warm, lambda v: f"{v:.2f}s" if v >= 0.5 else f"{v:.03f}s"),
        ("READY TO SPEAK", "model load + first chunk · ~2.2× sooner", {k: load[k] + first[k] for k in load}, lambda v: f"{v:.2f}s"),
    ]
    for ci, (label, sub, vals, fmt) in enumerate(cards_data):
        y = 258 + ci * 196
        parts.append(card(rx + 28, y, rw - 56, 166))
        parts.append(text(rx + 50, y + 31, label, size=16, fill=MUTED, weight=700, spacing=1.2))
        parts.append(text(rx + 50, y + 57, sub, size=15.5, fill=MUTED_DIM, weight=500))
        for ri, (skey, sname, color, _) in enumerate(SERIES):
            yy = y + 86 + ri * 25
            parts.append(circle(rx + 58, yy - 5, 5, fill=color))
            parts.append(text(rx + 72, yy, sname, size=16.5, fill=TEXT_SOFT, weight=600))
            parts.append(text(rx + rw - 50, yy, fmt(vals[skey]), size=17.5, fill=TEXT, weight=750, anchor="end"))
    # The warmup card's sub says ~5.8x based on M1; compute ratio dynamically for safety
    parts += footer([
        f"Model load medians: {load['original']:.2f}s / {load['optimized']:.2f}s / {load['blood']:.2f}s (original / optimized Swift / Blood). Warm-up: {warm['original']:.2f}s → {warm['optimized']:.2f}s / {warm['blood']:.2f}s ({warm['original']/warm['optimized']:.1f}× faster).",
        "First-chunk latency is measured per document after warm-up; the ready-to-speak card uses the small document's first chunk plus that variant's median model load.",
    ])
    return svg_doc(w, h, "First sound: latency and warm-up", alt, parts)


def graph_app_shell() -> str:
    w, h = 1600, 1000
    m1 = SHELL["M1"]
    m4 = SHELL["M4"]
    title = "Faster to launch, fewer dependencies"
    subtitle = "Native macOS app shell comparison · unloaded model · Apple M1 (AC) and M4 (battery) · median of 5 launches"
    alt = ("App shell comparison. Launch to health on M1: original Swift 0.213 s, optimized Swift 0.226 s, Blood 0.093 s. "
           "Direct linked system libraries: 41, 41, 27; Swift runtime libraries 19 to 0. "
           "Main binary 13.3, 13.5, 11.5 MiB; app bundle 45.7, 45.9, 43.9 MiB; DMG 18.6, 18.9, 18.2 MiB; ZIP 15.4, 15.6, 15.8 MiB.")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, "Blood launch 2.5× sooner on M1", 340)
    # top-left launch
    parts.append(panel(56, 190, 734, 340))
    parts.append(text(88, 230, "LAUNCH TO /V1/HEALTH · APPLE M1 · LOWER IS BETTER", size=15, fill=MUTED, weight=700, spacing=1.15))
    x_l, x_r = 126, 758
    y_top, y_bottom = 285, 462
    ticks = [0, 0.08, 0.16, 0.24]
    y_max = draw_y_axis(parts, x_l, x_r, y_top, y_bottom, [0, 0.08, 0.16, 0.24], lambda v: f"{v:.2f}s", size=16)
    centers = [300, 442, 584]
    for (skey, _, _, _), cx in zip(SERIES, centers):
        v = m1[skey]["median"]["launch_s"]
        bar_w = 82
        bh = v / 0.26 * (y_bottom - y_top)
        parts.append(bar(cx - bar_w / 2, y_bottom - bh, bar_w, bh, skey, r=9))
        parts.append(text(cx, y_bottom - bh - 10, f"{v:.3f}s", size=20, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, y_bottom + 26, dict((k, l) for k, l, _, _ in SERIES)[skey], size=16.5, fill=TEXT_SOFT, weight=600, anchor="middle"))
    parts.append(text(88, 506, f"M4 medians: Blood {m4['blood']['median']['launch_s']:.3f}s · Original {m4['original']['median']['launch_s']:.3f}s · Swift {m4['optimized']['median']['launch_s']:.3f}s · both start menu-bar-only", size=15, fill=MUTED_DIM, weight=500))
    # top-right linked libs
    parts.append(panel(810, 190, 734, 340))
    parts.append(text(842, 230, "DIRECT LINKED SYSTEM LIBRARIES · FEWER IS LIGHTER", size=15, fill=MUTED, weight=700, spacing=1.15))
    x_l, x_r = 880, 1500
    y_max = draw_y_axis(parts, x_l, x_r, 285, 462, [0, 10, 20, 30, 40, 50], lambda v: str(v), size=16)
    centers = [1030, 1172, 1314]
    for (skey, _, _, _), cx in zip(SERIES, centers):
        v = PACK[skey]["linked_libs"]
        bar_w = 82
        bh = v / 52 * (462 - 285)
        parts.append(bar(cx - bar_w / 2, 462 - bh, bar_w, bh, skey, r=9))
        parts.append(text(cx, 462 - bh - 10, str(v), size=21, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 462 + 26, dict((k, l) for k, l, _, _ in SERIES)[skey], size=16.5, fill=TEXT_SOFT, weight=600, anchor="middle"))
    parts.append(text(842, 506, "19 Swift runtime dylibs in the Swift apps → 0 in Blood · 27 vs 41 direct libs (−34%)", size=15, fill=MUTED_DIM, weight=500))
    # bottom package sizes
    parts.append(panel(56, 554, 1488, 330))
    parts.append(text(88, 594, "PACKAGE & BINARY SIZE (MiB) · LOWER IS BETTER", size=15, fill=MUTED, weight=700, spacing=1.15))
    parts += legend(1510, 584, size=14.5, gap=14)
    metrics = [
        ("MAIN BINARY", lambda k: PACK[k]["executable_bytes"] / 1048576),
        ("APP BUNDLE", lambda k: PACK[k]["bundle_kb_du"] / 1048576),
        ("DMG", lambda k: PACK[k]["dmg_bytes"] / 1048576),
        ("UPDATE ZIP", lambda k: PACK[k]["zip_bytes"] / 1048576),
    ]
    for mi, (label, fn) in enumerate(metrics):
        x = 86 + mi * 362
        y = 626
        parts.append(card(x, y, 340, 232))
        parts.append(text(x + 20, y + 30, label, size=14.5, fill=MUTED, weight=700, spacing=1.1))
        vals = {k: fn(k) for k in ("original", "optimized", "blood")}
        vmax = max(vals.values())
        for ri, (skey, sname, color, _) in enumerate(SERIES):
            yy = y + 62 + ri * 50
            parts.append(text(x + 20, yy + 5, "Optimized" if skey == "optimized" else sname, size=14.5, fill=TEXT_SOFT, weight=550))
            bar_w = 156 * vals[skey] / vmax
            parts.append(bar(x + 102, yy - 8, bar_w, 18, skey, r=5))
            parts.append(text(x + 322, yy + 5, f"{vals[skey]:.1f}", size=14.5, fill=TEXT, weight=700, anchor="end"))
        if label == "MAIN BINARY":
            delta = (PACK["blood"]["executable_bytes"] / PACK["optimized"]["executable_bytes"] - 1) * 100
            note = f"{abs(delta):.0f}% smaller main binary"
        elif label == "APP BUNDLE":
            note = "Shaders + CLI dominate both"
        elif label == "DMG":
            note = "Blood 3.6% smaller DMG"
        else:
            note = "Blood ZIP slightly larger"
        parts.append(text(x + 20, y + 213, note, size=13.5, fill=MUTED_DIM, weight=500))
    parts += footer([
        "App-shell medians over 5 launches with model unloaded. Both shells start in the menu bar with no window rendered; Blood was faster on both M1 and M4.",
        "Linked libraries counted from otool -L direct dependencies on the main executable. DMG/ZIP built on M4 with hdiutil UDZO / ditto.",
    ])
    return svg_doc(w, h, "App shell: launch, linking and package size", alt, parts)


def graph_memory() -> str:
    w, h = 1600, 1000
    m1, m4 = SHELL["M1"], SHELL["M4"]
    e1, e4 = ENG["M1"], ENG["M4"]
    title = "Memory: apples to apples at idle"
    subtitle = "Both shells now start menu-bar-only with no window rendered; Blood adds ~9 MB hidden-host overhead and the engine adds workspace"
    alt = ("Memory chart with both apps starting hidden in the menu bar. Idle phys footprint is 18/18/27 MB on M1 and 17.5/17.2/25.8 MB on M4 for original, optimized Swift and Blood; "
           "startup peak is 19/19/28 MB M1 and 18/17/26 MB M4. "
           "Model-loaded engine peak RSS on M1 is 392 MB original, 431 MB optimized Swift, 430 MB Blood. Idle CPU is ~0.001% for all, threads 8–9.")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, "Both start hidden in tray", 292, pill_fill="#132A22", pill_stroke="#2E5E49", pill_color="#D7F5E8")
    # top-left app shell memory
    parts.append(panel(56, 190, 734, 430))
    parts.append(text(88, 230, "APP SHELL MEMORY · PHYS FOOTPRINT (MB) · LOWER IS BETTER", size=14.2, fill=MUTED, weight=700, spacing=1.05))
    parts += legend_inline(396, 260, size=14.5, gap=12)
    x_l, x_r = 118, 758
    y_top, y_bottom = 296, 556
    y_max = draw_y_axis(parts, x_l, x_r, y_top, y_bottom, [0, 10, 20, 30], lambda v: str(v), size=16)
    groups = [
        ("M1 idle", {k: m1[k]["median"]["idle_phys_kb"] / 1024 for k in ("original", "optimized", "blood")}),
        ("M1 peak", {k: m1[k]["median"]["startup_peak_phys_kb"] / 1024 for k in ("original", "optimized", "blood")}),
        ("M4 idle", {k: m4[k]["median"]["idle_phys_kb"] / 1024 for k in ("original", "optimized", "blood")}),
        ("M4 peak", {k: m4[k]["median"]["startup_peak_phys_kb"] / 1024 for k in ("original", "optimized", "blood")}),
    ]
    bw = 36
    for gi, (label, vals) in enumerate(groups):
        cx = 180 + gi * 172
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = vals[skey]
            bx = cx + (j - 1) * 45 - bw / 2
            bh = max(2, v / 32 * (y_bottom - y_top))
            parts.append(bar(bx, y_bottom - bh, bw, bh, skey, r=6))
            parts.append(text(bx + bw / 2, y_bottom - bh - 8, f"{v:.0f}", size=14.5, fill=TEXT, weight=700, anchor="middle"))
        parts.append(text(cx, y_bottom + 25, label, size=15.5, fill=TEXT_SOFT, weight=600, anchor="middle"))
    parts.append(text(88, 604, "Both shells start menu-bar-only; no window is rendered until Settings opens.", size=14.5, fill=MUTED_DIM, weight=500))
    # top-right engine loaded memory
    parts.append(panel(810, 190, 734, 430))
    parts.append(text(842, 230, "ENGINE PEAK RSS WITH MODEL LOADED (MB) · LOWER IS BETTER", size=14.2, fill=MUTED, weight=700, spacing=1.05))
    x_l, x_r = 880, 1500
    y_max = draw_y_axis(parts, x_l, x_r, 296, 520, [0, 100, 200, 300, 400, 500], lambda v: str(v), size=16)
    centers = [1040, 1210]
    for ci, (tag, e) in enumerate([("M1", e1), ("M4", e4)]):
        cx = centers[ci]
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["peak_rss_mb"]
            bx = cx + (j - 1) * 48 - 19
            bh = v / 540 * (520 - 296)
            parts.append(bar(bx, 520 - bh, 38, bh, skey, r=7))
            parts.append(text(bx + 19, 520 - bh - 8, f"{v:.0f}", size=14.5, fill=TEXT, weight=700, anchor="middle"))
        parts.append(text(cx, 550, tag, size=18, fill=TEXT_SOFT, weight=700, anchor="middle"))
    parts.append(text(842, 596, f"~+{e1['optimized']['peak_rss_mb']-e1['original']['peak_rss_mb']:.0f} MB (~{(e1['optimized']['peak_rss_mb']/e1['original']['peak_rss_mb']-1)*100:.0f}%) workspace for optimized kernels on M1; M4 single runs 434 / 460 / 438 MB.", size=14.5, fill=MUTED_DIM, weight=500))
    # bottom full panel cards
    parts.append(panel(56, 644, 1488, 236))
    cards = [
        ("IDLE CPU · M1", "0.001%", f"Original {m1['original']['median']['idle_cpu_pct']:.5f}% · Swift {m1['optimized']['median']['idle_cpu_pct']:.5f}% · Blood {m1['blood']['median']['idle_cpu_pct']:.5f}%", "Effectively zero for all three; no idle polling loop."),
        ("IDLE THREADS · M1", "8–9", f"Original {int(m1['original']['median']['idle_threads'])} · Swift {int(m1['optimized']['median']['idle_threads'])} · Blood {int(m1['blood']['median']['idle_threads'])}", "No meaningful thread reduction: the Swift shell is already light."),
        ("MEMORY TAKEAWAY", "≈ 430 MB", "Loaded peak RSS: original 392 MB vs optimized 431 / 430 MB on M1", "Blood's ~9 MB shell delta is a hidden native window/host, not rendering."),
    ]
    for i, (label, big, sub, note) in enumerate(cards):
        x = 86 + i * 486
        y = 674
        parts.append(card(x, y, 464, 178))
        parts.append(text(x + 22, y + 30, label, size=14.5, fill=MUTED, weight=700, spacing=1.1))
        parts.append(text(x + 22, y + 78, big, size=34, fill=TEXT, weight=800))
        parts.append(text(x + 22, y + 112, sub, size=14.5, fill=TEXT_SOFT, weight=500))
        parts.append(text(x + 22, y + 144, note, size=14, fill=MUTED_DIM, weight=500))
    parts += footer([
        "Phys footprint and lifetime max from proc_pid_rusage; peak RSS from engine_bench getrusage maxrss. Model unloaded for app shell; Kokoro 82M loaded for engine bars.",
        "Both shells start hidden in the menu bar now; Blood creates a native window host but renders nothing until Settings opens.",
        "Earlier window-open Blood run (before the tray-only fix): 47 MB idle / 54 MB peak on M1; 56 / 139 MB on M4.",
    ])
    return svg_doc(w, h, "Memory tradeoffs: app shell and loaded engine", alt, parts)


def graph_overview() -> str:
    w, h = 1600, 1470
    e = ENG["M1"]
    m1, m4 = SHELL["M1"], SHELL["M4"]
    title = "Original → optimized Swift → Blood"
    subtitle = "Talk to Me 0.2.0 · Kokoro 82M + llama.cpp/Metal · four fixed documents · af_heart · speed 1.0 · seed 42 · Apple M1 (AC)"
    alt = ("Four-panel dark benchmark infographic. Headline: 5.7× faster synthesis on Apple M1, 9.4–9.8× realtime, first chunk ready ~6× sooner. "
           "Panel 1 synthesis time drops from 9.25/35.10/103.42/226.29 s original to 1.66/6.19/17.98/39.69 s optimized Swift and 1.60/6.00/17.44/38.52 s Blood. "
           "Panel 2 real-time factor rises from ~1.67× to ~9.4–9.8×. Panel 3 first-chunk latency drops from ~1.07–1.15 s to ~0.18–0.22 s, warm-up 0.80 s to 0.14 s. "
           "Panel 4 app shell launches sooner on Blood (0.093 s vs 0.213–0.226 s), links 27 vs 41 libs, binary 11.5 vs 13.3–13.5 MiB; memory tradeoff: Blood idle 47 MB / peak 54 MB vs ~18 MB Swift.")
    parts = [backdrop(w, h)]
    parts += header(title, subtitle, "Verdict: 5.7× faster TTS · 2.5× faster launch", 470,
                    kicker="TALK TO ME  ·  ORIGINAL vs OPTIMIZED SWIFT vs OPTIMIZED BLOOD", pill_fill="#3A1620", pill_stroke="#6A2838", pill_color="#FFE1E7")

    def section_heading(x, y, title, sub, right=None):
        out = [text(x, y, title, size=25.5, fill=TEXT, weight=750),
               text(x, y + 26, sub, size=15.5, fill=MUTED, weight=500)]
        return out

    # P1 synthesis mini chart
    px, py, pw, ph = 56, 190, 734, 370
    parts.append(panel(px, py, pw, ph))
    parts += section_heading(px + 28, py + 42, "Synthesis time", "seconds · lower is better")
    legend(px + pw - 28, py + 36, size=14.5, gap=14)
    x_l, x_r, y_top, y_bottom = px + 76, px + pw - 28, py + 108, py + 278
    y_max = 250
    for tick in [0, 50, 100, 150, 200, 250]:
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=1.8 if tick == 0 else 1.2))
        parts.append(text(x_l - 12, y + 5, str(tick), size=14, fill=MUTED, weight=500, anchor="end"))
    bw = 26
    for i, doc in enumerate(DOCS):
        key = doc[0]
        cx = x_l + (x_r - x_l) * (i + 0.5) / 4
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["docs"][key]["synth_ms"] / 1000
            bx = cx + (j - 1) * 36 - bw / 2
            bh = max(2, v / y_max * (y_bottom - y_top))
            parts.append(bar(bx, y_bottom - bh, bw, bh, skey, r=5))
            parts.append(text(bx + bw / 2, y_bottom - bh - 7, fmt_compact(v), size=13.2, fill=TEXT, weight=700, anchor="middle"))
        parts.append(text(cx, y_bottom + 22, doc[1], size=17.5, fill=TEXT_SOFT, weight=650, anchor="middle"))
        sp = e["optimized"]["docs"][key]["speedup_vs_original"]
        parts.append(text(cx, y_bottom + 43, f"{sp:.1f}× faster", size=13.5, fill=MUTED_DIM, weight=600, anchor="middle"))

    # P2 RTF + first chunk cards
    px2, py2 = 810, 190
    parts.append(panel(px2, py2, 734, 370))
    parts += section_heading(px2 + 28, py2 + 42, "Real-time factor", "audio seconds per synthesis second · higher is better")
    rtf_avg = {k: sum(e[k]["docs"][d[0]]["rtf"] for d in DOCS) / 4 for k in ("original", "optimized", "blood")}
    # three mini bars
    bx0 = px2 + 46
    bar_max_w = 420
    for i, (skey, label, color, _) in enumerate(SERIES):
        yy = py2 + 122 + i * 64
        parts.append(text(bx0, yy - 10, label, size=16.5, fill=TEXT_SOFT, weight=600))
        parts.append(text(px2 + 686, yy - 10, f"{rtf_avg[skey]:.2f}×", size=21, fill=TEXT, weight=800, anchor="end"))
        bw2 = bar_max_w * rtf_avg[skey] / 10.2
        parts.append(bar(bx0, yy, bw2, 28, skey, r=8))
    parts.append(text(px2 + 28, py2 + 344, "First chunk: ~1.1 s → ~0.18 s · Warm-up: 0.80 s → 0.14 s (5.6–5.8× faster)", size=15.5, fill=MUTED_DIM, weight=550))

    # P3 first chunk mini chart
    px, py = 56, 584
    parts.append(panel(px, py, 734, 370))
    parts += section_heading(px + 28, py + 42, "First sound starts 6× sooner", "first-chunk latency in milliseconds · lower is better")
    x_l, x_r, y_top, y_bottom = px + 76, px + pw - 28, py + 108, py + 284
    y_max = 1250
    for tick in [0, 250, 500, 750, 1000, 1250]:
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=1.8 if tick == 0 else 1.2))
        parts.append(text(x_l - 12, y + 5, str(tick), size=14, fill=MUTED, weight=500, anchor="end"))
    bw3 = 26
    for i, doc in enumerate(DOCS):
        key = doc[0]
        cx = x_l + (x_r - x_l) * (i + 0.5) / 4
        for j, (skey, _, _, _) in enumerate(SERIES):
            v = e[skey]["docs"][key]["first_chunk_ms"]
            bx = cx + (j - 1) * 36 - bw3 / 2
            bh = max(2, v / y_max * (y_bottom - y_top))
            parts.append(bar(bx, y_bottom - bh, bw3, bh, skey, r=5))
            parts.append(text(bx + bw3 / 2, y_bottom - bh - 7, f"{v:.0f}", size=12.8, fill=TEXT, weight=700, anchor="middle"))
        parts.append(text(cx, y_bottom + 22, doc[1], size=17.5, fill=TEXT_SOFT, weight=650, anchor="middle"))
        parts.append(text(cx, y_bottom + 43, doc[3], size=12.5, fill=MUTED_DIM, weight=500, anchor="middle"))

    # P4 app shell + memory
    px2b, py2b = 810, 584
    parts.append(panel(px2b, py2b, 734, 370))
    parts += section_heading(px2b + 28, py2b + 42, "App shell & package", "Swift vs Blood · launch, linking, size and the RAM tradeoff")
    rows = [
        ("Launch · M1", f"{m1['original']['median']['launch_s']:.3f}s", f"{m1['optimized']['median']['launch_s']:.3f}s", f"{m1['blood']['median']['launch_s']:.3f}s"),
        ("Linked libs", str(PACK["original"]["linked_libs"]), str(PACK["optimized"]["linked_libs"]), str(PACK["blood"]["linked_libs"])),
        ("Main binary", f"{PACK['original']['executable_bytes']/1048576:.1f} MB", f"{PACK['optimized']['executable_bytes']/1048576:.1f} MB", f"{PACK['blood']['executable_bytes']/1048576:.1f} MB"),
        ("Bundle", f"{PACK['original']['bundle_kb_du']/1048576:.1f} MB", f"{PACK['optimized']['bundle_kb_du']/1048576:.1f} MB", f"{PACK['blood']['bundle_kb_du']/1048576:.1f} MB"),
        ("Idle phys RAM", f"{m1['original']['median']['idle_phys_kb']/1024:.0f} MB", f"{m1['optimized']['median']['idle_phys_kb']/1024:.0f} MB", f"{m1['blood']['median']['idle_phys_kb']/1024:.0f} MB"),
        ("Startup peak", f"{m1['original']['median']['startup_peak_phys_kb']/1024:.0f} MB", f"{m1['optimized']['median']['startup_peak_phys_kb']/1024:.0f} MB", f"{m1['blood']['median']['startup_peak_phys_kb']/1024:.0f} MB"),
    ]
    col_x = [px2b + 322, px2b + 504, px2b + 686]
    for j, (skey, label, color, _) in enumerate(SERIES):
        tw = len(label) * 13.5 * 0.58
        parts.append(circle(col_x[j] - tw - 10, py2b + 104, 5, fill=color))
        parts.append(text(col_x[j], py2b + 109, label, size=13.5, fill=TEXT_SOFT, weight=600, anchor="end"))
    for ri, row in enumerate(rows):
        yy = py2b + 146 + ri * 33
        parts.append(line(px2b + 28, yy + 10, px2b + 706, yy + 10, stroke=GRID, width=1))
        parts.append(text(px2b + 28, yy, row[0], size=15.5, fill=MUTED, weight=550))
        for j in range(3):
            parts.append(text(col_x[j], yy, row[j + 1], size=15.5, fill=TEXT if j == 2 else TEXT_SOFT, weight=700 if j == 2 else 550, anchor="end"))

    # P5 memory mini panel (full width strip)
    py5 = 978
    parts.append(panel(56, py5, 1488, 250))
    parts += section_heading(84, py5 + 42, "Where the gains did and did not land",
                             "Engine: ~5.7–5.9× faster synthesis + 6× lower first-chunk latency. Shell: 2.5× faster launch, 34% fewer linked libs. Memory: both start hidden in the menu bar.")
    cards = [
        ("TTS ENGINE", "5.7–5.9×", "Same C engine archive in optimized Swift and Blood; vocoder 223.5 s → 35.3–36.5 s on xlarge."),
        ("APP SHELL", "2.5× faster launch", "0.084 s vs 0.209–0.218 s on M1; 27 vs 41 linked libs; 11.5 vs 13.4–13.5 MiB binary."),
        ("MEMORY", "+9 MB idle", "Blood 27 MB vs ~18 MB hidden host overhead; both load the model to ~430 MB."),
    ]
    for i, (label, big, sub) in enumerate(cards):
        x = 86 + i * 486
        y = py5 + 88
        parts.append(card(x, y, 464, 136))
        parts.append(text(x + 20, y + 27, label, size=13.5, fill=MUTED, weight=700, spacing=1.1))
        parts.append(text(x + 20, y + 68, big, size=29, fill=TEXT, weight=800))
        # simple wrap at ~60 chars
        words = sub.split()
        lines, cur = [], ""
        for word in words:
            if len(cur) + len(word) + 1 > 58:
                lines.append(cur); cur = word
            else:
                cur = (cur + " " + word).strip()
        if cur: lines.append(cur)
        for li, ln in enumerate(lines[:2]):
            parts.append(text(x + 20, y + 96 + li * 20, ln, size=13.5, fill=MUTED_DIM, weight=500))

    parts += footer([
        "Methods: M1 3-run medians for small/medium, single run for large/xlarge; exact fixed docs 43/154/457/1,012 words, voice af_heart, seed 42, audio not played.",
        "M4 cool rerun: 261.9 s → 42.1 s optimized / 40.8 s Blood (~6.2–6.4×) after 75 s cooldowns; earlier hot run was 4.7–4.8×; earlier AC capture 7.1×.",
        "App shell: 5 launches per app on M1/M4; both shells start hidden in the menu bar (Blood opens Settings on demand). Full tables in bench/THREE_WAY_REPORT.md.",
    ], y0=1284, size=16.5, line_gap=31)
    return svg_doc(w, h, "Talk to Me three-way performance overview", alt, parts)


def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    outputs = {
        "01-synthesis-time.svg": synthesis_graph("M1"),
        "02-realtime-factor.svg": graph_rtf(),
        "03-first-sound-warmup.svg": graph_first_sound(),
        "04-app-shell-package.svg": graph_app_shell(),
        "05-memory-tradeoffs.svg": graph_memory(),
        "06-m4-battery-synthesis.svg": synthesis_graph("M4"),
        "00-overview.svg": graph_overview(),
    }
    for name, content in outputs.items():
        path = OUT_DIR / name
        path.write_text(content, encoding="utf-8")
        print(f"wrote {path.relative_to(HERE)} ({len(content):,} bytes)")


if __name__ == "__main__":
    main()
