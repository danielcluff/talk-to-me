# Talk to Me: Original → Optimized Swift → Optimized Blood

A performance comparison of three real builds of Talk to Me on Apple Silicon,
following the categories on the [Hex Blood benchmark
page](https://anoma.ly/hex/blood/) where they map to Talk to Me's workload:
package/linking size, unloaded memory/threads, loaded memory, model startup,
warm synthesis, first-audio latency and real-time factor.

**Measured:** 2026-12-27 · **App:** 0.2.0 (build 2) · **Engine:** Kokoro-82M via
optimized llama.cpp/Metal · **Voice:** `af_heart` · **Speed:** 1.0 · **Seed:**
42 · **Audio counted, not played.**

Raw data: `bench/results/threeway/` (`summary.json`, `app_M1.json`,
`app_M4.json`, `engine_M4_cool.json`, `packaging_M4.json`, per-run logs under
`raw/`). Graphs: `bench/social/graphs-threeway/` (SVG + 2× PNG). Post copy:
`bench/social/post_threeway.md`.

> **Update after the first pass:** M4 rerun with 75 s cooldowns gave much
> better and more consistent numbers (total 6.22× optimized / 6.42× Blood vs
> 4.7–4.8× when the fanless Air was hot). Blood also now starts hidden in the
> menu bar — no main window is rendered until **Settings…** is chosen — so the
> app-shell comparison is apples-to-apples (tray-only vs tray-only). The
> earlier hot/window-open run is retained under `previous_hot_run` in
> `summary.json` and noted below.

---

## 1. The three builds

| Label | Shell | TTS engine & shaders | Provenance |
| --- | --- | --- | --- |
| **Original** | Swift pre-optimization (`c195e32`) | Baseline vendor `41d8297` pre-optimization kernels | Clean worktree built on M1 |
| **Optimized Swift** | Current Swift working tree (includes later file-menu/icon changes) | Optimized vendor `939e7b602` kernels + NEON/fused passes | Built on M1, same `libtalk_engine_all.a` + shaders hash as Blood |
| **Optimized Blood** | Current Blood app (`dev.talktome.app`, LSUIElement, starts tray-only) | Same optimized engine archive + shaders | Final bundle, `zig-out/TalkToMe.app` |

The baseline shaders were compiled for the same macOS 14 deployment target as
the optimized shaders (a build-configuration compatibility tweak only; no
kernel algorithms changed). The original Swift commit predates the later
uncommitted file-menu/`.vsix` additions; that accounts for ~0.9% of the
optimized Swift binary and does not touch TTS.

### Hardware and run conditions

| Machine | Chip / RAM | OS | Power / conditions |
| --- | --- | --- | --- |
| **M1 `placeholder`** | Apple M1, 8 GB | macOS 27.2.1 (26B131) | AC 100%, load ~1.8–3.9. Primary clean dataset. |
| **M4 MacBook Air** | Apple M4, 16 GB, fanless | macOS 15.7.7 (24G720) | Battery 36–41%, 75 s cooldowns between variants. Clean cool rerun; earlier hot run in `previous_hot_run`. |

Four fixed Markdown documents: **small** 43 words / 15.3 s audio,
**medium** 154 / 58.5 s, **large** 457 / 172.7 s, **xlarge** 1,012 / 377.8 s.
Small/medium are 3-run medians on M1; the M4 cool rerun is one pass per doc
after cooldowns. Each variant runs in a fresh process with model load and a
"Hello." warm-up before measuring.

---

## 2. TTS synthesis — the main gain

### M1 `placeholder` (AC, fresh, clean)

Times in seconds; speedup is vs Original. RTF = audio seconds ÷ synthesis
seconds (higher is better). First chunk = time until the first synthesized
chunk is ready to play.

| Document | Original | Optimized Swift | Optimized Blood | Opt speedup | Blood speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| small.md | 9.25 s | 1.66 s | 1.60 s | 5.57× | 5.79× |
| medium.md | 35.10 s | 6.19 s | 6.00 s | 5.67× | 5.85× |
| large.md | 103.42 s | 17.98 s | 17.44 s | 5.75× | 5.93× |
| xlarge.md | 226.29 s | 39.69 s | 38.52 s | 5.70× | 5.87× |
| **Total** | **374.06 s** | **65.52 s** | **63.55 s** | **5.71×** | **5.89×** |

| Document | RTF Original | RTF Opt Swift | RTF Blood | First chunk Original | Opt Swift | Blood |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| small.md | 1.66× | 9.22× | 9.59× | 1,070 ms | 181 ms | 175 ms |
| medium.md | 1.67× | 9.44× | 9.74× | 1,142 ms | 189 ms | 184 ms |
| large.md | 1.67× | 9.60× | 9.89× | 1,084 ms | 185 ms | 185 ms |
| xlarge.md | 1.67× | 9.51× | 9.80× | 1,148 ms | 221 ms | 218 ms |

- **~5.7–5.9× less synthesis time** and **~83% lower wall time** across all
  four documents; speedup is consistent with document length.
- **~6× lower first-chunk latency**: 1.07–1.15 s → 0.18–0.22 s.
- **RTF ~1.67× → ~9.5–9.9× realtime** (~5.7× less compute per audio second).
- Optimized Swift and Blood match within run-to-run noise (Blood front-end
  benchmark measured ~2–4% faster on M1; both call the same C engine archive).
- Audio length is unchanged (15.325 / 58.475 / 172.700 / 377.775 s); earlier
  work verified bit-identical optimized output on the same engine.

### M4 MacBook Air — cool rerun with cooldowns

After the first hot run, the machine was allowed to cool (75 s between
variants) and remeasured in the same order (Blood → optimized Swift →
original):

| Document | Original | Optimized Swift | Optimized Blood | Opt speedup | Blood speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| small.md | 5.67 s | 1.12 s | 1.08 s | 5.08× | 5.26× |
| medium.md | 21.39 s | 3.96 s | 3.89 s | 5.40× | 5.50× |
| large.md | 63.27 s | 11.61 s | 11.22 s | 5.45× | 5.64× |
| xlarge.md | 171.54 s | 25.42 s | 24.63 s | 6.75× | 6.96× |
| **Total** | **261.86 s** | **42.11 s** | **40.82 s** | **6.22×** | **6.42×** |

M4 RTFs were 13.7–14.9× optimized Swift and 14.2–15.4× Blood; first chunk
0.12–0.15 s optimized vs 0.63–0.69 s original. Compare with the earlier hot
M4 run: 277.23 s → 57.52 / 59.31 s (4.82× / 4.67×; xlarge 40–43 s). Cooling
improved optimized/Blood totals ~26% and xlarge ~39%, confirming the heat
effect visible on the fanless Air. The earlier committed AC capture was
338.7 s → 47.8 s (7.09×); absolute times move with power/thermal state, so
compare variants within a run and use M1 for clean absolute comparisons.

### Where the time went: stage breakdown (M1, xlarge)

| Stage | Original | Optimized Swift | Optimized Blood |
| --- | ---: | ---: | ---: |
| Prompt/backbone | 2.79 s | 3.18 s | 3.20 s |
| Vocoder/Metal | 223.51 s | 36.51 s | 35.26 s |
| Total | 226.29 s | 39.69 s | 38.52 s |
| Vocoder share | 98.8% | 92.0% | 91.5% |

The optimization is almost entirely in the vocoder/Metal graph: ~6.1× less
vocoder time while prompt cost is flat/slightly higher. This matches the known
changes: tiled conv_transpose / im2col, fewer copies and transposes, fused
Snake/AdaIN/NORM kernels, NEON Kokoro matvec, and FFT/ISTFT improvements. The
text pipeline is a rounding error (`pipe_us`: 0.1–0.8 ms Zig vs
0.002–0.034 ms in the Blood front-end benchmark; <0.01% of synthesis). The
shipping Blood app uses the same Zig core/chunker; the engine is where the
speed lives.

---

## 3. Startup, model load, memory (engine)

| Metric | Original | Optimized Swift | Optimized Blood |
| --- | ---: | ---: | ---: |
| M1 model load median (cached files) | 0.69 s | 0.63 s | 0.60 s |
| M1 warm-up "Hello." first call | 0.80 s | 0.144 s | 0.138 s |
| M1 ready to speak (load + first small chunk) | 1.75 s | 0.81 s | 0.77 s |
| M1 peak RSS with model loaded | 392 MB | 431 MB | 430 MB |
| M4 cool model load median | 0.56 s | 0.49 s | 0.48 s |
| M4 cool warm-up | 0.50 s | 0.114 s | 0.108 s |
| M4 cool peak RSS | 434 MB | 460 MB | 438 MB |

- **Warm-up falls ~5.6–5.8×** (0.80 s → 0.14 s on M1; 0.50 → 0.11 s M4).
- **Model load is weight-bound and mostly unchanged** (~0.5–0.7 s); the model
  files are ~270 MB.
- **Ready-to-speak drops ~2.2×** (1.75 → 0.81 / 0.77 s): ~0.6 s of weights
  plus a first chunk now ~0.18 s instead of ~1.1 s.
- **Cost of speed:** peak RSS with model loaded rises ~39 MB (~10%) on M1
  (392 → 431/430 MB). M4 cool single runs: 434 / 460 / 438 MB (same engine,
  single-run noise); earlier hot M4: 438 / 469 / 466 MB.

---

## 4. App shell — launch, linking, size, memory, threads

**Blood now starts in the menu bar only.** The main Cloud/Metal window is
created hidden and is not rendered until the user chooses **Settings…** from
the Quick Panel (also accessible from the status item); closing the window
hides it and keeps the app running in the tray, and Quit is available in the
Quick Panel. `LSUIElement` is enabled to match the Swift menu-bar app
(no Dock icon). First launch also starts tray-only for now; onboarding is a
future feature. This makes the unloaded app-shell comparison apples-to-apples:
both shells start menu-bar-only with no window rendered.

Unloaded-model app shell, 5 launches per app on isolated temporary `HOME`s.
CPU from `proc_pid_rusage` (nanoseconds); memory from `proc_pid_rusage`
physical footprint plus `ps` RSS.

### M1 (AC, stable)

| Metric | Original Swift | Optimized Swift | Optimized Blood |
| --- | ---: | ---: | ---: |
| Launch to `/v1/health` (median) | 0.209 s | 0.218 s | **0.084 s** |
| Launch range (5 trials) | 0.202–0.219 s | 0.193–0.226 s | 0.073–0.090 s |
| Idle CPU | 0.00128% | 0.00093% | 0.00082% |
| Idle RSS (`ps`) | 79.7 MB | 80.3 MB | 90.5 MB |
| Idle physical footprint | 18.0 MB | 18.5 MB | 27.0 MB |
| Startup peak physical footprint | 18.7 MB | 18.8 MB | 27.5 MB |
| Idle threads | 9 | 8 | 9 |

### M4 (battery, clean)

| Metric | Original Swift | Optimized Swift | Optimized Blood |
| --- | ---: | ---: | ---: |
| Launch to `/v1/health` (median) | 0.133 s | 0.134 s | **0.078 s** |
| Launch range | 0.126–0.168 s | 0.125–0.161 s | 0.077–0.083 s |
| Idle CPU | 0.00035% | 0.00047% | 0.00071% |
| Idle RSS (`ps`) | 66.7 MB | 74.5 MB | **57.7 MB** |
| Idle physical footprint | 17.5 MB | 17.2 MB | 25.8 MB |
| Startup peak physical footprint | 17.6 MB | 17.4 MB | 26.2 MB |
| Idle threads | 8 | 8 | 9 |

- **Launch is ~2.5–2.6× faster on M1** (0.084 s vs 0.209–0.218 s) and
  ~1.7× faster on M4 (0.078 s vs 0.133–0.134 s).
- **Idle CPU is effectively zero for all three** (~0.001%; desktop app-shell
  CPU differs by microseconds per second). Both Blood and Swift shells block
  on the event loop with no idle polling.
- **Threads are already low in the Swift shell**: 8–9 across all three.
- **Blood now costs ~9 MB more idle/peak physical footprint than Swift**
  (27 vs 18 MB M1; 26 vs 17 MB M4), not the previous 29–39 MB / 54–139 MB
  gaps. The remaining delta is the hidden native window/host Blood creates at
  launch; it does not render until Settings opens. With the Kokoro model
  loaded, all three converge around 430–470 MB.
- **Why the old M1/M4 numbers differed:** the earlier run opened Blood's full
  rendered main window while Swift stayed menu-bar-only. On M4 that one-off
  window/Metal render also showed a large transient peak (139 MB) that was not
  present on the M1 (54 MB), while idle settled to 55–56 MB on both. With the
  window hidden, both machines now land at **25.8–27.0 MB idle and
  26.2–27.5 MB peak** — consistent across M1 and M4. The old window-open
  numbers are preserved in `previous_hot_run` for context.

### UI displayed, model unloaded (apples-to-apples window comparison)

Both apps displayed their main UI with **no model loaded** (`model_state:
unloaded`). Swift's first-run Settings window opens automatically at 860×600;
Blood's main window was opened from the tray at 1040×720. 3 launches per app:

| Metric | Original Swift | Optimized Swift | Blood |
| --- | ---: | ---: | ---: |
| **M4** idle physical footprint | 33.8 MB | 33.2 MB | **60.8 MB** |
| **M4** startup/render peak | 34.6 MB | 33.9 MB | **139.4 MB** |
| **M4** RSS (`ps`) | 103.0 MB | 102.3 MB | 85.1 MB |
| **M1** idle physical footprint | 35.3 MB | 35.4 MB | **72.7 MB** |
| **M1** startup/render peak | 35.4 MB | 35.6 MB | **84.7 MB** |
| **M1** RSS (`ps`) | 102.5 MB | 102.8 MB | 97.6 MB |
| Idle threads (M4 / M1) | 14 / 10 | 14 / 10 | 10–11 / 11 |

- With both UIs displayed and no model, Blood costs **+27.6 MB idle on M4
  (+83%) and +37.3 MB on M1 (+105%)** in physical footprint versus optimized
  Swift. Its render peak is higher still (+105.5 MB on M4, +49.1 MB on M1):
  Blood's UI is a larger 1040×720 native Metal surface (Swift Settings is
  860×600), and M4’s Metal render path shows a large transient peak.
- This is consistent with the hidden-start result: the menu-bar-only shell
  already accounts for +8–9 MB; rendering Blood's main window adds roughly
  35 MB (M4) / 46 MB (M1) idle and a larger transient. RSS looks lower for
  Blood only because `ps` RSS does not track physical footprint the same way;
  physical footprint is the fairer comparison.
- Raw data: `bench/results/threeway/ui_open_M4.json`,
  `bench/results/threeway/ui_open_M1.json`.

### Packaging, binary and linking (M4 build artifacts)

| Metric | Original Swift | Optimized Swift | Optimized Blood |
| --- | ---: | ---: | ---: |
| Main executable | 13.43 MiB | 13.46 MiB | **11.51 MiB** (−14.5% vs opt Swift) |
| App bundle (`du`) | 45.79 MiB | 45.91 MiB | **43.88 MiB** |
| DMG (hdiutil UDZO) | 18.80 MiB | 18.85 MiB | **18.17 MiB** |
| Update ZIP (`ditto`) | 15.55 MiB | 15.61 MiB | 15.83 MiB (slightly larger) |
| Direct linked system libraries | 41 | 41 | **27** (−34%) |
| Swift runtime dylibs | 19 | 19 | **0** |
| Resources (shaders + CLI etc.) | 32.20 MiB | 32.27 MiB | 32.26 MiB |

Most of the bundle is shared resources: two Metal shader libraries
(~18.4 MiB) and the `talktome` CLI (~13.0 MiB), which caps bundle/DMG savings
at ~4%; the ZIP is marginally larger due to compressibility. The major shell
gains are startup latency and linked-library count; Blood's binary is ~2.8 MiB
smaller than optimized Swift.

---

## 5. Comparison to Hex's benchmark categories

| Hex category | Talk to Me measurement here |
| --- | --- |
| App bundle / main binary / DMG / Update ZIP | §4: 45.8/13.4/18.8/15.6 MiB original → 43.9/11.5/18.2/15.8 MiB Blood |
| Linked system libraries | §4: 41 → 27 (19 Swift runtime → 0) |
| Idle RAM / startup peak RAM (unloaded) | §4: 18/19 MB Swift → 27/28 MB Blood on M1; 17/18 → 26/26 MB M4 (both menu-bar-only) |
| Idle threads | §4: 8–9 all builds; no reduction |
| Idle CPU (extra) | §4: ~0.001% all builds (no idle polling loop) |
| Model load / warm inference | §2–3: load ~0.5–0.7 s mostly unchanged; warm-up 0.80 → 0.14 s M1; 4 docs 5.7–5.9× M1, 6.2–6.4× cool M4 |
| Transcription clips | TTS equivalents: 43/154/457/1,012-word docs; RTF 1.67× → 9.2–9.9× M1 / 13.7–15.4× cool M4; first chunk 1.1 → 0.18 s |
| RAM with model loaded | §3: 392 → 431/430 MB M1; 434 → 460/438 MB cool M4 |
| Release build | Not measured (Swift needs Xcode 27/macOS 27 on `placeholder`; Blood compiler is local; cross-machine build times would not compare) |
| History search | Not comparable: bounded 50-entry history list, no search index |

---

## 6. Reproduce

```sh
# TTS trio on a machine (original/optimized/Blood binaries + shaders)
python3 bench/engine_suite.py --tag M1 \
  --variant original=zig-out/compare/original/engine_bench \
  --variant optimized=zig-out/bin/engine_bench \
  --variant blood=zig-out/bin/blood_bench \
  --runs small.md=3 --runs medium.md=3 --runs large.md=1 --runs xlarge.md=1 \
  --out bench/results/threeway/engine_M1_check.json

# App-shell trio (all three start menu-bar-only; isolated temp HOME per trial)
python3 bench/app_shell_bench.py --label M1 --trials 5 \
  --app original=zig-out/compare/TalkToMeOriginal.app \
  --app optimized=zig-out/compare/TalkToMeSwift.app \
  --app blood=zig-out/TalkToMe.app \
  --out bench/results/threeway/app_M1_check.json

# Regenerate summary + graphs
python3 bench/summarize_threeway.py
python3 bench/social/generate_threeway_graphs.py
./bench/social/render_threeway_pngs.sh
```

For the cool M4 rerun, raw logs are in `raw/M4_cool/`; the harness ran Blood,
waited 75 s, optimized Swift, waited 75 s, then original (one pass per doc).
Earlier hot M4 logs remain in `raw/M4/` and `raw/M4_ob/`. Original build
artifacts are in `zig-out/compare/original/` and
`zig-out/compare/TalkToMeOriginal.app` (also on `placeholder`).

## 7. Caveats and not measured

- **M4 thermal/power sensitivity:** cool rerun had 75 s cooldowns between
  variants; single pass per doc. Earlier hot run and earlier AC capture are
  retained; compare variants within a run and use M1 for clean absolute
  comparisons.
- App-shell memory now compares **menu-bar-only vs menu-bar-only**. Blood's
  remaining +9 MB is a hidden window host, not a rendered window; the earlier
  window-open Blood run was not like-for-like and is kept only as historical
  context.
- No energy meter (`powermetrics`), cold-disk-cache drop, UI frame-time,
  HTTP-inference latency or clean release-build timing was measured.
- Baseline app commit `c195e32` predates later uncommitted file-menu/VSIX
  changes; optimized Swift includes them (binary +0.03 MiB vs original after
  signing; same 41 linked libraries), and TTS uses the same benchmark pipeline
  on both engines.
- Audio was counted, not played, to isolate synthesis compute. Playback and
  Blood UI rendering are exercised by health/app-shell metrics, not by
  synthesis timing.
