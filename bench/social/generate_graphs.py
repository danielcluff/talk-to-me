#!/usr/bin/env python3
"""Generate the dark-theme SVG graphs for the initial Blood vs Zig TTS post.

Pure Python standard library. Every number is from the initial front-end
comparison only (Kokoro 82M + llama.cpp/Metal, af_heart, speed 1.0, seed 42).

    python3 bench/social/generate_graphs.py
"""

from __future__ import annotations

import math
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).resolve().parent
OUT_DIR = HERE / "graphs"

# ---------------------------------------------------------------------------
# Palette and type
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
GRID_LOG_MINOR = "#15222F"
AXIS = "#364D67"
ZIG = "#FFB224"
BLOOD = "#FF506E"
ZIG_LIGHT = "#FFC65A"
BLOOD_LIGHT = "#FF738A"

FONT = "Inter, 'SF Pro Display', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif"
MONO = "'SF Mono', ui-monospace, Menlo, Consolas, monospace"

# Initial benchmark data only.
DOCS = [
    {
        "name": "small",
        "words": "43 words",
        "audio": "15.3 s audio",
        "zig_s": "8.32 s",
        "blood_s": "8.05 s",
        "zig_s_short": "8.32",
        "blood_s_short": "8.05",
    },
    {
        "name": "medium",
        "words": "154 words",
        "audio": "58.5 s audio",
        "zig_s": "30.76 s",
        "blood_s": "30.85 s",
        "zig_s_short": "30.76",
        "blood_s_short": "30.85",
    },
    {
        "name": "large",
        "words": "457 words",
        "audio": "172.7 s audio",
        "zig_s": "~95.6 s",
        "blood_s": "~88.2 s",
        "zig_s_short": "~95.6",
        "blood_s_short": "~88.2",
    },
    {
        "name": "xlarge",
        "words": "1,012 words",
        "audio": "377.8 s audio",
        "zig_s": "221.1 s",
        "blood_s": "207.8 s",
        "zig_s_short": "221.1",
        "blood_s_short": "207.8",
    },
]

SYNTH = {
    "small": {"zig": 8.316, "blood": 8.051},
    "medium": {"zig": 30.764, "blood": 30.849},
    "large": {"zig": 95.65, "blood": 88.25},  # mean of paired runs
    "xlarge": {"zig": 221.065, "blood": 207.799},
}

RTF = {
    "small": {"zig": 1.84, "blood": 1.90, "zig_lbl": "1.84×", "blood_lbl": "1.90×"},
    "medium": {"zig": 1.90, "blood": 1.89, "zig_lbl": "1.90×", "blood_lbl": "1.89×"},
    "large": {"zig": 1.80, "blood": 1.95, "zig_lbl": "~1.80×", "blood_lbl": "~1.95×"},
    "xlarge": {"zig": 1.71, "blood": 1.81, "zig_lbl": "1.71×", "blood_lbl": "1.81×"},
}


# ---------------------------------------------------------------------------
# Small SVG helpers
# ---------------------------------------------------------------------------
def n(value: float) -> str:
    """Compact coordinate formatting."""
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


def bar(x: float, y: float, w: float, h: float, *, blood: bool, r: float = 12) -> str:
    fill = "url(#bloodFill)" if blood else "url(#zigFill)"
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
    <stop offset="0" stop-color="#4C1F30" stop-opacity="0.22"/>
    <stop offset="0.66" stop-color="#4C1F30" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="zigFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{ZIG_LIGHT}"/>
    <stop offset="1" stop-color="{ZIG}"/>
  </linearGradient>
  <linearGradient id="bloodFill" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{BLOOD_LIGHT}"/>
    <stop offset="1" stop-color="{BLOOD}"/>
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
        rect(56, y - 15, 10, 17, fill=ZIG, rx=4),
        rect(69, y - 15, 10, 17, fill=BLOOD, rx=4),
        text(
            92,
            y,
            "TALK TO ME  ·  INITIAL BENCHMARK  ·  BLOOD VS ZIG",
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
    items = [("Zig", ZIG), ("Blood", BLOOD)]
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


# ---------------------------------------------------------------------------
# Individual graph 01: synthesis time
# ---------------------------------------------------------------------------
ALT_01 = (
    "Grouped bar chart of synthesis wall time for four Markdown documents. "
    "Zig: 8.32 seconds for small (43 words), 30.76 seconds for medium (154 words), "
    "about 95.6 seconds for large (457 words), and 221.1 seconds for xlarge (1,012 words). "
    "Blood: 8.05, 30.85, about 88.2, and 207.8 seconds. Both scale with length, with no "
    "consistent winner. Small and medium are three-run medians; large is paired single "
    "runs; xlarge is a single run."
)


def graph_synthesis() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        "Synthesis time: same curve, same engine",
        "Four fixed Markdown documents · Kokoro 82M + llama.cpp/Metal · af_heart · speed 1.0 · seed 42",
        "Same C engine · identical chunks",
        318,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "SYNTHESIS WALL TIME (SECONDS) · LOWER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend_right(1510, 226.5)

    x_l, x_r = 150, 1510
    y_top, y_bottom = 272, 772
    y_max = 250

    for tick in range(0, 251, 50):
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2.2 if tick == 0 else 1.5))
        parts.append(text(x_l - 20, y + 7, str(tick), size=21, fill=MUTED, weight=500, anchor="end"))

    bar_w = 86
    for i, doc in enumerate(DOCS):
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOCS)
        for j, series in enumerate(("zig", "blood")):
            val = SYNTH[doc["name"]][series]
            bx = cx + (-50 if j == 0 else 50) - bar_w / 2
            bh = val / y_max * (y_bottom - y_top)
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, blood=(series == "blood"), r=10))
            label = doc["zig_s"] if series == "zig" else doc["blood_s"]
            parts.append(text(bx + bar_w / 2, by - 12, label, size=26.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 814, doc["name"], size=26, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 842, f'{doc["words"]}  ·  {doc["audio"]}', size=18.5, fill=MUTED, weight=500, anchor="middle"))

    parts += footer(
        [
            "Methods: small + medium = 3-run medians · large = paired single runs, mean shown · xlarge = single run.",
            "Same chunk lists and same C engine archive on all 4 docs (llama.cpp + libmtmd + Metal Kokoro) · audio counted, not played.",
        ]
    )
    return svg_doc(w, h, "Synthesis time: same curve, same engine", ALT_01, parts)


# ---------------------------------------------------------------------------
# Individual graph 02: real-time factor
# ---------------------------------------------------------------------------
ALT_02 = (
    "Grouped bar chart of real-time factor for four documents. Zig: 1.84× for small, "
    "1.90× for medium, about 1.80× for large, and 1.71× for xlarge. Blood: 1.90×, 1.89×, "
    "about 1.95×, and 1.81×. All runs land between about 1.7 and 2.0 times faster "
    "than playback, with no consistent winner. A note says session-wide RTF drifted from "
    "about 1.19× to 1.98× from GPU and thermal state, larger than any front-end gap."
)


def graph_rtf() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        "Real-time factor: no consistent winner",
        "RTF = audio seconds ÷ synthesis seconds · ~1.7–2.0× faster than playback overall",
        "Run-to-run RTF drift: 1.19×–1.98×",
        344,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 234, "REAL-TIME FACTOR (× FASTER THAN PLAYBACK) · HIGHER IS BETTER", size=15.5, fill=MUTED, weight=700, spacing=1.4))
    parts += legend_right(1510, 226.5)

    x_l, x_r = 150, 1510
    y_top, y_bottom = 272, 772
    y_max = 2.4

    for tick in (0, 0.5, 1.0, 1.5, 2.0):
        y = y_bottom - tick / y_max * (y_bottom - y_top)
        parts.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2.2 if tick == 0 else 1.5))
        label = "0" if tick == 0 else f"{tick:.1f}"
        parts.append(text(x_l - 20, y + 7, label, size=21, fill=MUTED, weight=500, anchor="end"))

    one_x_y = y_bottom - 1.0 / y_max * (y_bottom - y_top)
    parts.append(line(x_l, one_x_y, x_r, one_x_y, stroke="#6E879F", width=2, dash="7 9", opacity=0.9))

    bar_w = 86
    for i, doc in enumerate(DOCS):
        cx = x_l + (x_r - x_l) * (i + 0.5) / len(DOCS)
        for j, series in enumerate(("zig", "blood")):
            val = RTF[doc["name"]][series]
            bx = cx + (-50 if j == 0 else 50) - bar_w / 2
            bh = val / y_max * (y_bottom - y_top)
            by = y_bottom - bh
            parts.append(bar(bx, by, bar_w, bh, blood=(series == "blood"), r=10))
            label = RTF[doc["name"]][f"{series}_lbl"]
            parts.append(text(bx + bar_w / 2, by - 12, label, size=26.5, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(cx, 814, doc["name"], size=26, fill=TEXT_SOFT, weight=700, anchor="middle"))
        parts.append(text(cx, 842, f'{doc["words"]}  ·  {doc["audio"]}', size=18.5, fill=MUTED, weight=500, anchor="middle"))

    # "1× real time" sits in the gap between the medium and large groups.
    gap_x = x_l + (x_r - x_l) * 2.0 / 4
    parts.append(text(gap_x, one_x_y - 10, "1× real time", size=16, fill="#9BB2C9", weight=600, anchor="middle"))

    parts += footer(
        [
            "Methods: small + medium = 3-run medians · large = paired single runs, mean shown · xlarge = single run.",
            "RTF = audio seconds ÷ synthesis seconds. RTF drifted ≈1.19×–1.98× across the session (GPU/thermal) — larger than any front-end gap.",
        ]
    )
    return svg_doc(w, h, "Real-time factor: no consistent winner", ALT_02, parts)


# ---------------------------------------------------------------------------
# Individual graph 03: front-end overhead (log scale)
# ---------------------------------------------------------------------------
ALT_03 = (
    "Log-scale range chart of front-end text and chunking overhead per document. "
    "Zig ranges from 0.06 to 0.58 milliseconds (60 to 580 microseconds). Blood ranges "
    "from 0.003 to 0.048 milliseconds (3 to 48 microseconds). An annotation says even "
    "the 0.58 millisecond maximum is less than 0.01 percent of the shortest synthesis "
    "run, 8.05 seconds."
)


def graph_overhead() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        "Front-end overhead: microseconds, not seconds",
        "Text + chunk pipeline time per document · log scale · lower is better",
        "Text + chunking only",
        214,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(
        text(
            360,
            234,
            "FRONT-END TIME PER DOCUMENT (MILLISECONDS, LOG SCALE) · LOWER IS BETTER",
            size=15.5,
            fill=MUTED,
            weight=700,
            spacing=1.4,
        )
    )

    ax0, ax1 = 360, 1480
    k = (ax1 - ax0) / 3.0
    grid_top, grid_bottom = 270, 700

    def lx(value: float) -> float:
        return ax0 + (math.log10(value) + 3.0) * k

    # Faint minor log gridlines, then major lines.
    for exp in (-3, -2, -1):
        for m in range(2, 10):
            val = m * (10.0 ** exp)
            x = lx(val)
            parts.append(line(x, grid_top, x, grid_bottom, stroke=GRID_LOG_MINOR, width=1, opacity=0.8))
    for val, top_lbl, sub_lbl in (
        (0.001, "0.001", "1 µs"),
        (0.01, "0.01", "10 µs"),
        (0.1, "0.1", "100 µs"),
        (1.0, "1 ms", "1,000 µs"),
    ):
        x = lx(val)
        parts.append(line(x, grid_top, x, grid_bottom, stroke="#243950", width=1.6))
        parts.append(text(x, 730, top_lbl, size=20, fill=MUTED, weight=600, anchor="middle"))
        parts.append(text(x, 752, sub_lbl, size=15, fill=MUTED_DIM, weight=500, anchor="middle"))

    rows = [
        {
            "key": "zig",
            "name": "Zig",
            "desc": "Talk to Me baseline",
            "color": ZIG,
            "lo": 0.06,
            "hi": 0.58,
            "lo_lbl": "0.06 ms",
            "hi_lbl": "0.58 ms",
            "cy": 392,
        },
        {
            "key": "blood",
            "name": "Blood",
            "desc": "Blood 0.0.24 + C FFI",
            "color": BLOOD,
            "lo": 0.003,
            "hi": 0.048,
            "lo_lbl": "0.003 ms",
            "hi_lbl": "0.048 ms",
            "cy": 574,
        },
    ]
    for row in rows:
        cy = row["cy"]
        x0, x1 = lx(row["lo"]), lx(row["hi"])
        parts.append(circle(98, cy, 7, fill=row["color"]))
        parts.append(text(116, cy + 3, row["name"], size=29, fill=TEXT_SOFT, weight=750))
        parts.append(text(116, cy + 28, row["desc"], size=15.5, fill=MUTED, weight=500))
        parts.append(bar(x0, cy - 28, x1 - x0, 56, blood=(row["key"] == "blood"), r=28))
        for ex, color in ((x0, row["color"]), (x1, row["color"])):
            parts.append(circle(ex, cy, 7.5, fill=PANEL, stroke=color, stroke_width=3.6))
        parts.append(text(x0, cy - 56, row["lo_lbl"], size=25, fill=TEXT, weight=750, anchor="middle"))
        parts.append(text(x1, cy - 56, row["hi_lbl"], size=25, fill=TEXT, weight=750, anchor="middle"))

    parts.append(rect(84, 778, 1432, 64, fill=CARD, rx=16, stroke=CARD_STROKE, stroke_width=1.4))
    parts.append(rect(104, 794, 4, 32, fill="#567490", rx=2))
    parts.append(
        text(
            124,
            817,
            "Even the slowest front end (0.58 ms) is <0.01% of the shortest synthesis run (8.05 s).",
            size=21.5,
            fill=TEXT_SOFT,
            weight=600,
        )
    )

    parts += footer(
        [
            "Front end only: Markdown/chunk pipeline + C FFI bridge. Synthesis takes 8.05–221.1 s per document.",
            "Blood front end: real Blood 0.0.24 implementation + C bridge · identical chunk lists on all 4 docs · audio counted, not played.",
        ]
    )
    return svg_doc(w, h, "Front-end overhead: microseconds, not seconds", ALT_03, parts)


# ---------------------------------------------------------------------------
# Individual graph 04: binary size + at-a-glance method/result cards
# ---------------------------------------------------------------------------
ALT_04 = (
    "Horizontal bar chart of benchmark executable size: Zig 12 megabytes, Blood 7.9 "
    "megabytes, 34 percent smaller and 3.9 megabytes saved. Four cards below note one "
    "shared C engine archive (llama.cpp, libmtmd and Metal Kokoro, about 97 percent "
    "of time), identical chunk lists on all four documents, peak RSS around 400 to "
    "470 megabytes for both, and no meaningful TTS speed gap. A footer says rewriting "
    "the front end does not speed up TTS; the remaining time is the shared Kokoro "
    "engine, so speedups belong in engine and Metal kernels."
)


def fact_card(x: float, y: float, w: float, h: float, main: str, sub: str) -> list[str]:
    return [
        rect(x, y, w, h, fill=CARD, rx=16, stroke=CARD_STROKE, stroke_width=1.4),
        text(x + 24, y + 35, main, size=23.5, fill=TEXT_SOFT, weight=700),
        text(x + 24, y + 64, sub, size=17.5, fill=MUTED, weight=500),
    ]


def graph_size() -> str:
    w, h = 1600, 1000
    parts: list[str] = [backdrop(w, h)]
    parts += header(
        "Smaller binary. Same memory. Same speech.",
        "Benchmark executable size · peak RSS with model loaded · same shared C engine",
        "Peak RSS ≈400–470 MB both",
        266,
    )
    parts.append(panel(56, 190, 1488, 690))
    parts.append(text(150, 232, "BENCHMARK EXECUTABLE SIZE (MB)", size=15.5, fill=MUTED, weight=700, spacing=1.4))

    bar_x = 282
    max_w = 720
    # Zig 12 MB
    parts.append(text(150, 325, "Zig", size=28, fill=TEXT_SOFT, weight=750))
    parts.append(bar(bar_x, 286, max_w, 58, blood=False, r=13))
    parts.append(text(bar_x + max_w + 18, 327, "12 MB", size=30, fill=TEXT, weight=750))
    # Blood 7.9 MB
    blood_w = max_w * 7.9 / 12.0
    parts.append(text(150, 419, "Blood", size=28, fill=TEXT_SOFT, weight=750))
    parts.append(bar(bar_x, 380, blood_w, 58, blood=True, r=13))
    parts.append(text(bar_x + blood_w + 18, 421, "7.9 MB", size=30, fill=TEXT, weight=750))

    # Delta card
    parts.append(rect(1160, 268, 356, 170, fill=CARD, rx=22, stroke=CARD_STROKE, stroke_width=1.5))
    parts.append(text(1188, 304, "EXECUTABLE SIZE", size=14.5, fill=MUTED, weight=700, spacing=1.5))
    parts.append(text(1184, 369, "−34%", size=65, fill=TEXT, weight=800, spacing=-1.5))
    parts.append(text(1189, 406, "smaller · 3.9 MB saved", size=20.5, fill=MUTED, weight=500))

    parts.append(line(84, 468, 1516, 468, stroke="#24374D", width=1.4))
    parts.append(text(86, 506, "AT A GLANCE", size=14.5, fill=MUTED, weight=700, spacing=1.8))

    parts += fact_card(84, 524, 704, 86, "1 shared C engine archive", "llama.cpp + libmtmd + Metal Kokoro; ~97% of synthesis time is the vocoder")
    parts += fact_card(812, 524, 704, 86, "Identical chunk lists", "Zig and Blood emit exactly the same chunks on all 4 documents")
    parts += fact_card(84, 620, 704, 86, "Peak RSS ≈400–470 MB", "both binaries with the model loaded — no memory blow-up")
    parts += fact_card(812, 620, 704, 86, "No meaningful TTS speed gap", "the Blood front end is viable; session drift is larger than any gap")

    # Takeaway band
    parts.append(rect(84, 728, 1432, 126, fill=CARD, rx=18, stroke=CARD_STROKE, stroke_width=1.5))
    parts.append(rect(102, 748, 5, 86, fill=ZIG, rx=2.5))
    parts.append(rect(102, 790, 5, 44, fill=BLOOD, rx=2.5))
    parts.append(text(126, 779, "Rewriting the front end doesn't speed up TTS.", size=25.5, fill=TEXT, weight=750))
    parts.append(
        text(
            126,
            816,
            "~97% is the shared Kokoro engine — speedups belong in engine / Metal kernels, not here.",
            size=20.5,
            fill=MUTED,
            weight=500,
        )
    )

    parts += footer(
        [
            "Benchmark executables only: Zig 12 MB vs Blood 7.9 MB (34% smaller, 3.9 MB saved); both link the same C engine archive.",
            "Peak RSS with model loaded ≈400–470 MB for both · methods: small/medium 3-run medians, large paired single runs, xlarge single run.",
        ]
    )
    return svg_doc(w, h, "Smaller binary. Same memory. Same speech.", ALT_04, parts)


# ---------------------------------------------------------------------------
# Combined 4-panel overview
# ---------------------------------------------------------------------------
ALT_OVERVIEW = (
    "Four-panel dark benchmark infographic comparing Blood 0.0.24 with Zig Talk to Me "
    "for local Kokoro TTS. Panel 1: synthesis time for small, medium, large and xlarge "
    "documents, Zig 8.32, 30.76, about 95.6 and 221.1 seconds versus Blood 8.05, 30.85, "
    "about 88.2 and 207.8 seconds. Panel 2: real-time factor, Zig 1.84, 1.90, about 1.80 "
    "and 1.71 times versus Blood 1.90, 1.89, about 1.95 and 1.81 times, with session "
    "drift of 1.19 to 1.98 times. Panel 3: front-end overhead on a log scale, Zig 0.06 "
    "to 0.58 milliseconds versus Blood 0.003 to 0.048 milliseconds, under 0.01 percent of "
    "synthesis time. Panel 4: executable size 12 megabytes versus 7.9 megabytes, 34 "
    "percent smaller; same C engine, identical chunk lists, peak RSS around 400 to 470 "
    "megabytes for both. Conclusion: front-end rewrite does not speed up TTS; speedups "
    "belong in engine and Metal kernels."
)


def combined_synthesis(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Synthesis time vs document length", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "Wall time in seconds · lower is better", size=15.5, fill=MUTED, weight=500))
    out += legend_right(px + pw - 28, py + 28, size=17, gap=20)

    x_l, x_r = px + 72, px + pw - 28
    y_top, y_bottom = py + 104, py + ph - 100
    y_max = 250
    plot_h = y_bottom - y_top

    for tick in range(0, 251, 50):
        y = y_bottom - tick / y_max * plot_h
        out.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2 if tick == 0 else 1.3))
        out.append(text(x_l - 12, y + 5.5, str(tick), size=15.5, fill=MUTED, weight=500, anchor="end"))

    group_w = (x_r - x_l) / len(DOCS)
    bar_w = 42
    offset = bar_w / 2 + 4.5
    for i, doc in enumerate(DOCS):
        cx = x_l + group_w * (i + 0.5)
        for j, series in enumerate(("zig", "blood")):
            val = SYNTH[doc["name"]][series]
            bx = cx + (-offset if j == 0 else offset) - bar_w / 2
            bh = val / y_max * plot_h
            by = y_bottom - bh
            out.append(bar(bx, by, bar_w, bh, blood=(series == "blood"), r=6))
            label = doc[f"{series}_s_short"]
            out.append(text(bx + bar_w / 2, by - 10, label, size=15.8, fill=TEXT, weight=750, anchor="middle"))
        out.append(text(cx, y_bottom + 38, doc["name"], size=18.5, fill=TEXT_SOFT, weight=700, anchor="middle"))
        out.append(text(cx, y_bottom + 57, doc["words"], size=13.5, fill=MUTED, weight=500, anchor="middle"))
        out.append(text(cx, y_bottom + 75, doc["audio"], size=13.5, fill=MUTED, weight=500, anchor="middle"))
    return out


def combined_rtf(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Real-time factor", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "RTF = audio ÷ synthesis · higher is faster · dashed = 1× real time", size=15.5, fill=MUTED, weight=500))
    out += legend_right(px + pw - 28, py + 28, size=17, gap=20)

    x_l, x_r = px + 72, px + pw - 28
    y_top, y_bottom = py + 104, py + ph - 100
    y_max = 2.4
    plot_h = y_bottom - y_top

    for tick in (0, 0.5, 1.0, 1.5, 2.0):
        y = y_bottom - tick / y_max * plot_h
        out.append(line(x_l, y, x_r, y, stroke=AXIS if tick == 0 else GRID, width=2 if tick == 0 else 1.3))
        label = "0" if tick == 0 else f"{tick:.1f}"
        out.append(text(x_l - 12, y + 5.5, label, size=15.5, fill=MUTED, weight=500, anchor="end"))

    one_x_y = y_bottom - 1.0 / y_max * plot_h
    out.append(line(x_l, one_x_y, x_r, one_x_y, stroke="#6E879F", width=1.8, dash="6 8", opacity=0.9))

    group_w = (x_r - x_l) / len(DOCS)
    bar_w = 42
    offset = bar_w / 2 + 4.5
    for i, doc in enumerate(DOCS):
        cx = x_l + group_w * (i + 0.5)
        for j, series in enumerate(("zig", "blood")):
            val = RTF[doc["name"]][series]
            bx = cx + (-offset if j == 0 else offset) - bar_w / 2
            bh = val / y_max * plot_h
            by = y_bottom - bh
            out.append(bar(bx, by, bar_w, bh, blood=(series == "blood"), r=6))
            label = RTF[doc["name"]][f"{series}_lbl"]
            out.append(text(bx + bar_w / 2, by - 10, label, size=15, fill=TEXT, weight=750, anchor="middle"))
        out.append(text(cx, y_bottom + 39, doc["name"], size=18.5, fill=TEXT_SOFT, weight=700, anchor="middle"))
        out.append(text(cx, y_bottom + 62, doc["audio"], size=13.5, fill=MUTED, weight=500, anchor="middle"))
    return out


def combined_overhead(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Front-end overhead: a rounding error", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "Text + chunk pipeline per doc · milliseconds, log scale", size=15.5, fill=MUTED, weight=500))

    ax0, ax1 = px + 170, px + pw - 28
    k = (ax1 - ax0) / 3.0
    grid_top, grid_bottom = py + 114, py + 342

    def lx(value: float) -> float:
        return ax0 + (math.log10(value) + 3.0) * k

    for exp in (-3, -2, -1):
        for m in range(2, 10):
            x = lx(m * (10.0 ** exp))
            out.append(line(x, grid_top, x, grid_bottom, stroke=GRID_LOG_MINOR, width=0.9, opacity=0.75))
    for val, top_lbl, sub_lbl in (
        (0.001, "0.001", "1 µs"),
        (0.01, "0.01", "10 µs"),
        (0.1, "0.1", "100 µs"),
        (1.0, "1 ms", "1,000 µs"),
    ):
        x = lx(val)
        out.append(line(x, grid_top, x, grid_bottom, stroke="#243950", width=1.3))
        out.append(text(x, grid_bottom + 30, top_lbl, size=14.5, fill=MUTED, weight=600, anchor="middle"))
        out.append(text(x, grid_bottom + 50, sub_lbl, size=12, fill=MUTED_DIM, weight=500, anchor="middle"))

    rows = [
        ("Zig", "Talk to Me baseline", ZIG, False, 0.06, 0.58, "0.06 ms", "0.58 ms", py + 186),
        ("Blood", "Blood 0.0.24", BLOOD, True, 0.003, 0.048, "0.003 ms", "0.048 ms", py + 288),
    ]
    for name, desc, color, is_blood, lo, hi, lo_lbl, hi_lbl, cy in rows:
        x0, x1 = lx(lo), lx(hi)
        out.append(circle(px + 42, cy, 5.5, fill=color))
        out.append(text(px + 56, cy + 2, name, size=21.5, fill=TEXT_SOFT, weight=750))
        out.append(text(px + 56, cy + 21, desc, size=13, fill=MUTED, weight=500))
        out.append(bar(x0, cy - 25, x1 - x0, 50, blood=is_blood, r=25))
        for ex in (x0, x1):
            out.append(circle(ex, cy, 6, fill=PANEL, stroke=color, stroke_width=3))
        out.append(text(x0, cy - 47, lo_lbl, size=21, fill=TEXT, weight=750, anchor="middle"))
        out.append(text(x1, cy - 47, hi_lbl, size=21, fill=TEXT, weight=750, anchor="middle"))

    out.append(rect(px + 28, py + 404, pw - 56, 58, fill=CARD, rx=14, stroke=CARD_STROKE, stroke_width=1.3))
    out.append(rect(px + 44, py + 419, 3.5, 28, fill="#567490", rx=1.75))
    out.append(
        text(
            px + 58,
            py + 439,
            "Max 0.58 ms is <0.01% of the shortest synthesis run (8.05 s).",
            size=16.5,
            fill=TEXT_SOFT,
            weight=600,
        )
    )
    return out


def combined_size(px: float, py: float, pw: float, ph: float) -> list[str]:
    out: list[str] = []
    out.append(text(px + 28, py + 39, "Smaller binary, same memory", size=24, fill=TEXT, weight=750, spacing=-0.3))
    out.append(text(px + 28, py + 62, "Executable size · peak RSS with model loaded", size=15.5, fill=MUTED, weight=500))

    out.append(text(px + 28, py + 88, "BENCHMARK EXECUTABLE", size=12.5, fill=MUTED, weight=700, spacing=1.4))

    bar_x = px + 88
    max_w = 410
    # Zig
    out.append(text(px + 28, py + 124, "Zig", size=19.5, fill=TEXT_SOFT, weight=700))
    out.append(bar(bar_x, py + 101, max_w, 31, blood=False, r=9))
    out.append(text(bar_x + max_w + 12, py + 123, "12 MB", size=19.5, fill=TEXT, weight=750))
    # Blood
    blood_w = max_w * 7.9 / 12.0
    out.append(text(px + 28, py + 166, "Blood", size=19.5, fill=TEXT_SOFT, weight=700))
    out.append(bar(bar_x, py + 143, blood_w, 31, blood=True, r=9))
    out.append(text(bar_x + blood_w + 12, py + 165, "7.9 MB", size=19.5, fill=TEXT, weight=750))

    # Delta chip
    chip_x, chip_w = px + pw - 148, 120
    out.append(rect(chip_x, py + 101, chip_w, 73, fill=CARD, rx=16, stroke=CARD_STROKE, stroke_width=1.3))
    out.append(text(chip_x + chip_w / 2, py + 138, "−34%", size=27, fill=TEXT, weight=800, anchor="middle", spacing=-0.6))
    out.append(text(chip_x + chip_w / 2, py + 159, "smaller", size=12.5, fill=MUTED, weight=600, anchor="middle"))

    out.append(line(px + 28, py + 188, px + pw - 28, py + 188, stroke="#24374D", width=1.2))

    cards = [
        (px + 28, py + 202, "1 shared C engine archive", "llama.cpp + libmtmd + Metal Kokoro"),
        (px + 373, py + 202, "Identical chunk lists", "verified on all 4 documents"),
        (px + 28, py + 286, "Peak RSS ≈400–470 MB", "both binaries, model loaded"),
        (px + 373, py + 286, "No meaningful speed gap", "RTF drift > any front-end gain"),
    ]
    cw, ch = 331, 76
    for cx, cy, main, sub in cards:
        out.append(rect(cx, cy, cw, ch, fill=CARD, rx=13, stroke=CARD_STROKE, stroke_width=1.2))
        out.append(text(cx + 17, cy + 30, main, size=18, fill=TEXT_SOFT, weight=700))
        out.append(text(cx + 17, cy + 53, sub, size=13.8, fill=MUTED, weight=500))

    # Takeaway band
    by = py + 386
    out.append(rect(px + 28, by, pw - 56, 80, fill=CARD, rx=14, stroke=CARD_STROKE, stroke_width=1.3))
    out.append(rect(px + 42, by + 15, 4, 28, fill=ZIG, rx=2))
    out.append(rect(px + 42, by + 45, 4, 19, fill=BLOOD, rx=2))
    out.append(text(px + 58, by + 30, "Front-end rewrite ≠ TTS speedup.", size=19.5, fill=TEXT, weight=750))
    out.append(text(px + 58, by + 55, "~97% is the shared Kokoro engine; speedups belong in its kernels.", size=15.2, fill=MUTED, weight=500))
    return out


def graph_overview() -> str:
    w, h = 1600, 1380
    parts: list[str] = [backdrop(w, h)]

    parts += kicker(48)
    parts.append(text(56, 112, "Same TTS engine. Different front end.", size=55, fill=TEXT, weight=800, spacing=-1.5))
    parts.append(
        text(
            56,
            155,
            "Blood 0.0.24 vs Zig Talk to Me baseline · initial benchmark · Kokoro 82M + llama.cpp/Metal · af_heart · speed 1.0 · seed 42",
            size=20.5,
            fill=MUTED,
            weight=500,
        )
    )

    # Verdict card, top-right.
    vx, vy, vw, vh = 1156, 24, 388, 86
    parts.append(rect(vx, vy, vw, vh, fill="#121D29", rx=20, stroke="#2A3F56", stroke_width=1.4))
    parts.append(rect(vx, vy + 16, 4, vh - 32, fill=ZIG, rx=2))
    parts.append(rect(vx, vy + 44, 4, vh - 60, fill=BLOOD, rx=2))
    parts.append(text(vx + 24, vy + 28, "VERDICT", size=12.5, fill=MUTED, weight=700, spacing=1.8))
    parts.append(text(vx + 24, vy + 60, "No meaningful TTS speed gap", size=22.5, fill=TEXT, weight=750, spacing=-0.2))

    # Row 1
    p1x, p1y, pw, ph1 = 56, 184, 732, 548
    p2x = p1x + pw + 24
    parts.append(panel(p1x, p1y, pw, ph1, rx=24))
    parts += combined_synthesis(p1x, p1y, pw, ph1)
    parts.append(panel(p2x, p1y, pw, ph1, rx=24))
    parts += combined_rtf(p2x, p1y, pw, ph1)

    # Row 2
    p3y, ph2 = 756, 484
    parts.append(panel(p1x, p3y, pw, ph2, rx=24))
    parts += combined_overhead(p1x, p3y, pw, ph2)
    parts.append(panel(p2x, p3y, pw, ph2, rx=24))
    parts += combined_size(p2x, p3y, pw, ph2)

    # Footer
    parts.append(line(56, 1268, 1544, 1268, stroke="#213247", width=1.3))
    footer_lines = [
        "Methods: small + medium = 3-run medians · large = paired single runs (mean) · xlarge = single run. Both binaries link the same C engine archive and produce identical chunk lists.",
        "Caveat: run-to-run RTF drifted ≈1.19×–1.98× across the session (GPU/thermal), larger than any front-end gap. Initial front-end-only comparison: no engine/kernel changes.",
        "Context: Blood Hex's transcription gains live in transcribe.cpp / Metal kernels — the same layer TTS speedups would need to target.",
    ]
    for i, item in enumerate(footer_lines):
        parts.append(text(56, 1298 + i * 25, item, size=15.5, fill=MUTED_DIM, weight=500))

    return svg_doc(w, h, "Same TTS engine. Different front end. — Blood vs Zig initial benchmark", ALT_OVERVIEW, parts)


# ---------------------------------------------------------------------------
# Entrypoint
# ---------------------------------------------------------------------------
def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    outputs = {
        "01-synthesis-time.svg": graph_synthesis(),
        "02-real-time-factor.svg": graph_rtf(),
        "03-frontend-overhead.svg": graph_overhead(),
        "04-binary-size-and-method.svg": graph_size(),
        "00-overview.svg": graph_overview(),
    }
    for name, content in outputs.items():
        path = OUT_DIR / name
        path.write_text(content, encoding="utf-8")
        print(f"wrote {path.relative_to(HERE)} ({len(content):,} bytes)")


if __name__ == "__main__":
    main()
