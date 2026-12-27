/* Tiny C bridge between the Blood benchmark and Talk to Me's C engine ABI. */
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include "talk_engine.h"

typedef struct {
    double prompt_s;
    double gen_s;
    double vocoder_s;
    double audio_s;
    uint64_t samples;
} bench_result;

typedef struct {
    uint64_t samples;
} bench_sink;

static int32_t bench_collect(void *user, const float *pcm, size_t n_samples) {
    (void)pcm;
    bench_sink *s = (bench_sink *)user;
    s->samples += (uint64_t)n_samples;
    return 0;
}

static char *zdup(const char *src, size_t n) {
    char *out = (char *)malloc(n + 1);
    if (!out) return NULL;
    if (n) memcpy(out, src, n);
    out[n] = '\0';
    return out;
}

uint64_t bench_engine_load(const char *path, size_t path_len,
                           const char *mmproj, size_t mmproj_len,
                           char *err, size_t err_len) {
    char *p = zdup(path, path_len);
    char *m = zdup(mmproj, mmproj_len);
    if (!p || !m) {
        free(p);
        free(m);
        if (err_len) snprintf(err, err_len, "out of memory");
        return 0;
    }
    te_set_log_level(0);
    te_load_params lp = te_load_params_default();
    lp.model_path = p;
    lp.mmproj_path = m;
    lp.use_gpu = 1;
    if (err_len) err[0] = '\0';
    te_engine *engine = te_load(&lp, err, err_len);
    free(p);
    free(m);
    return (uint64_t)(uintptr_t)engine;
}

void bench_engine_free(uint64_t handle) {
    if (handle) te_free((te_engine *)(uintptr_t)handle);
}

double bench_peak_rss_mb(void) {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) != 0) return 0.0;
    return (double)ru.ru_maxrss / (1024.0 * 1024.0);
}

int32_t bench_engine_info(uint64_t handle, int32_t *sample_rate, int32_t *channels) {
    te_engine *engine = (te_engine *)(uintptr_t)handle;
    if (!engine) return -1;
    if (sample_rate) *sample_rate = te_sample_rate(engine);
    if (channels) *channels = te_channels(engine);
    return 0;
}

int32_t bench_synth(uint64_t handle,
                    const char *text, size_t text_len,
                    const char *voice, size_t voice_len,
                    float speed, uint32_t seed,
                    bench_result *out,
                    char *err, size_t err_len) {
    te_engine *engine = (te_engine *)(uintptr_t)handle;
    if (!engine || !out) return 1;
    char *t = zdup(text, text_len);
    char *v = voice_len ? zdup(voice, voice_len) : NULL;
    if (!t || (voice_len && !v)) {
        free(t);
        free(v);
        if (err_len) snprintf(err, err_len, "out of memory");
        return 1;
    }
    te_synth_params sp = te_synth_params_default();
    sp.text = t;
    sp.voice = v;
    sp.speed = speed;
    sp.seed = seed;
    te_timings tms = {0};
    bench_sink sink = {0};
    if (err_len) err[0] = '\0';
    int32_t rc = te_synthesize(engine, &sp, bench_collect, &sink, &tms, err, err_len);
    if (rc == 0) {
        out->prompt_s = tms.prompt_s;
        out->gen_s = tms.gen_s;
        out->vocoder_s = tms.vocoder_s;
        out->audio_s = tms.audio_s;
        out->samples = sink.samples;
    }
    free(t);
    free(v);
    return rc;
}
