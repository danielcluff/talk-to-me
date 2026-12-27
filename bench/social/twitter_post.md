# Talk to Me: Blood vs Zig — X posts and alt text

**Scope:** initial Blood 0.0.24 vs Zig front-end benchmark only (Kokoro 82M + llama.cpp/Metal, `af_heart`, speed 1.0, seed 42). No later runs are included.

## Main post (single X post — 277/280 characters, including line breaks)

```text
Blood vs Zig on Talk to Me local TTS (initial bench; same C engine, identical chunks):
Zig 8.32 / 30.76 / ~95.6 / 221.1 s
Blood 8.05 / 30.85 / ~88.2 / 207.8 s
No meaningful speed gap; both ~1.7–2.0× faster than playback. Blood's front end works; binary 7.9 vs 12 MB.
[4 graphs]
```

**Suggested attachments:** `graphs/01-synthesis-time.png`, `graphs/02-real-time-factor.png`, `graphs/03-frontend-overhead.png`, `graphs/04-binary-size-and-method.png` (in that order). If you want one image instead, attach `graphs/00-overview.png` and change `[4 graphs]` to `[graph]`.

---

## Optional 4-tweet thread

### Tweet 1 — setup + result (256/280 characters)

```text
Initial head-to-head: Talk to Me's local TTS front end (Markdown → spoken chunks) rewritten in Blood 0.0.24 vs the Zig baseline. Four fixed docs, same Kokoro 82M + llama.cpp/Metal engine, voice af_heart, speed 1.0, seed 42. Result: no TTS speedup.
[graphs]
```

Suggested attachment: `graphs/00-overview.png` (the four-panel summary).

### Tweet 2 — synthesis times + RTF (249/280 characters)

```text
Synthesis time, Zig → Blood:
small (43 w): 8.316 → 8.051 s
medium (154 w): 30.764 → 30.849 s
large (457 w): ~95.6 → ~88.2 s
xlarge (1,012 w): 221.065 → 207.799 s
RTF (same order): 1.84/1.90/~1.80/1.71× vs 1.90/1.89/~1.95/1.81×. No consistent winner.
```

Suggested attachments: `graphs/01-synthesis-time.png` and `graphs/02-real-time-factor.png`.

### Tweet 3 — what actually changed (274/280 characters)

```text
What actually moved: front-end overhead is 0.06–0.58 ms per doc in Zig vs 0.003–0.048 ms in Blood. Microseconds against 8–221 s of synthesis; ~97% of time is the shared Kokoro vocoder in the C++ engine. Chunk lists matched exactly; binary 7.9 vs 12 MB; RSS ~400–470 MB both.
```

Suggested attachments: `graphs/03-frontend-overhead.png` and `graphs/04-binary-size-and-method.png`.

### Tweet 4 — honest caveats + takeaway (278/280 characters)

```text
Caveats: RTF drifted ~1.19–1.98× session-wide (GPU/thermal). small/medium = 3-run medians; large = paired single runs; xlarge = single. Not a language-speed claim: TTS gains belong in engine/Metal kernels—like Blood Hex's transcription gains in transcribe.cpp—not the front end.
```

No attachment needed; this closes the thread.

---

## Suggested alt text

### `01-synthesis-time.svg` / `.png`

> Grouped bar chart of synthesis wall time for four Markdown documents. Zig: 8.32 s for small (43 words), 30.76 s for medium (154 words), about 95.6 s for large (457 words), and 221.1 s for xlarge (1,012 words). Blood: 8.05 s, 30.85 s, about 88.2 s, and 207.8 s. Both versions scale with document length, with no consistent winner. Small and medium are 3-run medians; large is paired single runs; xlarge is a single run.

### `02-real-time-factor.svg` / `.png`

> Grouped bar chart of real-time factor for four documents. Zig: 1.84× for small, 1.90× for medium, about 1.80× for large, and 1.71× for xlarge. Blood: 1.90×, 1.89×, about 1.95×, and 1.81×. All runs land between about 1.7 and 2.0 times faster than playback, with no consistent winner. A note says run-to-run RTF drifted from about 1.19× to 1.98× across the session from GPU and thermal state, a larger swing than any front-end gap.

### `03-frontend-overhead.svg` / `.png`

> Log-scale range chart of front-end text and chunking overhead per document. Zig ranges from 0.06 to 0.58 milliseconds (60 to 580 microseconds). Blood ranges from 0.003 to 0.048 milliseconds (3 to 48 microseconds). An annotation says even the 0.58 millisecond maximum is less than 0.01 percent of the shortest synthesis run, 8.05 seconds.

### `04-binary-size-and-method.svg` / `.png`

> Horizontal bar chart of benchmark executable size: Zig 12 MB and Blood 7.9 MB, 34 percent smaller and 3.9 MB saved. Four cards note one shared C engine archive (llama.cpp, libmtmd and Metal Kokoro; about 97 percent of synthesis time is the vocoder), identical chunk lists on all four documents, peak RSS around 400 to 470 MB for both, and no meaningful TTS speed gap. A takeaway says rewriting the front end does not speed up TTS; speedups belong in engine and Metal kernels.

### `00-overview.svg` / `.png` (combined four-panel)

> Four-panel dark benchmark infographic titled "Same TTS engine. Different front end." with the verdict "No meaningful TTS speed gap." Panel 1 compares synthesis time for small, medium, large and xlarge docs: Zig 8.32, 30.76, about 95.6 and 221.1 seconds; Blood 8.05, 30.85, about 88.2 and 207.8 seconds. Panel 2 compares real-time factor: Zig 1.84, 1.90, about 1.80 and 1.71 times; Blood 1.90, 1.89, about 1.95 and 1.81 times; session drift was about 1.19 to 1.98 times. Panel 3 shows front-end overhead on a log scale: Zig 0.06 to 0.58 milliseconds, Blood 0.003 to 0.048 milliseconds, with the maximum under 0.01 percent of the shortest synthesis run. Panel 4 shows executable size 12 MB versus 7.9 MB, 34 percent smaller; one shared C engine, identical chunk lists, peak RSS about 400 to 470 MB for both. Footer explains the methods, the RTF drift caveat, and that Blood Hex's transcription gains live in transcribe.cpp and Metal kernels.

---

## File and rendering notes

- Individual SVGs are 1600×1000; the combined overview SVG is 1600×1380. Both the SVGs and the 2× PNGs live in `bench/social/graphs/`.
- PNGs are 3200×2000 (overview: 3200×2760), rendered locally from the SVGs with the macOS system WebKit snapshotter in `render_svg.swift`; no third-party packages or network access.
- Regenerate everything from the repo root with:

```sh
python3 bench/social/generate_graphs.py
./bench/social/render_pngs.sh
```

- X does not accept SVG uploads; use the PNGs for posting. The SVGs are the editable masters.
