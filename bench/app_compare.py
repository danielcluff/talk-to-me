#!/usr/bin/env python3
"""Compare the Swift and Blood macOS app shells on one machine.

Measures, for each app, sequentially:
  * launch to /v1/health ready (seconds)
  * idle RSS after settling (MB)
  * idle CPU over an 8 s window (%)
  * executable and bundle size on disk

Both apps use the same core/engine libraries; this measures the app shell and
startup behavior. Requires a GUI login session (uses `open -n`).

Usage:
  python3 bench/app_compare.py \
      --swift /path/to/TalkToMeSwift.app \
      --blood /path/to/TalkToMe.app \
      --out bench/results/app_compare_M4.json
"""
import argparse
import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request


def sh(cmd, timeout=10):
    return subprocess.check_output(cmd, text=True, timeout=timeout).strip()


CPU_HELPER = None
CPU_HELPER_DIR = None


def build_cpu_helper():
    """Compile a tiny proc_pid_rusage reader for nanosecond CPU time (falls back to ps)."""
    global CPU_HELPER, CPU_HELPER_DIR
    src = r"""
#include <libproc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    if (argc < 2) return 2;
    pid_t pid = (pid_t)atoi(argv[1]);
    struct rusage_info_v4 info;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) return 3;
    printf("%llu\n", (unsigned long long)(info.ri_user_time + info.ri_system_time));
    return 0;
}
"""
    try:
        d = tempfile.mkdtemp(prefix="talktome-bench-bin-")
        cfile = pathlib.Path(d) / "cputime_ns.c"
        out = pathlib.Path(d) / "cputime_ns"
        cfile.write_text(src)
        subprocess.run(["clang", "-O2", str(cfile), "-o", str(out)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        CPU_HELPER = str(out)
        CPU_HELPER_DIR = d
    except Exception:
        CPU_HELPER = None


def parse_cputime(text):
    parts = text.strip().split(":")
    total = 0.0
    for part in parts:
        total = total * 60.0 + float(part)
    return total


def process_rss_kb(pid):
    return int(sh(["ps", "-p", str(pid), "-o", "rss="]).strip())


def process_cputime_s(pid):
    if CPU_HELPER:
        try:
            ns = int(sh([CPU_HELPER, str(pid)]).strip())
            return ns / 1_000_000_000.0
        except Exception:
            pass
    return parse_cputime(sh(["ps", "-p", str(pid), "-o", "cputime="]).strip())


def pid_for_binary(binary_path):
    out = sh(["pgrep", "-f", binary_path])
    for line in out.splitlines():
        line = line.strip()
        if line.isdigit():
            return int(line)
    return 0


def kill_pid(pid):
    if not pid:
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return
        time.sleep(0.05)
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    time.sleep(0.2)


def health_ok(port):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/health", timeout=0.25) as r:
            if r.status != 200:
                return False
            data = json.loads(r.read())
            return bool(data.get("ok"))
    except Exception:
        return False


def make_home(app_path, port, models_src):
    home = pathlib.Path(tempfile.mkdtemp(prefix="talktome-bench-"))
    support = home / "Library" / "Application Support" / "TalkToMe"
    support.mkdir(parents=True, exist_ok=True)
    if models_src and models_src.exists():
        os.symlink(models_src, support / "models")
    settings = {
        "model": "kokoro",
        "voice": "",
        "speed": 1.0,
        "port": port,
        "idle_unload_minutes": 15,
        "code_blocks": "announce",
        "tables": "announce",
        "dedupe_seconds": 30,
        "end_notice": True,
        "end_notice_minutes": 10,
        "sources": {},
        "paired_origins": [],
        "dictionary": [],
        "briefing": {"enabled": False, "listen": True, "recognizer": "apple"},
    }
    (support / "settings.json").write_text(json.dumps(settings, indent=2))
    return home


def run_trial(app_path, port, models_src, settle_s, measure_s):
    binary = str(pathlib.Path(app_path) / "Contents" / "MacOS" / "TalkToMe")
    home = make_home(app_path, port, models_src)
    env = dict(os.environ)
    env["HOME"] = str(home)
    log = open(pathlib.Path(home) / "open.log", "w")
    t0 = time.monotonic()
    proc = subprocess.Popen(
        ["open", "-n", "-a", app_path, "--env", f"HOME={home}",
         "--stdout", "/dev/null", "--stderr", "/dev/null"],
        stdout=log, stderr=log, env=env,
    )
    proc.wait(timeout=10)
    launch = None
    pid = 0
    deadline = time.monotonic() + 15.0
    while time.monotonic() < deadline:
        if health_ok(port):
            launch = time.monotonic() - t0
            break
        time.sleep(0.005)
    if launch is None:
        log.close()
        raise RuntimeError(f"{app_path}: did not become healthy on port {port}")
    pid = pid_for_binary(binary)
    if not pid:
        time.sleep(0.2)
        pid = pid_for_binary(binary)
    if not pid:
        raise RuntimeError(f"{app_path}: health is up but pid for {binary} not found")
    time.sleep(settle_s)
    rss_1 = process_rss_kb(pid)
    cpu_1 = process_cputime_s(pid)
    t_cpu = time.monotonic()
    time.sleep(measure_s)
    cpu_2 = process_cputime_s(pid)
    t_end = time.monotonic()
    rss_2 = process_rss_kb(pid)
    idle_cpu = ((cpu_2 - cpu_1) / max(0.001, t_end - t_cpu)) * 100.0
    kill_pid(pid)
    # Wait for the HTTP port to disappear before the next app launch.
    port_deadline = time.monotonic() + 5.0
    while time.monotonic() < port_deadline and health_ok(port):
        time.sleep(0.05)
    log.close()
    shutil.rmtree(home, ignore_errors=True)
    return {
        "launch_s": launch,
        "idle_rss_kb": rss_2,
        "rss_after_settle_kb": rss_1,
        "idle_cpu_pct": idle_cpu,
        "pid": pid,
    }


def median(xs):
    ys = sorted(xs)
    n = len(ys)
    if n == 0:
        return 0.0
    if n % 2:
        return ys[n // 2]
    return (ys[n // 2 - 1] + ys[n // 2]) / 2.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--swift", required=True)
    ap.add_argument("--blood", required=True)
    ap.add_argument("--label", default=os.uname().nodename)
    ap.add_argument("--port", type=int, default=9947)
    ap.add_argument("--trials", type=int, default=3)
    ap.add_argument("--settle", type=float, default=3.0)
    ap.add_argument("--measure", type=float, default=8.0)
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    build_cpu_helper()
    models_src = pathlib.Path.home() / "Library" / "Application Support" / "TalkToMe" / "models"
    apps = [("swift", args.swift), ("blood", args.blood)]
    results = {
        "label": args.label,
        "date": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
        "os": sh(["sw_vers", "-productVersion"]),
        "machine": sh(["sysctl", "-n", "machdep.cpu.brand_string"]),
        "trials": args.trials,
        "settle_s": args.settle,
        "measure_s": args.measure,
        "apps": {},
    }
    for key, path in apps:
        app = pathlib.Path(path).resolve()
        binary = app / "Contents" / "MacOS" / "TalkToMe"
        if not binary.exists():
            raise SystemExit(f"missing executable: {binary}")
        # Warm-up launch, not counted.
        run_trial(str(app), args.port, models_src, args.settle, 1.0)
        samples = []
        for i in range(args.trials):
            s = run_trial(str(app), args.port, models_src, args.settle, args.measure)
            samples.append(s)
            print(f"{key} trial {i+1}/{args.trials}: launch={s['launch_s']:.3f}s "
                  f"rss={s['idle_rss_kb']/1024:.1f}MB idle_cpu={s['idle_cpu_pct']:.2f}%",
                  flush=True)
        results["apps"][key] = {
            "path": str(app),
            "executable_bytes": binary.stat().st_size,
            "bundle_bytes": int(sh(["du", "-sk", str(app)]).split()[0]) * 1024,
            "samples": samples,
            "median": {
                "launch_s": median([s["launch_s"] for s in samples]),
                "idle_rss_kb": median([s["idle_rss_kb"] for s in samples]),
                "idle_cpu_pct": median([s["idle_cpu_pct"] for s in samples]),
            },
        }
    results["cpu_time_source"] = "proc_pid_rusage_ns" if CPU_HELPER else "ps_cputime"
    print(json.dumps(results, indent=2))
    if args.out:
        pathlib.Path(args.out).write_text(json.dumps(results, indent=2) + "\n")
    if CPU_HELPER_DIR:
        shutil.rmtree(CPU_HELPER_DIR, ignore_errors=True)


if __name__ == "__main__":
    main()
