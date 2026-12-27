# Talk to Me document benchmark

Fixed documents of four sizes (43, 154, 457 and 1,012 words) exercise Talk to
Me's Markdown/chunker path and the Kokoro TTS engine on Apple Silicon.

- `docs/` — the four predetermined Markdown documents
- `make_docs.py` — regenerates them deterministically
- `engine_bench.zig` — Zig benchmark (real `markdown.zig` + `chunk.zig` + `te_synthesize`)
- `blood/` — Blood version (`src/main.blood`, C bridge, `package.blood`)
- `build_blood.sh` — builds the Blood binary into `zig-out/bin/blood_bench`
- `results/` — captured runs and chunk-equality evidence

## Run

```sh
zig build --release bench
./zig-out/bin/engine_bench bench/docs/small.md bench/docs/medium.md \
    bench/docs/large.md bench/docs/xlarge.md

# Blood 0.0.24; the compiler needs its std-store (BLOOD_STD_STORE).
BLOOD=/path/to/blood BLOOD_STD_STORE=/path/to/blood/std-store bench/build_blood.sh
./zig-out/bin/blood_bench bench/docs/small.md bench/docs/medium.md \
    bench/docs/large.md bench/docs/xlarge.md
```

Both binaries link the same `.build/engine/libtalk_engine_all.a` (llama.cpp +
Metal + the C shim) and synthesize with the same voice (`af_heart`), speed
(1.0) and seed (42). Audio is counted, not stored or played, so the wall time
is synthesis time rather than real-time playback. The Blood version's block
and sentence chunks match the Zig version's chunks exactly on all four
documents (see `results/talktome_chunks.txt` and `results/blood_chunks.txt`).

## Results (Apple Silicon, Kokoro 82M, Metal)

These front-end comparison numbers were captured before optimization
passes 2 and 3; the M1/M4 tables below show the current optimized engine.
Synthesis time in seconds, faster-than-real-time in parentheses. The Zig
column uses the median of 3 runs for small/medium (`paired_small_medium.txt`)
and the paired single runs for large (`paired_large*.txt`); the Blood numbers
are the corresponding runs.

| Document | Words | Audio | Zig (Talk to Me) | Blood |
| --- | ---: | ---: | ---: | ---: |
| small.md | 43 | 15.325 s | 8.316 s (1.84×) | 8.051 s (1.90×) |
| medium.md | 154 | 58.475 s | 30.764 s (1.90×) | 30.849 s (1.89×) |
| large.md | 457 | 172.700 s | ~95.6 s (1.80×) | ~88.2 s (1.95×) |
| xlarge.md | 1,012 | 377.775 s | 221.065 s (1.71×) | 207.799 s (1.81×) |

Large/xlarge were single runs; the GPU's real-time factor drifted from about
1.19× to 1.98× across runs during the session, which is larger than any
front-end difference. Because both versions call the same C engine archive on
identical chunk lists, the TTS work is identical: the text-pipeline overhead
is microseconds (Zig 0.06–0.58 ms, Blood 0.003–0.048 ms) against tens to
hundreds of seconds of synthesis. The Blood binary is 7.9 MB vs 12 MB for the
benchmark executable; both peaked around 400–470 MB RSS with the model loaded.

## Blood Hex beta / LLM interface

Blood Hex `4.0.0-beta.5` is published at https://anoma.ly/hex/blood/ (macOS
Apple silicon, 13.1 MB DMG). The beta binary's symbols/strings show it talks to
a local OpenCode service over HTTP (it reads OpenCode's `service.json`, checks
`/api/info`, lists `/api/session?parentID=null&limit=50` and POSTs to
`/api/session/{id}/prompt` and `/interrupt?resume=false`; it also mentions
`anomaly.opencode-rune`). Hex's V2 compatibility contract in the main repo
documents the rest: Basic auth (`opencode:<password>`), `/api/model`,
`/api/model/default`, and one-shot generation at
`/api/experimental/generate/text`.

Update 2026-12-27: the source is now public:
- https://github.com/anomalyco/blood (dev branch) — the Blood language,
  compiler, stdlib and packages. No TTS/Kokoro implementation, but relevant
  audio/DSP/tooling lives in `pkg/audio` (pure-Blood zero-allocation DSP,
  FFT/STFT/phase vocoder, polyphase resampler, fast math), `pkg/gguf`,
  `pkg/gpu`, `pkg/ui/mac` (precompiled `.metallib` build), `tools/prof` and
  `docs/guide/perf.md`.
- https://github.com/anomalyco/hex — the Hex dictation app; `docs/perf.md`
  benchmarks with `strobe` and notes that first-launch GPU shader compilation
  dominated a cold dictation (4.6–5.3 s of a 6 s run).
- https://github.com/anomalyco/transcribe.cpp — a ggml-backed speech-to-text
  fork; its patch set is small (threadpool oversubscription, backend filter,
  and a Metal mapped-buffer null check).

## Kokoro vocoder optimization pass

The biggest costs were in ggml's Metal kernels and the Kokoro graph, not in
the effect code:

1. **`CONV_TRANSPOSE_1D` Metal kernel** (`conv.metal`): the old kernel launched
   one threadgroup per output element (1 thread per group). It now uses
   32x4 threadgroups with coalesced time/channel access.
2. **Dedicated 1D `IM2COL` kernel** (`conv.metal`): replaces the generic 2D
   dispatcher's millions of K-thread groups with 256-thread groups writing
   coalesced blocks across 8 output positions.
3. **Skip redundant `ggml_cont` in `ggml_conv_1d`** (`ggml.c`): with batch
   size 1 the permute result is already contiguous, so the copy was a pure
   full-tensor copy (~69 per Kokoro chunk).
4. **Skip redundant copies in Kokoro `interleave`** and add a tiled 32x32
   Metal transpose for the genuine permuted copies.

Same benchmark documents and engine, before vs after this pass:

| Document | Baseline synth | Optimized synth | Speedup | Baseline RTF | Optimized RTF |
| --- | ---: | ---: | ---: | ---: | ---: |
| small.md | 8.316 s | 2.024 s | 4.1x | 1.84x | 7.57x |
| medium.md | 30.764 s | 8.641 s | 3.6x | 1.90x | 6.77x |
| large.md | ~95.6 s | 27.468 s | 3.5x | ~1.80x | 6.29x |
| xlarge.md | 221.065 s | 60.962 s | 3.6x | 1.71x | 6.20x |

That is roughly **3.5x less compute per second of speech** (~0.15 synthesis-s
per audio-s instead of ~0.53), so the GPU is busy only about a sixth of
playback time instead of more than half. A final NEON rewrite of Kokoro's
CPU `kokoro_matvec` (keeping the reference's eight-accumulator order) also
cut the prosody LSTM stage while producing bit-identical audio to the
pre-NEON optimized build. Compared with the original engine, the test
sentence output has identical length and max sample difference 7 LSB
(~-74 dBFS), mean difference 0.29 LSB.

Note on building these kernels: the precompiled shaders (`default.metallib`
and `ggml-tensor.metallib`) were regenerated with Xcode 27.3's Metal
Toolchain (27C47) on the `placeholder` Apple M1 machine. `engine/CMakeLists.txt`
is back to `GGML_METAL_EMBED_LIBRARY OFF` and sets
`GGML_METAL_MACOSX_VERSION_MIN=14.0`, so a newer toolchain does not stamp the
shaders with its host macOS version (the default library targets macOS 14.0;
the separate tensor library targets macOS 26.0, matching the app deployment
target). Running `spike` on this macOS 15.7 MacBook with the precompiled
shaders produced audio bit-identical to the earlier optimized WAV.

## Apple M1 benchmark (`placeholder`)

Paired baseline vs optimized run on the Apple M1 `placeholder` machine
(MacBook Pro 17,1, 8-core CPU/GPU, 8 GB RAM, macOS 27.2.1), same four
documents, `af_heart`, speed 1.0, seed 42, precompiled Metal shaders, one run
per document:

| Document | Baseline synth | Optimized synth | Speedup | Baseline RTF | Optimized RTF |
| --- | ---: | ---: | ---: | ---: | ---: |
| small.md | 9.508 s | 1.628 s | 5.84x | 1.61x | 9.41x |
| medium.md | 35.623 s | 6.149 s | 5.79x | 1.64x | 9.51x |
| large.md | 105.732 s | 18.035 s | 5.86x | 1.63x | 9.57x |
| xlarge.md | 230.228 s | 39.663 s | 5.80x | 1.64x | 9.52x |

Total synthesis time across all four documents: 381.1 s → 65.5 s (5.82x).
The optimized build is **~5.8x faster on Apple M1**; average RTF goes from
1.64x to 9.53x. Baseline is the paired baseline capture; the optimized column
was re-captured after optimization passes 2 and 3 on the same AC-powered
machine. Raw runs are `results/M1_baseline.txt` and
`results/M1_optimized.txt`.

M1-only graphs (SVG + 2x PNG) live in `social/graphs-m1/`:
`m1-00-overview`, `m1-01-synthesis-time`, `m1-02-real-time-factor`, and
`m1-03-speedup`. Regenerate them with:

```sh
python3 bench/social/generate_m1_graphs.py
./bench/social/render_m1_pngs.sh
```

## Paired Apple M1 vs M4 run

Latest paired baseline vs optimized runs on both machines with the same four
documents, voice, speed and seed, precompiled Metal shaders, one run per
document.

### Apple M4 (this MacBook Air)

Apple M4 (Mac16,12, 10-core CPU, 16 GB RAM, macOS 15.7.7), AC power
(charging 38% → 40%), load average ~3.5, Talk to Me idle in the background:

| Document | Baseline synth | Optimized synth | Speedup | Baseline RTF | Optimized RTF |
| --- | ---: | ---: | ---: | ---: | ---: |
| small.md | 6.725 s | 1.065 s | 6.32x | 2.28x | 14.40x |
| medium.md | 28.145 s | 3.966 s | 7.10x | 2.08x | 14.75x |
| large.md | 97.693 s | 13.002 s | 7.51x | 1.77x | 13.28x |
| xlarge.md | 206.157 s | 29.757 s | 6.93x | 1.83x | 12.70x |

Total synthesis time: **338.7 s → 47.8 s (7.09x)**; average RTF
**1.84x → 13.06x**. Raw runs: `results/M4_baseline.txt`,
`results/M4_optimized.txt`, conditions in `results/M4_conditions.txt`.
An earlier battery-powered capture (38% → 34%, load ~2.5–3.0) before passes 2
and 3 gave 299.6 s baseline → 73.9 s optimized; the fanless Air throttles
during sustained baseline loads under charging/background load.

### M4 vs M1 (optimized total synthesis time)

| Document | M1 `placeholder` | M4 this MacBook | M4 advantage |
| --- | ---: | ---: | ---: |
| small.md | 1.628 s | 1.065 s | 1.53x |
| medium.md | 6.149 s | 3.966 s | 1.55x |
| large.md | 18.035 s | 13.002 s | 1.39x |
| xlarge.md | 39.663 s | 29.757 s | 1.33x |
| **total** | **65.5 s** | **47.8 s** | **1.37x** |

On baseline the totals in this capture are 381.1 s (M1) vs 338.7 s (M4), a
1.13x advantage (an earlier cool-battery M4 capture gave 299.6 s, 1.27x). The
M4 wins on every optimized document, with the advantage narrowing on long
documents (fanless Air vs the M1 MacBook Pro). These are single runs on each
machine; both sets are on AC power.

### Non-model-specific optimization pass 2 (M1)

Incremental `small.md` x3 / `medium.md` x1 on the M1 placeholder:

| Step | small.md | medium.md | Notes |
| --- | ---: | ---: | --- |
| Previous optimized | 2,067.9 ms | 7,922.2 ms | reference |
| + cached host weights, 4-row NEON matvec, alignment | 1,963.2 ms | — | bit-identical WAV |
| + precomputed/NEON DFT, vForce ISTFT trig | 1,906.4 ms | — | max 1 LSB vs previous |
| + fused Snake DIV kernel | 1,731.0 ms | — | max 7 LSB vs previous |
| + direct depthwise 1D conv | 1,734.0 ms | 6,646.6 ms | Kokoro unaffected; Soprano vocoder -26%, Chatterbox vocoder -10% |
| + fused AdaIN norm kernel (`NORM+MUL+ADD+ADD`) | 1,625–1,628 ms | ~6,100–6,150 ms | bit-identical WAV; avoids 4 kernels per AdaIN layer |

Combined: **2,067.9 → 1,628.2 ms on small (-21.3%)** and
**7,922.2 → 6,149.2 ms on medium (-22.4%)** (median of the final M1 run).
The final Kokoro WAV is bit-identical to the pre-AdaIN-fusion optimized
output; the AdaIN kernel keeps the unfused operation order and disabling FMA
contraction locally in the affine block preserves the exact waveform despite
Kokoro's sensitive f0/phase path. Depthwise direct was verified exact against
a manual CPU-style reference computation.

### Remaining M1 Kokoro profile

Stage breakdown added around `encode_kokoro` during pass 2, before the AdaIN
fusion, for `small.md` on the same M1 (4 chunks, 2,112 ms synthesis at that
point; final `small.md` is 1,628 ms):

| Stage | Time | Share |
| --- | ---: | ---: |
| Decoder Metal graph (`STAGE_DEC`) | 1,409 ms | 66.7% |
| CPU prosody (`prosody`: LSTMs + alignment) | 387 ms | 18.3% |
| Llama backbone prompt | 108 ms | 5.1% |
| CPU harmonic source STFT (`har_source`) | 95 ms | 4.5% |
| CPU ISTFT | 89 ms | 4.2% |
| F0/energy Metal graph (`STAGE_F0N`) | 20 ms | 1.0% |
| Text Metal graph (`STAGE_TEXT`) | 4 ms | 0.2% |

So the remaining Kokoro costs are mostly the decoder graph, then CPU prosody
and the two host STFT/ISTFT stages (~9% combined).

### Other voice models

The shared ggml/Metal changes are not Kokoro-only:

- `ggml_conv_1d` copy skip + dedicated 1D im2col: any model using
  `ggml_conv_1d` / 1D `ggml_im2col` (Soprano, Chatterbox, Qwen3-TTS,
  PocketTTS, tiny-voca, etc.).
- Tiled `conv_transpose_1d`: Kokoro and Chatterbox.
- Tiled F32 transpose: every model doing contiguous transpose copies.
- Kokoro-only: `kokoro.cpp` interleave copy skip and NEON `kokoro_matvec`.

Per-model pass results (`small.md`, M1 placeholder, baseline vs final):

| Model | Baseline | Final | Main gains |
| --- | ---: | ---: | --- |
| Kokoro | 9.508 s | 1.628 s | shared passes + NEON prosody/FFT + fused Snake/AdaIN (bit-identical final WAV); total 5.84× |
| tiny-voca | ~263 ms | ~170 ms (~1.55×) | iterative radix-2 FFT for tiny_voca_filter + vForce exp/sincos; vocoder ~238 → ~150 ms; max 1 LSB |
| Soprano | ~0.73–0.89 s | ~0.75–0.89 s | vocoder ~121 → ~81 ms after direct depthwise + iterative ISTFT FFT; autoregressive `gen` (~0.63–0.80 s) dominates |
| Chatterbox Turbo | 12.39 s | ~6.8–6.9 s (~1.8×) | direct depthwise + channels-first Snake fusion (extended `SNAKE_DIV` for `[C,T]`/`[C,1]`); vocoder 8.75 → ~3.1–3.2 s; `gen` ~3.6 s unchanged |
| ZONOS3 Mini | 3.90 s | 3.22 s (~1.21×) | radix-3 composite FFT (2208 = 32×69), vForce synth trig, NEON FIR/resample; vocoder 1.58 → 0.92 s (~1.7×); `gen` ~1.9 s unchanged; max 1 LSB |
