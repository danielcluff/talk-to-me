#!/usr/bin/env python3
"""Run the original / optimized / Blood TTS benchmark trio on fixed documents.

The Zig engine_bench binary and the Blood front-end benchmark both invoke the
same C engine API. This runner interleaves variants per repeat, stores every
raw log, parses the timings, and writes a JSON summary with per-run samples and
medians.

Usage:
  python3 bench/engine_suite.py --tag M4 \
    --variant original=zig-out/compare/original/engine_bench \
    --variant optimized=zig-out/bin/engine_bench \
    --variant blood=zig-out/bin/blood_bench \
    --runs small.md=3 --runs medium.md=3 --runs large.md=1 --runs xlarge.md=1 \
    --out bench/results/threeway/engine_M4.json
"""
import argparse
import json
import pathlib
import re
import subprocess
import time

HERE = pathlib.Path(__file__).resolve().parent
DOCS = HERE / "docs"


def median(xs):
    ys = sorted(x for x in xs if x is not None)
    if not ys:
        return None
    n = len(ys)
    if n % 2:
        return ys[n // 2]
    return (ys[n // 2 - 1] + ys[n // 2]) / 2.0


def duration_s(value, unit):
    v = float(value)
    if unit == "ms":
        return v / 1000.0
    if unit == "us":
        return v / 1_000_000.0
    return v


LOAD_RE = re.compile(r"load:\s*([0-9.]+)\s*(ms|s)\s+warmup:\s*([0-9.]+)\s*(ms|s)\s+peak_rss:\s*([0-9.]+)\s*MB")
PIPE_RE = re.compile(r"pipeline:\s*(.*?)\s+sample_rate:\s*(\d+)\s+channels:\s*(\d+)\s+voice:\s*(.*?)\s+speed:\s*([0-9.]+)")
ROW_RE = re.compile(r"^(\S+\.md)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s*$")


def parse_output(text, variant):
    res = {}
    m = LOAD_RE.search(text)
    if m:
        res["load_s"] = duration_s(m.group(1), m.group(2))
        res["warmup_s"] = duration_s(m.group(3), m.group(4))
        res["peak_rss_mb"] = float(m.group(5))
    m = PIPE_RE.search(text)
    if m:
        res["pipeline"] = m.group(1)
        res["sample_rate"] = int(m.group(2))
        res["channels"] = int(m.group(3))
        res["voice"] = m.group(4)
        res["speed"] = float(m.group(5))
    rows = []
    for line in text.splitlines():
        m = ROW_RE.match(line.strip())
        if m:
            vals = m.groups()
            audio_raw = float(vals[8])
            # Blood bench prints audio duration in ms; Zig engine_bench prints seconds.
            audio_s = audio_raw / 1000.0 if variant == "blood" else audio_raw
            rows.append({
                "doc": vals[0],
                "words": int(vals[1]),
                "chars": int(vals[2]),
                "blocks": int(vals[3]),
                "chunks": int(vals[4]),
                "pipe_us": float(vals[5]),
                "synth_ms": float(vals[6]),
                "first_chunk_ms": float(vals[7]),
                "audio_s": audio_s,
                "rtf": float(vals[9]),
                "prompt_ms": float(vals[10]),
                "gen_ms": float(vals[11]),
                "vocoder_ms": float(vals[12]),
                "rss_mb": float(vals[13]),
            })
    res["rows"] = rows
    return res


def run_one(binary, variant, doc, timeout=900):
    doc_path = str(DOCS / doc)
    cwd = pathlib.Path(binary).resolve().parent
    cmd = [str(pathlib.Path(binary).resolve()), "--voice", "af_heart", "--runs", "1", doc_path]
    t0 = time.monotonic()
    p = subprocess.run(cmd, cwd=str(cwd), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=timeout)
    elapsed = time.monotonic() - t0
    if p.returncode != 0:
        raise RuntimeError(f"{variant} {doc} failed rc={p.returncode}:\n{p.stdout[-2000:]}")
    parsed = parse_output(p.stdout, variant)
    if len(parsed["rows"]) != 1:
        raise RuntimeError(f"{variant} {doc} no table row:\n{p.stdout[-2000:]}")
    return p.stdout, parsed, elapsed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", required=True)
    ap.add_argument("--variant", action="append", required=True, help="label=binary")
    ap.add_argument("--runs", action="append", required=True, help="doc.md=N")
    ap.add_argument("--out", required=True)
    ap.add_argument("--raw-dir", default="")
    args = ap.parse_args()

    variants = []
    for item in args.variant:
        label, path = item.split("=", 1)
        if not pathlib.Path(path).exists():
            raise SystemExit(f"missing binary: {path}")
        variants.append((label, str(pathlib.Path(path).resolve())))
    run_counts = {}
    for item in args.runs:
        doc, n = item.split("=", 1)
        run_counts[doc] = int(n)
    order = [d for d in ["small.md", "medium.md", "large.md", "xlarge.md"] if d in run_counts]

    raw_dir = pathlib.Path(args.raw_dir) if args.raw_dir else HERE / "results" / "threeway" / "raw" / args.tag
    raw_dir.mkdir(parents=True, exist_ok=True)
    result = {
        "tag": args.tag,
        "date": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
        "host": subprocess.check_output(["scutil", "--get", "LocalHostName"], text=True).strip(),
        "os": subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip(),
        "machine": subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
        "variants": {},
        "runs": {},
    }
    for label, _ in variants:
        result["variants"][label] = {"binary": dict(variants)[label]}
    for doc in order:
        result["runs"][doc] = {label: [] for label, _ in variants}
        max_n = run_counts[doc]
        for rep in range(max_n):
            # Rotate order each repetition to spread thermal/load drift across variants.
            idxs = list(range(len(variants)))
            shift = (rep + order.index(doc)) % len(variants)
            idxs = idxs[shift:] + idxs[:shift]
            for idx in idxs:
                label, binary = variants[idx]
                print(f"[{args.tag}] {doc} rep {rep+1}/{max_n} {label}...", flush=True)
                text, parsed, elapsed = run_one(binary, label, doc)
                raw_path = raw_dir / f"{label}_{doc}_{rep+1}.log"
                raw_path.write_text(text)
                sample = {"rep": rep + 1, "wall_s": elapsed, "raw_log": str(raw_path), **parsed}
                result["runs"][doc][label].append(sample)
                row = parsed["rows"][0]
                print(f"  synth={row['synth_ms']:.1f}ms first={row['first_chunk_ms']:.1f}ms rtf={row['rtf']:.2f}x load={parsed.get('load_s', 0):.3f}s", flush=True)

    summary = {"docs": {}}
    for label, _ in variants:
        all_loads = []
        all_warmups = []
        for doc in order:
            samples = result["runs"][doc][label]
            if not samples:
                continue
            for s in samples:
                if "load_s" in s:
                    all_loads.append(s["load_s"])
                if "warmup_s" in s:
                    all_warmups.append(s["warmup_s"])
            rows = [s["rows"][0] for s in samples]
            summary["docs"].setdefault(doc, {})[label] = {
                "n": len(samples),
                "synth_ms_median": median([r["synth_ms"] for r in rows]),
                "synth_ms_samples": [r["synth_ms"] for r in rows],
                "first_chunk_ms_median": median([r["first_chunk_ms"] for r in rows]),
                "rtf_median": median([r["rtf"] for r in rows]),
                "prompt_ms_median": median([r["prompt_ms"] for r in rows]),
                "vocoder_ms_median": median([r["vocoder_ms"] for r in rows]),
                "pipe_us_median": median([r["pipe_us"] for r in rows]),
                "audio_s": rows[0]["audio_s"],
                "rss_mb_median": median([r["rss_mb"] for r in rows]),
                "peak_rss_mb_median": median([s.get("peak_rss_mb") for s in samples if "peak_rss_mb" in s]),
                "run_wall_s_median": median([s["wall_s"] for s in samples]),
            }
        result["variants"][label]["load_s_median"] = median(all_loads)
        result["variants"][label]["load_s_samples"] = all_loads
        result["variants"][label]["warmup_s_median"] = median(all_warmups)
        result["variants"][label]["warmup_s_samples"] = all_warmups
        result["variants"][label]["peak_rss_mb_median"] = median([s.get("peak_rss_mb") for doc in order for s in result["runs"][doc][label] if "peak_rss_mb" in s])
    result["summary"] = summary
    out = pathlib.Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(result, indent=2) + "\n")
    print(f"wrote {out}", flush=True)


if __name__ == "__main__":
    main()
