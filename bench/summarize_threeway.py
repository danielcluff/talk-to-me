#!/usr/bin/env python3
"""Combine the fresh three-way benchmark logs into summary.json for the report/graphs.

Selections are explicit so noisy/thermal-contaminated samples can be excluded
with a clear trail:
  M1 medium: clean reruns after the metadata/XProtect load spike (clean_* logs)
  M4 medium: first interleaved block (rep 1 logs) before the Air throttled
  M4 xlarge: original uses the rerun; optimized/Blood use all three fresh samples
"""
import json
import pathlib
import statistics as st
import sys

ROOT = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from engine_suite import parse_output  # noqa: E402

T = ROOT / "results" / "threeway"
RAW = T / "raw"
VARIANTS = ["original", "optimized", "blood"]
DOCS = {"small.md": 15.325, "medium.md": 58.475, "large.md": 172.700, "xlarge.md": 377.775}


def one(tag, variant, pattern):
    p = RAW / tag / pattern.format(variant=variant)
    if not p.exists():
        raise SystemExit(f"missing log {p}")
    return p


def parse(paths, variant):
    rows = []
    for p in paths:
        parsed = parse_output(p.read_text(), variant)
        r = parsed["rows"][0]
        r["load_s"] = parsed["load_s"]
        r["warmup_s"] = parsed["warmup_s"]
        r["peak_rss_mb"] = parsed["peak_rss_mb"]
        r["raw_log"] = str(p.relative_to(ROOT.parent))
        rows.append(r)
    return rows


def summarize(paths_by_doc, variant):
    docs = {}
    all_load, all_warm = [], []
    for doc, paths in paths_by_doc.items():
        rows = parse(paths, variant)
        for r in rows:
            all_load.append(r["load_s"])
            all_warm.append(r["warmup_s"])
        def med(k):
            return st.median([r[k] for r in rows])
        docs[doc] = {
            "n": len(rows),
            "audio_s": DOCS[doc],
            "synth_ms": med("synth_ms"),
            "synth_ms_min": min(r["synth_ms"] for r in rows),
            "synth_ms_max": max(r["synth_ms"] for r in rows),
            "first_chunk_ms": med("first_chunk_ms"),
            "rtf": med("rtf"),
            "prompt_ms": med("prompt_ms"),
            "vocoder_ms": med("vocoder_ms"),
            "rss_mb": med("rss_mb"),
            "peak_rss_mb": med("peak_rss_mb"),
            "pipe_us": med("pipe_us"),
            "logs": [r["raw_log"] for r in rows],
        }
    return {
        "docs": docs,
        "total_synth_ms": sum(d["synth_ms"] for d in docs.values()),
        "model_load_s": st.median(all_load),
        "warmup_s": st.median(all_warm),
        "peak_rss_mb": st.median([d["peak_rss_mb"] for d in docs.values()]),
    }


m1_paths = {
    "original": {
        "small.md": sorted((RAW / "M1").glob("original_small.md_*.log")),
        "medium.md": [one("M1", "original", "clean_{variant}_medium.md.log")],
        "large.md": [one("M1", "original", "{variant}_large.md_1.log")],
        "xlarge.md": [one("M1", "original", "{variant}_xlarge.md_1.log")],
    },
    "optimized": {
        "small.md": sorted((RAW / "M1").glob("optimized_small.md_*.log")),
        "medium.md": [one("M1", "optimized", "clean_{variant}_medium.md.log")],
        "large.md": [one("M1", "optimized", "{variant}_large.md_1.log")],
        "xlarge.md": [one("M1", "optimized", "{variant}_xlarge.md_1.log")],
    },
    "blood": {
        "small.md": sorted((RAW / "M1").glob("blood_small.md_*.log")),
        "medium.md": [one("M1", "blood", "clean_{variant}_medium.md.log")],
        "large.md": [one("M1", "blood", "{variant}_large.md_1.log")],
        "xlarge.md": [one("M1", "blood", "{variant}_xlarge.md_1.log")],
    },
}
m4_paths = {
    "original": {
        doc: [RAW / "M4_cool" / f"original_{doc}.log"] for doc in ("small.md", "medium.md", "large.md", "xlarge.md")
    },
    "optimized": {
        doc: [RAW / "M4_cool" / f"optimized_{doc}.log"] for doc in ("small.md", "medium.md", "large.md", "xlarge.md")
    },
    "blood": {
        doc: [RAW / "M4_cool" / f"blood_{doc}.log"] for doc in ("small.md", "medium.md", "large.md", "xlarge.md")
    },
}

engine = {}
for tag, paths in [("M1", m1_paths), ("M4", m4_paths)]:
    engine[tag] = {}
    for variant in VARIANTS:
        s = summarize(paths[variant], variant)
        orig = None
        if variant != "original":
            # fill speedup later
            pass
        engine[tag][variant] = s
    for variant in ["optimized", "blood"]:
        for doc in DOCS:
            base = engine[tag]["original"]["docs"][doc]["synth_ms"]
            val = engine[tag][variant]["docs"][doc]["synth_ms"]
            engine[tag][variant]["docs"][doc]["speedup_vs_original"] = base / val
        engine[tag][variant]["total_speedup_vs_original"] = (
            engine[tag]["original"]["total_synth_ms"] / engine[tag][variant]["total_synth_ms"]
        )

app_shell = {}
for tag in ["M1", "M4"]:
    d = json.load(open(T / f"app_{tag}.json"))
    shell = {}
    for label, v in d["apps"].items():
        shell[label] = {
            "path": v["path"],
            "executable_bytes": v["executable_bytes"],
            "bundle_bytes": v["bundle_bytes"],
            "samples": v["samples"],
            "median": v["median"],
        }
    app_shell[tag] = shell

packaging = json.load(open(T / "packaging_M4.json"))

out = {
    "meta": {
        "description": "Original (Swift shell + pre-optimization engine) vs optimized Swift vs optimized Blood, Talk to Me 0.2.0, Kokoro-82M (af_heart, speed 1.0, seed 42)",
        "date": "2026-12-27",
        "M1": {"machine": "Apple M1", "os": "27.2.1", "power": "AC, 100%"},
        "M4": {"machine": "Apple M4", "os": "15.7.7", "power": "Battery, 36-41% discharging", "note": "cool rerun after 75 s cooldowns between variants; fanless Air; single run per doc; earlier hot run saved under previous_hot_run"},
    },
    "engine": engine,
    "app_shell": app_shell,
    "packaging_M4": packaging,
    "historical_M4": {
        "source": "bench/results/M4_baseline.txt and M4_optimized.txt (earlier AC capture)",
        "original_total_s": 338.7,
        "optimized_total_s": 47.8,
        "total_speedup": 7.09,
        "docs_ms": {
            "small.md": {"original": 6725.0, "optimized": 1064.6},
            "medium.md": {"original": 28145.5, "optimized": 3965.5},
            "large.md": {"original": 97693.2, "optimized": 13001.5},
            "xlarge.md": {"original": 206156.7, "optimized": 29756.6},
        },
    },
}
prev = T / "summary_before_cool_and_tray.json"
if prev.exists():
    pd = json.load(open(prev))
    out["previous_hot_run"] = {
        "note": "Earlier M4 run before cooldowns, when the fanless Air was hot and active apps were loading the machine; Blood also opened its main window at launch then.",
        "engine_M4": pd["engine"]["M4"],
        "app_shell_M4": pd["app_shell"]["M4"],
    }
(T / "summary.json").write_text(json.dumps(out, indent=2) + "\n")
print("wrote", T / "summary.json")

for tag in ["M1", "M4"]:
    print(f"== {tag}")
    for var in VARIANTS:
        e = engine[tag][var]
        print(var, "load", round(e["model_load_s"], 3), "warm", round(e["warmup_s"], 3),
              "total_s", round(e["total_synth_ms"] / 1000, 2),
              "speedup", round(e.get("total_speedup_vs_original", 1), 2),
              "docs", {d: round(v["synth_ms"], 1) for d, v in e["docs"].items()})
