# Talk to Me — three-way benchmark post kit

**Story:** Original Swift + baseline engine → optimized Swift → optimized Blood.
**Clean headline dataset:** Apple M1 (`placeholder`, AC). M4 fresh run was on
battery with thermal drift; see report and `06-m4-battery-synthesis.png`.
All numbers are from `bench/results/threeway/summary.json`; full tables and
caveats in `bench/THREE_WAY_REPORT.md`.

Suggested image order for the single X post: `00-overview.png` (or attach
`01`, `02`, `03`, `04` as four images; `00-overview` is the one-image summary).

---

## X / Twitter — single post

```text
Talk to Me, three ways on M1: original → optimized Swift → Blood.
Kokoro 82M, 4 fixed docs:
Synthesis 374→65.5→63.6s (5.7–5.9×)
Realtime 1.7×→9.5–9.9×
First chunk 1.1→0.18s
Warmup 0.80→0.14s
Gain is in the TTS engine; Blood matches optimized Swift. [image]
```

## X / Twitter — 5-tweet thread

### Tweet 1 — headline (260 chars)

```text
We benchmarked three real builds of Talk to Me on Apple M1: original Swift + old TTS engine → optimized Swift → optimized Blood. Same Kokoro 82M voice, same app, four fixed documents. Result: 5.7–5.9× faster synthesis, ~6× sooner first sound. [image]
```

### Tweet 2 — synthesis + realtime

```text
Synthesis time, original → optimized Swift → Blood:
small 9.25s → 1.66s → 1.60s
medium 35.10s → 6.19s → 6.00s
large 103.42s → 17.98s → 17.44s
xlarge 226.29s → 39.69s → 38.52s
Real-time factor: 1.66–1.67× → 9.22–9.60× → 9.59–9.89×
[02-realtime-factor.png]
```

### Tweet 3 — latency & warm-up

```text
Time-to-first-chunk on M1: 1.07–1.15s → 0.18–0.22s (~6× sooner).
First-call warm-up: 0.80s → 0.14s (~5.8× faster).
Model load unchanged (~0.6s; weights dominate).
Ready to speak: 1.75s → 0.81s Swift / 0.77s Blood.
[03-first-sound-warmup.png]
```

### Tweet 4 — where the speed came from

```text
The gain is in the engine, not the UI rewrite. On xlarge, vocoder/Metal work drops 223.5s → 35.3–36.5s while prompt work is flat (~2.8→3.2s). Blood and optimized Swift link the same engine archive and land within run noise; text pipeline is microseconds.
[01-synthesis-time.png]
```

### Tweet 5 — app shell + honest tradeoffs

```text
Blood vs optimized Swift shell, M1:
Launch 0.084 vs 0.218s (2.6× sooner)
Linked libs 27 vs 41 (−34%, no Swift runtime)
Binary 11.5 vs 13.5 MiB; DMG 18.2 vs 18.9
Idle CPU ~0.001% both
RAM: 27 vs 18 MB idle (hidden host, not a rendered window); loaded RSS 430 vs 431 MB.
```

---

## LinkedIn post

```text
We rewrote Talk to Me's native macOS UI in Blood and spent the last optimization pass inside its Kokoro TTS Metal engine. We just benchmarked three real builds side by side: the original Swift app with the baseline engine, optimized Swift with the optimized engine, and the current optimized Blood app.

Headline on Apple M1 (Kokoro 82M, four fixed documents, 43–1,012 words):

• Synthesis time: 374.1s → 65.5s optimized Swift → 63.6s Blood (5.71× / 5.89× faster)
• Real-time factor: 1.66–1.67× → 9.22–9.60× Swift / 9.59–9.89× Blood
• First-chunk latency: 1.07–1.15s → 0.18–0.22s (~6× sooner)
• Warm-up: 0.80s → 0.14s; model load unchanged at ~0.6s
• The speedup is in the TTS engine: vocoder/Metal time on the longest doc fell 223.5s → 35.3–36.5s; the prompt stage stayed flat. Optimized Swift and Blood share the same engine archive and match within run noise.

The app shell numbers are more nuanced:
• Launch to health: Blood 0.084s vs Swift 0.209–0.218s (~2.5–2.6× sooner); both start hidden in the menu bar
• Direct linked system libraries: 27 vs 41 (−34%; no Swift runtime libraries)
• Main binary: 11.5 vs 13.5 MiB; app bundle 43.9 vs 45.7–45.9 MiB; DMG 18.2 vs 18.6–18.9 MiB
• Idle CPU: effectively zero (~0.001%) for all three
• Both shells now start menu-bar-only (no window rendered until Settings opens). Blood's idle physical footprint is 27 MB vs ~18 MB and startup peak 28 MB vs ~19 MB on M1 — a hidden host overhead, not a rendered window. With the Kokoro model loaded, all three converge around 430–470 MB.

M4 update: after letting the fanless Air cool with 75s cooldowns between variants, the same trio measured 261.9s → 42.1s optimized / 40.8s Blood (6.22× / 6.42×), much better than the first hot run (277.2s → 57.5/59.3s, 4.7–4.8×). An earlier AC capture was 338.7s → 47.8s (7.09×). M1 was AC and stable.

Full report, raw logs and methodology are in the repo; graphs are in bench/social/graphs-threeway/. Code, graphs and alt text available if useful.
```

---

## Alt text

### `00-overview.png`

> Dark benchmark infographic titled “Original → optimized Swift → Blood.” On Apple M1, TTS synthesis time across four documents falls from 9.25/35.10/103.42/226.29 seconds in the original to 1.66/6.19/17.98/39.69 seconds optimized Swift and 1.60/6.00/17.44/38.52 seconds Blood (5.7–5.9× faster). Real-time factor rises from ~1.67× to ~9.4–9.8×. First chunk latency falls from ~1.1–1.15 seconds to ~0.18–0.22 seconds; warm-up 0.80→0.14 seconds. App shell: launch 0.084 seconds Blood vs 0.209–0.218 seconds Swift, linked libraries 27 vs 41, main binary 11.5 vs 13.4–13.5 MiB. Both start hidden in the menu bar; idle physical footprint is 27 MB Blood vs ~18 MB Swift (hidden host, not a rendered window); loaded engine RSS ~430 MB optimized vs 392 MB original. Footer notes M4 cool rerun was 6.2–6.4× total; earlier hot run 4.7–4.8×; earlier AC capture 7.1×.

### `01-synthesis-time.png`

> Grouped bar chart of synthesis wall time on Apple M1 for four Markdown documents (43, 154, 457, and 1,012 words). Original: 9.25, 35.10, 103.42, 226.29 seconds. Optimized Swift: 1.66, 6.19, 17.98, 39.69 seconds. Blood: 1.60, 6.00, 17.44, 38.52 seconds. Speedup labels per document are 5.6–5.9×. Total synthesis drops 374.1→65.5 seconds optimized Swift (5.71×) and 63.6 seconds Blood (5.89×).

### `02-realtime-factor.png`

> Grouped bar chart of real-time factor on Apple M1 for four documents. Original averages 1.67× playback, optimized Swift 9.44×, Blood 9.76×. Dashed line marks 1× real-time. Cards show compute per second of audio falling from ~0.60 seconds to ~0.106/0.102 seconds.

### `03-first-sound-warmup.png`

> First-chunk latency on M1 drops from 1,070–1,148 milliseconds in the original to 181–221 milliseconds optimized Swift and 175–218 milliseconds Blood. Side cards show model load 0.69/0.63/0.59 seconds, warm-up 0.80/0.144/0.138 seconds (~5.6× faster), and ready-to-speak 1.75/0.81/0.77 seconds.

### `04-app-shell-package.png`

> Four-panel app shell and package chart. M1 launch to health is 0.209 seconds original, 0.218 seconds optimized Swift, 0.084 seconds Blood. Direct linked system libraries are 41/41/27, with Swift runtime dylibs 19→0. Main binary 13.4/13.5/11.5 MiB; app bundle 45.8/45.9/43.9 MiB; DMG 18.8/18.9/18.2 MiB; ZIP 15.5/15.6/15.8 MiB. M4 medians: Blood 0.078 seconds, Original 0.133, Swift 0.134.

### `05-memory-tradeoffs.png`

> Memory chart. Both apps start hidden in the menu bar. Unloaded app-shell physical footprint on M1 is 18/18/27 MB idle and 19/19/28 MB startup peak for original, optimized Swift, and Blood; on M4 it is 17.5/17.2/25.8 MB idle and 17.6/17.4/26.2 MB peak. Engine peak RSS with Kokoro loaded is 392/431/430 MB on M1 and 434/460/438 MB on M4 cool run. Idle CPU is ~0.001% all builds; threads 8–9. Blood's ~9 MB shell overhead is a hidden native window/host, not a rendered window; loaded engine memory converges near 430 MB.

### `06-m4-battery-synthesis.png`

> M4 cool-rerun synthesis chart with grouped bars for four documents and the three builds. Totals: 261.9 seconds original → 42.1 seconds optimized Swift (6.22×) → 40.8 seconds Blood (6.42×), with 75 second cooldowns between variants. Footer notes earlier hot run was 277.2 → 57.5 / 59.3 seconds (4.7–4.8×), and earlier AC capture was 338.7 → 47.8 seconds (7.1×).
