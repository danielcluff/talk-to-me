/*
 * Thin, stateless C shim over engine/talk_engine.h and talk_audio.h.
 * No queues, settings, or policy live here: Blood owns all state and threads.
 * Handles and PCM buffers are opaque u64 values so Blood FFI never touches C pointers.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>

#include "../../engine/talk_engine.h"
#include "../../engine/talk_audio.h"

typedef struct BtmPcm {
    float *samples;
    size_t len;
} BtmPcm;

/* Audio pull trampoline: C calls the Blood-exported pull with a float slice. */
typedef struct BtmAudioUser {
    uint64_t host;
    int32_t channels;
} BtmAudioUser;

typedef struct BtmAudioWrap {
    ta_player *player;
    BtmAudioUser *user;
} BtmAudioWrap;

extern uint64_t btm_audio_pull(uint64_t host, float *out, size_t out_len);

static size_t btm_pull_trampoline(void *user, float *out, size_t n_frames) {
    BtmAudioUser *u = (BtmAudioUser *)user;
    if (!u || !out || u->channels <= 0) return 0;
    uint64_t got = btm_audio_pull(u->host, out, n_frames * (size_t)u->channels);
    if (got > n_frames) got = n_frames;
    return (size_t)got;
}

/* ---------------------------------------------------------------- TTS engine */

uint64_t btm_engine_load(const char *model_path, size_t model_len,
                         const char *mmproj_path, size_t mmproj_len,
                         int32_t use_gpu, char *err, size_t err_cap) {
    if (err && err_cap) err[0] = '\0';
    char *mp = (char *)malloc(model_len + 1);
    char *pp = (char *)malloc(mmproj_len + 1);
    if (!mp || !pp) { free(mp); free(pp); return 0; }
    memcpy(mp, model_path, model_len); mp[model_len] = '\0';
    memcpy(pp, mmproj_path, mmproj_len); pp[mmproj_len] = '\0';
    te_load_params p = te_load_params_default();
    p.model_path = mp;
    p.mmproj_path = pp;
    p.use_gpu = use_gpu;
    te_engine *e = te_load(&p, err, err_cap);
    free(mp);
    free(pp);
    return (uint64_t)(uintptr_t)e;
}

void btm_engine_free(uint64_t handle) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    if (e) te_free(e);
}

int32_t btm_engine_sample_rate(uint64_t handle) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    return e ? te_sample_rate(e) : 0;
}

int32_t btm_engine_channels(uint64_t handle) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    return e ? te_channels(e) : 1;
}

int32_t btm_engine_voice_count(uint64_t handle) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    return e ? te_voice_count(e) : 0;
}

uint64_t btm_engine_voice_name(uint64_t handle, int32_t idx, char *out, size_t cap) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    if (!e) return 0;
    const char *name = te_voice_name(e, idx);
    if (!name) return 0;
    size_t n = strlen(name);
    if (out && cap) {
        size_t w = n < cap - 1 ? n : cap - 1;
        memcpy(out, name, w);
        out[w] = '\0';
    }
    return (uint64_t)n;
}

typedef struct SynthCollect {
    float *samples;
    size_t len;
    size_t cap;
    int failed;
} SynthCollect;

static int32_t btm_synth_cb(void *user, const float *pcm, size_t n) {
    SynthCollect *c = (SynthCollect *)user;
    if (n == 0) return 0;
    if (c->len + n > c->cap) {
        size_t cap = c->cap ? c->cap : 4096;
        while (cap < c->len + n) cap *= 2;
        float *next = (float *)realloc(c->samples, cap * sizeof(float));
        if (!next) { c->failed = 1; return 1; }
        c->samples = next;
        c->cap = cap;
    }
    memcpy(c->samples + c->len, pcm, n * sizeof(float));
    c->len += n;
    return 0;
}

uint64_t btm_engine_synth(uint64_t handle,
                          const char *text, size_t text_len,
                          const char *voice, size_t voice_len,
                          float speed, char *err, size_t err_cap) {
    te_engine *e = (te_engine *)(uintptr_t)handle;
    if (!e) return 0;
    char *t = (char *)malloc(text_len + 1);
    char *v = (char *)malloc(voice_len + 1);
    if (!t || !v) { free(t); free(v); return 0; }
    memcpy(t, text, text_len); t[text_len] = '\0';
    memcpy(v, voice, voice_len); v[voice_len] = '\0';
    SynthCollect c = {0};
    te_synth_params sp = te_synth_params_default();
    sp.text = t;
    sp.voice = v;
    sp.speed = speed;
    int32_t rc = te_synthesize(e, &sp, btm_synth_cb, &c, NULL, err, err_cap);
    free(t);
    free(v);
    if (rc != 0 && rc != 2) {
        free(c.samples);
        return 0;
    }
    if (c.failed) {
        free(c.samples);
        return 0;
    }
    BtmPcm *out = (BtmPcm *)malloc(sizeof(BtmPcm));
    if (!out) { free(c.samples); return 0; }
    out->samples = c.samples;
    out->len = c.len;
    return (uint64_t)(uintptr_t)out;
}

uint64_t btm_pcm_len(uint64_t handle) {
    BtmPcm *p = (BtmPcm *)(uintptr_t)handle;
    return p ? (uint64_t)p->len : 0;
}

uint64_t btm_pcm_copy(uint64_t handle, float *out, size_t cap) {
    BtmPcm *p = (BtmPcm *)(uintptr_t)handle;
    if (!p || !out) return 0;
    size_t n = p->len < cap ? p->len : cap;
    if (n) memcpy(out, p->samples, n * sizeof(float));
    return (uint64_t)n;
}

void btm_pcm_free(uint64_t handle) {
    BtmPcm *p = (BtmPcm *)(uintptr_t)handle;
    if (!p) return;
    free(p->samples);
    free(p);
}

/* ---------------------------------------------------------------- summary LLM */

uint64_t btm_llm_load(const char *model_path, size_t model_len, int32_t use_gpu,
                      char *err, size_t err_cap) {
    if (err && err_cap) err[0] = '\0';
    char *mp = (char *)malloc(model_len + 1);
    if (!mp) return 0;
    memcpy(mp, model_path, model_len); mp[model_len] = '\0';
    te_llm *l = te_llm_load(mp, use_gpu, err, err_cap);
    free(mp);
    return (uint64_t)(uintptr_t)l;
}

void btm_llm_free(uint64_t handle) {
    te_llm *l = (te_llm *)(uintptr_t)handle;
    if (l) te_llm_free(l);
}

int32_t btm_llm_generate(uint64_t handle,
                         const char *prompt, size_t prompt_len,
                         int32_t max_tokens, char *out, size_t out_cap,
                         char *err, size_t err_cap) {
    te_llm *l = (te_llm *)(uintptr_t)handle;
    if (!l) return -1;
    char *p = (char *)malloc(prompt_len + 1);
    if (!p) return -1;
    memcpy(p, prompt, prompt_len); p[prompt_len] = '\0';
    int32_t n = te_llm_generate(l, p, max_tokens, out, out_cap, err, err_cap);
    free(p);
    return n;
}

/* ---------------------------------------------------------------- speech recognizer */

uint64_t btm_asr_load(const char *model_path, size_t model_len,
                      const char *mmproj_path, size_t mmproj_len,
                      int32_t use_gpu, char *err, size_t err_cap) {
    if (err && err_cap) err[0] = '\0';
    char *mp = (char *)malloc(model_len + 1);
    char *pp = (char *)malloc(mmproj_len + 1);
    if (!mp || !pp) { free(mp); free(pp); return 0; }
    memcpy(mp, model_path, model_len); mp[model_len] = '\0';
    memcpy(pp, mmproj_path, mmproj_len); pp[mmproj_len] = '\0';
    te_asr *a = te_asr_load(mp, pp, use_gpu, err, err_cap);
    free(mp);
    free(pp);
    return (uint64_t)(uintptr_t)a;
}

void btm_asr_free(uint64_t handle) {
    te_asr *a = (te_asr *)(uintptr_t)handle;
    if (a) te_asr_free(a);
}

int32_t btm_asr_sample_rate(uint64_t handle) {
    te_asr *a = (te_asr *)(uintptr_t)handle;
    return a ? te_asr_sample_rate(a) : 0;
}

int32_t btm_asr_transcribe(uint64_t handle,
                           const float *pcm, size_t n_samples,
                           const char *hint, size_t hint_len,
                           char *out, size_t out_cap,
                           char *err, size_t err_cap) {
    te_asr *a = (te_asr *)(uintptr_t)handle;
    if (!a) return -1;
    char *h = (char *)malloc(hint_len + 1);
    if (!h) return -1;
    memcpy(h, hint, hint_len); h[hint_len] = '\0';
    int32_t n = te_asr_transcribe(a, pcm, n_samples, h, out, out_cap, err, err_cap);
    free(h);
    return n;
}

/* ---------------------------------------------------------------- audio output */

uint64_t btm_audio_create(double sample_rate, int32_t channels, uint64_t host) {
    BtmAudioUser *u = (BtmAudioUser *)malloc(sizeof(BtmAudioUser));
    if (!u) return 0;
    u->host = host;
    u->channels = channels > 0 ? channels : 1;
    int32_t st = 0;
    ta_player *p = ta_player_create(sample_rate, channels, btm_pull_trampoline, u, &st);
    if (!p) { free(u); return 0; }
    BtmAudioWrap *w = (BtmAudioWrap *)malloc(sizeof(BtmAudioWrap));
    if (!w) { ta_player_free(p); free(u); return 0; }
    w->player = p;
    w->user = u;
    return (uint64_t)(uintptr_t)w;
}

int32_t btm_audio_start(uint64_t handle) {
    BtmAudioWrap *w = (BtmAudioWrap *)(uintptr_t)handle;
    return w ? ta_player_start(w->player) : -1;
}

int32_t btm_audio_pause(uint64_t handle) {
    BtmAudioWrap *w = (BtmAudioWrap *)(uintptr_t)handle;
    return w ? ta_player_pause(w->player) : -1;
}

int32_t btm_audio_is_running(uint64_t handle) {
    BtmAudioWrap *w = (BtmAudioWrap *)(uintptr_t)handle;
    return w ? ta_player_is_running(w->player) : 0;
}

void btm_audio_free(uint64_t handle) {
    BtmAudioWrap *w = (BtmAudioWrap *)(uintptr_t)handle;
    if (!w) return;
    ta_player_free(w->player);
    free(w->user);
    free(w);
}

/* ---------------------------------------------------------------- process exit */

void btm_prepare_exit(void) {
    fflush(NULL);
    _exit(0);
}
