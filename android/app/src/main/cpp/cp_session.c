// Clean Page for Android: see cp_session.h.
#include "cp_session.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

struct CPSession {
    uint8_t *page; int32_t pw, ph;        // the straightened page at full size
    uint8_t *preview; int32_t vw, vh;     // the same, at most PREVIEW_MAX px on its long side (may alias page)
    CPField *field;
    CPAnalysis analysis;
    float quad[8];
    int32_t found;
};

enum { FIND_MAX = 1280, PREVIEW_MAX = 1600 };

static uint8_t *shrink(const uint8_t *src, int32_t w, int32_t h, int32_t stride, int32_t maxSide, int32_t *ow, int32_t *oh) {
    double k = (double)maxSide / (w > h ? w : h);
    if (k >= 1) k = 1;
    int32_t dw = (int32_t)lround(w * k), dh = (int32_t)lround(h * k);
    if (dw < 1) dw = 1;
    if (dh < 1) dh = 1;
    uint8_t *d = (uint8_t *)malloc((size_t)dw * dh * 4);
    if (!d) return NULL;
    cp_resize(src, w, h, stride, d, dw, dh, dw * 4);
    *ow = dw; *oh = dh;
    return d;
}

static int whole_frame(const float *q, int32_t w, int32_t h) {
    const float full[8] = {0, 0, (float)w, 0, (float)w, (float)h, 0, (float)h};
    for (int i = 0; i < 8; i++) if (fabsf(q[i] - full[i]) > 1.5f) return 0;
    return 1;
}

CPSession *cps_open(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, const float *quad) {
    if (!rgba || w < 16 || h < 16) return NULL;
    CPSession *s = (CPSession *)calloc(1, sizeof(CPSession));
    if (!s) return NULL;
    float inset = 0;
    if (quad) {
        memcpy(s->quad, quad, sizeof s->quad);
        s->found = whole_frame(quad, w, h) ? 0 : 1;
    } else {
        // find the page on a copy about 1280 px across (the size the Mac and desktop apps use), then scale up
        int32_t sw, sh;
        uint8_t *small = shrink(rgba, w, h, stride, FIND_MAX, &sw, &sh);
        if (!small) { free(s); return NULL; }
        float q[8];
        s->found = cp_find_page(small, sw, sh, sw * 4, q) == 1;
        free(small);
        float kx = (float)w / sw, ky = (float)h / sh;
        for (int i = 0; i < 4; i++) {
            float x = q[2 * i] * kx, y = q[2 * i + 1] * ky;
            s->quad[2 * i] = x < 0 ? 0 : x > w ? (float)w : x;
            s->quad[2 * i + 1] = y < 0 ? 0 : y > h ? (float)h : y;
        }
        if (s->found && whole_frame(s->quad, w, h)) s->found = 0;
        inset = 0.003f;   // found outlines are shaved a little, corners placed by hand never
    }
    int32_t pw = 0, ph = 0;
    if (s->found) cp_straighten_size(s->quad, inset, &pw, &ph);
    if (s->found && pw >= 16 && ph >= 16 && (int64_t)pw * ph <= 100000000) {
        s->page = (uint8_t *)malloc((size_t)pw * ph * 4);
        if (!s->page) { free(s); return NULL; }
        cp_straighten(rgba, w, h, stride, s->quad, inset, s->page, pw, ph, pw * 4);
    } else {
        // no outline (or a useless one): the whole photo is the page
        const float full[8] = {0, 0, (float)w, 0, (float)w, (float)h, 0, (float)h};
        memcpy(s->quad, full, sizeof full);
        s->found = 0;
        pw = w; ph = h;
        s->page = (uint8_t *)malloc((size_t)pw * ph * 4);
        if (!s->page) { free(s); return NULL; }
        for (int32_t y = 0; y < h; y++) memcpy(s->page + (size_t)y * pw * 4, rgba + (size_t)y * stride, (size_t)w * 4);
    }
    s->pw = pw; s->ph = ph;
    s->field = cp_analyze(s->page, pw, ph, pw * 4, &s->analysis);
    if (!s->field) { cps_close(s); return NULL; }
    if ((pw > ph ? pw : ph) > PREVIEW_MAX) {
        s->preview = shrink(s->page, pw, ph, pw * 4, PREVIEW_MAX, &s->vw, &s->vh);
        if (!s->preview) { cps_close(s); return NULL; }
    } else {
        s->preview = s->page; s->vw = pw; s->vh = ph;
    }
    return s;
}

void cps_close(CPSession *s) {
    if (!s) return;
    if (s->field) cp_field_free(s->field);
    if (s->preview && s->preview != s->page) free(s->preview);
    free(s->page);
    free(s);
}

int32_t cps_quad(const CPSession *s, float *quad) {
    memcpy(quad, s->quad, sizeof s->quad);
    return s->found;
}

CPAnalysis cps_analysis(const CPSession *s) { return s->analysis; }

void cps_page_size(const CPSession *s, int32_t *w, int32_t *h) { *w = s->pw; *h = s->ph; }

void cps_auto_margins(const CPSession *s, int32_t *sides) {
    sides[0] = !s->analysis.bleedL; sides[1] = !s->analysis.bleedR;
    sides[2] = !s->analysis.bleedT; sides[3] = !s->analysis.bleedB;
}

double cps_preview_scale(const CPSession *s) { return (double)s->vw / s->pw; }

void cps_layout(const CPSession *s, int32_t keepPage, float margin, const int32_t *sides, CPRect *mainRect, CPRect *igRect) {
    // the person's choices rewrite the bleed flags, as Engine.adjustedAnalysis does on the Mac and iPhone
    CPAnalysis a = s->analysis;
    if (sides) {
        if (sides[0] >= 0) a.bleedL = !sides[0];
        if (sides[1] >= 0) a.bleedR = !sides[1];
        if (sides[2] >= 0) a.bleedT = !sides[2];
        if (sides[3] >= 0) a.bleedB = !sides[3];
    }
    CPRect m, ig;
    cp_layout(&a, s->pw, s->ph, keepPage, margin, &m, &ig);
    if (mainRect) *mainRect = m;
    if (igRect) *igRect = ig;
}

CPTone cps_tone(float whitening, float contrast, float vividness) {
    float k0 = 0.975f - 0.12f * whitening;
    CPTone t = {k0, k0 + 0.06f, contrast, vividness};
    return t;
}

int32_t cps_render(const CPSession *s, CPRect r, const CPTone *tone, uint8_t *out, int32_t outW, int32_t outH, int32_t outStride) {
    if (!s || !out || r.w <= 0 || r.h <= 0 || outW <= 0 || outH <= 0) return 1;
    // Render from the preview copy when the picture asked for is no bigger than the region there, else from the
    // full page. cp_render works 1:1 on a page buffer of any scale; the result is then resized to outW x outH.
    const uint8_t *src = s->page; int32_t sw = s->pw, sh = s->ph;
    double k = 1;
    if (s->preview != s->page && (double)outW <= r.w * (double)s->vw / s->pw + 0.5) {
        src = s->preview; sw = s->vw; sh = s->vh; k = (double)s->vw / s->pw;
    }
    int32_t rx = (int32_t)lround(r.x * k), ry = (int32_t)lround(r.y * k);
    int32_t rw = (int32_t)lround(r.w * k), rh = (int32_t)lround(r.h * k);
    if (rw < 1) rw = 1;
    if (rh < 1) rh = 1;
    CPAnalysis a = s->analysis;
    if (rw == outW && rh == outH) {
        cp_render(s->field, &a, src, sw, sh, sw * 4, rx, ry, out, outW, outH, outStride, tone);
        return 0;
    }
    uint8_t *tmp = (uint8_t *)malloc((size_t)rw * rh * 4);
    if (!tmp) return 2;
    cp_render(s->field, &a, src, sw, sh, sw * 4, rx, ry, tmp, rw, rh, rw * 4, tone);
    cp_resize(tmp, rw, rh, rw * 4, out, outW, outH, outStride);
    free(tmp);
    return 0;
}
