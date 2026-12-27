#!/usr/bin/env python3
"""Measure and compare native macOS app shells (original, optimized, Blood).

Each app gets an isolated temporary HOME with its settings symlinked to the
installed Kokoro model, runs sequentially on the same localhost port, and is
measured for launch-to-health, idle CPU/RSS/phys footprint, startup peak phys
footprint and idle thread count. CPU time is read in nanoseconds through
proc_pid_rusage; memory and threads come from proc_pid_rusage/proc_pidinfo.

Usage:
  python3 bench/app_shell_bench.py \
      --app original=zig-out/compare/TalkToMeOriginal.app \
      --app optimized=zig-out/compare/TalkToMeSwift.app \
      --app blood=zig-out/TalkToMe.app \
      --label M4 --out bench/results/threeway/app_M4.json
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

PIDSTAT = None
PIDSTAT_DIR = None

PIDSTAT_SRC = r"""
#include <libproc.h>
#include <sys/proc_info.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    if (argc < 2) return 2;
    pid_t pid = (pid_t)atoi(argv[1]);
    struct rusage_info_v4 ri;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) return 3;
    struct proc_taskinfo ti;
    int tr = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sizeof(ti));
    printf("{\"cpu_ns\":%llu,\"resident_bytes\":%llu,\"phys_bytes\":%llu,"
           "\"lifetime_max_phys_bytes\":%llu,\"interval_max_phys_bytes\":%llu,"
           "\"threads\":%d}\n",
        (unsigned long long)(ri.ri_user_time + ri.ri_system_time),
        (unsigned long long)ri.ri_resident_size,
        (unsigned long long)ri.ri_phys_footprint,
        (unsigned long long)ri.ri_lifetime_max_phys_footprint,
        (unsigned long long)ri.ri_interval_max_phys_footprint,
        tr == (int)sizeof(ti) ? ti.pti_threadnum : -1);
    return 0;
}
"""


def sh(cmd, timeout=15):
    return subprocess.check_output(cmd, text=True, timeout=timeout).strip()


def build_pidstat():
    global PIDSTAT, PIDSTAT_DIR
    try:
        d = tempfile.mkdtemp(prefix="talktome-pidstat-")
        c = pathlib.Path(d) / "pidstat.c"
        out = pathlib.Path(d) / "pidstat"
        c.write_text(PIDSTAT_SRC)
        subprocess.run(["clang", "-O2", str(c), "-o", str(out)], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        PIDSTAT = str(out)
        PIDSTAT_DIR = d
    except Exception:
        PIDSTAT = None


def pidstat(pid):
    if not PIDSTAT:
        raise RuntimeError("pidstat helper unavailable")
    return json.loads(sh([PIDSTAT, str(pid)]))


def health_ok(port):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/health", timeout=0.25) as r:
            if r.status != 200:
                return False
            return bool(json.loads(r.read()).get("ok"))
    except Exception:
        return False


def pid_for_binary(binary):
    try:
        out = sh(["pgrep", "-f", str(binary)])
    except Exception:
        return 0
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


def make_home(port, models_src):
    home = pathlib.Path(tempfile.mkdtemp(prefix="talktome-shell-"))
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
    app = pathlib.Path(app_path).resolve()
    binary = app / "Contents" / "MacOS" / "TalkToMe"
    home = make_home(port, models_src)
    env = dict(os.environ)
    env["HOME"] = str(home)
    log = open(pathlib.Path(home) / "open.log", "w")
    t0 = time.monotonic()
    proc = subprocess.Popen(
        ["open", "-n", "-a", str(app), "--env", f"HOME={home}",
         "--stdout", "/dev/null", "--stderr", "/dev/null"],
        stdout=log, stderr=log, env=env,
    )
    proc.wait(timeout=10)
    launch = None
    deadline = time.monotonic() + 15.0
    while time.monotonic() < deadline:
        if health_ok(port):
            launch = time.monotonic() - t0
            break
        time.sleep(0.005)
    if launch is None:
        log.close()
        raise RuntimeError(f"{app}: did not become healthy on port {port}")
    pid = pid_for_binary(binary)
    if not pid:
        time.sleep(0.2)
        pid = pid_for_binary(binary)
    if not pid:
        raise RuntimeError(f"{app}: health is up but pid for {binary} not found")
    time.sleep(settle_s)
    s1 = pidstat(pid)
    cpu1 = s1["cpu_ns"] / 1e9
    t_cpu = time.monotonic()
    time.sleep(measure_s)
    s2 = pidstat(pid)
    t_end = time.monotonic()
    cpu2 = s2["cpu_ns"] / 1e9
    idle_cpu = ((cpu2 - cpu1) / max(0.001, t_end - t_cpu)) * 100.0
    launch_peak_phys = s1["lifetime_max_phys_bytes"]
    # Sample RSS from ps too for continuity with the earlier app_compare runs.
    rss_kb = int(sh(["ps", "-p", str(pid), "-o", "rss="]).strip())
    kill_pid(pid)
    port_deadline = time.monotonic() + 5.0
    while time.monotonic() < port_deadline and health_ok(port):
        time.sleep(0.05)
    log.close()
    shutil.rmtree(home, ignore_errors=True)
    return {
        "launch_s": launch,
        "idle_cpu_pct": idle_cpu,
        "idle_rss_kb": rss_kb,
        "idle_phys_kb": round(s2["phys_bytes"] / 1024),
        "idle_phys_start_kb": round(s1["phys_bytes"] / 1024),
        "startup_peak_phys_kb": round(launch_peak_phys / 1024),
        "lifetime_max_phys_end_kb": round(s2["lifetime_max_phys_bytes"] / 1024),
        "idle_threads": s2["threads"],
        "idle_threads_start": s1["threads"],
        "pid": pid,
    }


def median(xs):
    ys = sorted(xs)
    n = len(ys)
    if not n:
        return 0.0
    if n % 2:
        return ys[n // 2]
    return (ys[n // 2 - 1] + ys[n // 2]) / 2.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", action="append", required=True, help="label=/path/to/App.app")
    ap.add_argument("--label", default=os.uname().nodename)
    ap.add_argument("--port", type=int, default=9947)
    ap.add_argument("--trials", type=int, default=5)
    ap.add_argument("--settle", type=float, default=3.0)
    ap.add_argument("--measure", type=float, default=8.0)
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    build_pidstat()
    models_src = pathlib.Path.home() / "Library" / "Application Support" / "TalkToMe" / "models"
    apps = []
    for item in args.app:
        if "=" not in item:
            raise SystemExit(f"--app must be label=path: {item}")
        label, path = item.split("=", 1)
        apps.append((label, pathlib.Path(path).resolve()))

    results = {
        "label": args.label,
        "date": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
        "os": sh(["sw_vers", "-productVersion"]),
        "os_build": sh(["sw_vers", "-buildVersion"]),
        "machine": sh(["sysctl", "-n", "machdep.cpu.brand_string"]),
        "trials": args.trials,
        "settle_s": args.settle,
        "measure_s": args.measure,
        "cpu_source": "proc_pid_rusage_ns",
        "memory_source": "proc_pid_rusage_phys_footprint",
        "apps": {},
    }
    for label, app in apps:
        binary = app / "Contents" / "MacOS" / "TalkToMe"
        if not binary.exists():
            raise SystemExit(f"missing executable: {binary}")
        # Warm-up launch, not counted.
        try:
            run_trial(str(app), args.port, models_src, args.settle, 1.0)
        except Exception as e:
            print(f"warmup failed for {label}: {e}", flush=True)
            raise
        samples = []
        for i in range(args.trials):
            s = run_trial(str(app), args.port, models_src, args.settle, args.measure)
            samples.append(s)
            print(f"{label} trial {i+1}/{args.trials}: launch={s['launch_s']:.3f}s "
                  f"cpu={s['idle_cpu_pct']:.5f}% rss={s['idle_rss_kb']/1024:.1f}MB "
                  f"phys={s['idle_phys_kb']/1024:.1f}MB peak={s['startup_peak_phys_kb']/1024:.1f}MB "
                  f"threads={s['idle_threads']}", flush=True)
        results["apps"][label] = {
            "path": str(app),
            "executable_bytes": binary.stat().st_size,
            "bundle_bytes": int(sh(["du", "-sk", str(app)]).split()[0]) * 1024,
            "samples": samples,
            "median": {
                "launch_s": median([s["launch_s"] for s in samples]),
                "idle_cpu_pct": median([s["idle_cpu_pct"] for s in samples]),
                "idle_rss_kb": median([s["idle_rss_kb"] for s in samples]),
                "idle_phys_kb": median([s["idle_phys_kb"] for s in samples]),
                "startup_peak_phys_kb": median([s["startup_peak_phys_kb"] for s in samples]),
                "idle_threads": median([s["idle_threads"] for s in samples]),
            },
        }
    if args.out:
        p = pathlib.Path(args.out)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(results, indent=2) + "\n")
    print(json.dumps(results, indent=2))
    if PIDSTAT_DIR:
        shutil.rmtree(PIDSTAT_DIR, ignore_errors=True)


if __name__ == "__main__":
    main()
