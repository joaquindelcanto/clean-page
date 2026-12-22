// Clean Page core. See cleanpage_core.h.
#include "cleanpage_core.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define CP_WORK 1024          /* analysis resolution, long side */
#define TONE_N 16384
#define TONE_MAX 1.5f

struct CPField { int wr, hr; float *gain; float *erase; };

static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline int imax(int a, int b) { return a > b ? a : b; }
static inline int imin(int a, int b) { return a < b ? a : b; }
static inline int oddi(float x) { int k = (int)lroundf(x); if (k < 3) k = 3; return k | 1; }
static float srgb_to_lin(float v) { return v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); }
static float lin_to_srgb(float v) { if (v < 0) v = 0; return v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1.0f / 2.4f) - 0.055f; }

CPTone cp_default_tone(void) { CPTone t = {0.915f, 0.975f, 1.0f, 1.0f}; return t; }

static float tone_curve(float v, const CPTone *t) {
    v = clampf(v, 0, 1);
    float span = t->knee1 - t->knee0; if (span < 1e-3f) span = 1e-3f;
    float k = clampf((v - t->knee0) / span, 0, 1); k = k * k * (3 - 2 * k);
    float o = v + (1 - v) * k;
    if (t->contrast != 1.0f) o = powf(o, t->contrast);
    return o;
}

/* ------------------------------------------------------------------ resize */
typedef void (*row_fn)(void *ctx, int y, const float *row /* dw*4, 0..255 */);

static void hrow_area(const uint8_t *s, int sw, float *d, int dw) {
    double sx = (double)sw / dw;
    for (int o = 0; o < dw; o++) {
        double a = o * sx, b = (o + 1) * sx; int i0 = (int)a, i1 = (int)ceil(b); if (i1 > sw) i1 = sw;
        float acc[4] = {0, 0, 0, 0}; float tot = 0;
        for (int i = i0; i < i1; i++) {
            float wgt = (float)(fmin(b, i + 1.0) - fmax(a, (double)i)); if (wgt <= 0) continue;
            const uint8_t *p = s + 4 * i; acc[0] += wgt * p[0]; acc[1] += wgt * p[1]; acc[2] += wgt * p[2]; acc[3] += wgt * p[3]; tot += wgt;
        }
        if (tot <= 0) tot = 1;
        d[4 * o] = acc[0] / tot; d[4 * o + 1] = acc[1] / tot; d[4 * o + 2] = acc[2] / tot; d[4 * o + 3] = acc[3] / tot;
    }
}
static void hrow_lin(const uint8_t *s, int sw, float *d, int dw) {
    double sx = (double)sw / dw;
    for (int o = 0; o < dw; o++) {
        double u = (o + 0.5) * sx - 0.5; if (u < 0) u = 0; if (u > sw - 1) u = sw - 1;
        int i0 = (int)u, i1 = imin(i0 + 1, sw - 1); float f = (float)(u - i0);
        for (int c = 0; c < 4; c++) d[4 * o + c] = s[4 * i0 + c] * (1 - f) + s[4 * i1 + c] * f;
    }
}
static void resize_rows(const uint8_t *src, int sw, int sh, int sstride, int dw, int dh, row_fn emit, void *ctx) {
    int area = (dw <= sw && dh <= sh);
    float *acc = (float *)malloc(sizeof(float) * dw * 4), *hr = (float *)malloc(sizeof(float) * dw * 4), *hr2 = (float *)malloc(sizeof(float) * dw * 4);
    double sy = (double)sh / dh; int cached = -1;
    for (int y = 0; y < dh; y++) {
        if (area) {
            double a = y * sy, b = (y + 1) * sy; int i0 = (int)a, i1 = (int)ceil(b); if (i1 > sh) i1 = sh;
            memset(acc, 0, sizeof(float) * dw * 4); float tot = 0;
            for (int i = i0; i < i1; i++) {
                float wgt = (float)(fmin(b, i + 1.0) - fmax(a, (double)i)); if (wgt <= 0) continue;
                if (cached != i) { hrow_area(src + (size_t)i * sstride, sw, hr, dw); cached = i; }
                for (int k = 0; k < dw * 4; k++) acc[k] += wgt * hr[k];
                tot += wgt;
            }
            if (tot <= 0) tot = 1;
            for (int k = 0; k < dw * 4; k++) acc[k] /= tot;
        } else {
            double v = (y + 0.5) * sy - 0.5; if (v < 0) v = 0; if (v > sh - 1) v = sh - 1;
            int i0 = (int)v, i1 = imin(i0 + 1, sh - 1); float f = (float)(v - i0);
            hrow_lin(src + (size_t)i0 * sstride, sw, hr, dw); hrow_lin(src + (size_t)i1 * sstride, sw, hr2, dw);
            for (int k = 0; k < dw * 4; k++) acc[k] = hr[k] * (1 - f) + hr2[k] * f;
        }
        emit(ctx, y, acc);
    }
    free(acc); free(hr); free(hr2);
}
typedef struct { uint8_t *dst; int dw, stride; } emit8_ctx;
static void emit8(void *c, int y, const float *row) {
    emit8_ctx *e = (emit8_ctx *)c; uint8_t *d = e->dst + (size_t)y * e->stride;
    for (int k = 0; k < e->dw * 4; k++) d[k] = (uint8_t)clampf(row[k] + 0.5f, 0, 255);
}
void cp_resize(const uint8_t *src, int32_t sw, int32_t sh, int32_t sstride, uint8_t *dst, int32_t dw, int32_t dh, int32_t dstride) {
    emit8_ctx e = {dst, dw, dstride}; resize_rows(src, sw, sh, sstride, dw, dh, emit8, &e);
}
typedef struct { float *dst; int dw; } emitf_ctx;     /* RGB float 0..1 */
static void emitf(void *c, int y, const float *row) {
    emitf_ctx *e = (emitf_ctx *)c; float *d = e->dst + (size_t)y * e->dw * 3;
    for (int x = 0; x < e->dw; x++) { d[3 * x] = row[4 * x] / 255.f; d[3 * x + 1] = row[4 * x + 1] / 255.f; d[3 * x + 2] = row[4 * x + 2] / 255.f; }
}

/* ------------------------------------------------------------------ filters (interleaved float images) */
static void gauss_direct(float *img, int w, int h, int nch, float sigma) {
    int r = (int)ceilf(3 * sigma); if (r < 1) r = 1;
    float *k = (float *)malloc(sizeof(float) * (2 * r + 1)); float sum = 0;
    for (int i = -r; i <= r; i++) { k[i + r] = expf(-(float)(i * i) / (2 * sigma * sigma)); sum += k[i + r]; }
    for (int i = 0; i <= 2 * r; i++) k[i] /= sum;
    int n = imax(w, h); float *line = (float *)malloc(sizeof(float) * n * nch);
    for (int y = 0; y < h; y++) {                       /* rows */
        float *row = img + (size_t)y * w * nch; memcpy(line, row, sizeof(float) * w * nch);
        for (int x = 0; x < w; x++) for (int c = 0; c < nch; c++) {
            float a = 0; for (int i = -r; i <= r; i++) { int xx = x + i; if (xx < 0) xx = 0; if (xx >= w) xx = w - 1; a += k[i + r] * line[xx * nch + c]; }
            row[x * nch + c] = a;
        }
    }
    for (int x = 0; x < w; x++) {                       /* columns */
        for (int y = 0; y < h; y++) memcpy(line + y * nch, img + ((size_t)y * w + x) * nch, sizeof(float) * nch);
        for (int y = 0; y < h; y++) for (int c = 0; c < nch; c++) {
            float a = 0; for (int i = -r; i <= r; i++) { int yy = y + i; if (yy < 0) yy = 0; if (yy >= h) yy = h - 1; a += k[i + r] * line[yy * nch + c]; }
            img[((size_t)y * w + x) * nch + c] = a;
        }
    }
    free(k); free(line);
}
static void gauss_blur(float *img, int w, int h, int nch, float sigma) {
    if (sigma < 0.3f) return;
    int f = (int)(sigma / 3.0f);
    if (f < 2) { gauss_direct(img, w, h, nch, sigma); return; }
    int dw = (w + f - 1) / f, dh = (h + f - 1) / f;      /* shrink, blur, enlarge: keeps large blurs cheap */
    float *sm = (float *)calloc((size_t)dw * dh * nch, sizeof(float)); int *cnt = (int *)calloc((size_t)dw * dh, sizeof(int));
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        size_t j = (size_t)(y / f) * dw + x / f; cnt[j]++;
        for (int c = 0; c < nch; c++) sm[j * nch + c] += img[((size_t)y * w + x) * nch + c];
    }
    for (size_t j = 0; j < (size_t)dw * dh; j++) for (int c = 0; c < nch; c++) sm[j * nch + c] /= (float)cnt[j];
    gauss_direct(sm, dw, dh, nch, sigma / f);
    for (int y = 0; y < h; y++) {
        float v = (y + 0.5f) / f - 0.5f; v = clampf(v, 0, (float)(dh - 1)); int y0 = (int)v, y1 = imin(y0 + 1, dh - 1); float fy = v - y0;
        for (int x = 0; x < w; x++) {
            float u = (x + 0.5f) / f - 0.5f; u = clampf(u, 0, (float)(dw - 1)); int x0 = (int)u, x1 = imin(x0 + 1, dw - 1); float fx = u - x0;
            for (int c = 0; c < nch; c++) {
                float a = sm[((size_t)y0 * dw + x0) * nch + c] * (1 - fx) + sm[((size_t)y0 * dw + x1) * nch + c] * fx;
                float b = sm[((size_t)y1 * dw + x0) * nch + c] * (1 - fx) + sm[((size_t)y1 * dw + x1) * nch + c] * fx;
                img[((size_t)y * w + x) * nch + c] = a * (1 - fy) + b * fy;
            }
        }
    }
    free(sm); free(cnt);
}
/* sliding-window min / max, window k (odd), clipped at the borders */
static void minmax_line(const float *in, float *out, int n, int k, int ismax, int *dq) {
    int r = k / 2, head = 0, tail = 0, next = 0;
    for (int i = 0; i < n; i++) {
        int hi = imin(n - 1, i + r);
        while (next <= hi) {
            float v = in[next];
            while (tail > head && (ismax ? in[dq[tail - 1]] <= v : in[dq[tail - 1]] >= v)) tail--;
            dq[tail++] = next; next++;
        }
        while (dq[head] < i - r) head++;
        out[i] = in[dq[head]];
    }
}
static void minmax(float *img, int w, int h, int nch, int k, int ismax) {
    int n = imax(w, h); float *a = (float *)malloc(sizeof(float) * n), *b = (float *)malloc(sizeof(float) * n); int *dq = (int *)malloc(sizeof(int) * n);
    for (int c = 0; c < nch; c++) {
        for (int y = 0; y < h; y++) {
            float *row = img + (size_t)y * w * nch + c;
            for (int x = 0; x < w; x++) a[x] = row[x * nch];
            minmax_line(a, b, w, k, ismax, dq);
            for (int x = 0; x < w; x++) row[x * nch] = b[x];
        }
        for (int x = 0; x < w; x++) {
            for (int y = 0; y < h; y++) a[y] = img[((size_t)y * w + x) * nch + c];
            minmax_line(a, b, h, k, ismax, dq);
            for (int y = 0; y < h; y++) img[((size_t)y * w + x) * nch + c] = b[y];
        }
    }
    free(a); free(b); free(dq);
}
static void box_mean(float *img, int w, int h, int k) {     /* single channel, clipped window */
    int r = k / 2, n = imax(w, h); float *line = (float *)malloc(sizeof(float) * n);
    for (int y = 0; y < h; y++) {
        float *row = img + (size_t)y * w; memcpy(line, row, sizeof(float) * w);
        for (int x = 0; x < w; x++) { float a = 0; int c = 0; for (int i = imax(0, x - r); i <= imin(w - 1, x + r); i++) { a += line[i]; c++; } row[x] = a / c; }
    }
    for (int x = 0; x < w; x++) {
        for (int y = 0; y < h; y++) line[y] = img[(size_t)y * w + x];
        for (int y = 0; y < h; y++) { float a = 0; int c = 0; for (int i = imax(0, y - r); i <= imin(h - 1, y + r); i++) { a += line[i]; c++; } img[(size_t)y * w + x] = a / c; }
    }
    free(line);
}
/* 8-connected components of a 0/1 float mask; returns label count (labels 1..count) */
static int label_cc(const float *mask, int w, int h, int *lab) {
    int count = 0; int *stack = (int *)malloc(sizeof(int) * (size_t)w * h);
    memset(lab, 0, sizeof(int) * (size_t)w * h);
    for (int s = 0; s < w * h; s++) {
        if (mask[s] <= 0.5f || lab[s]) continue;
        int sp = 0; stack[sp++] = s; lab[s] = ++count;
        while (sp) {
            int p = stack[--sp], px = p % w, py = p / w;
            for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
                int xx = px + dx, yy = py + dy; if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
                int q = yy * w + xx; if (mask[q] > 0.5f && !lab[q]) { lab[q] = count; stack[sp++] = q; }
            }
        }
    }
    free(stack); return count;
}
static float hist_quantile(const int *hist, int bins, long total, float q, float maxv) {
    long target = (long)(q * total), acc = 0;
    for (int i = 0; i < bins; i++) { acc += hist[i]; if (acc > target) return (i + 0.5f) * maxv / bins; }
    return maxv;
}

/* ------------------------------------------------------------------ page detection */
/* The blob's extreme points along the diagonals sit inside the real corners, because cleaning up the blob
   rounds them off (and a corner can be cut through the artwork). Fit a straight line to the middle part of
   each side of the blob instead, and put the corners where neighbouring lines meet. q: TL,TR,BR,BL (x,y). */
static void refine_quad(const int *lab, int bi, int w, int h, float *q) {
    int n = imax(w, h), cap = 2 * (w + h) + 64;
    float *px = (float *)malloc(sizeof(float) * 4 * cap), *py = (float *)malloc(sizeof(float) * 4 * cap);
    int cnt[4] = {0, 0, 0, 0};
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        if (lab[y * w + x] != bi) continue;
        int edge = x == 0 || y == 0 || x == w - 1 || y == h - 1 ||
                   lab[y * w + x - 1] != bi || lab[y * w + x + 1] != bi || lab[(y - 1) * w + x] != bi || lab[(y + 1) * w + x] != bi;
        if (!edge) continue;
        float X = x + 0.5f, Y = y + 0.5f; int best = -1; float bd = 0.06f * n;
        for (int i = 0; i < 4; i++) {
            float ax = q[2 * i], ay = q[2 * i + 1], bx = q[2 * ((i + 1) % 4)], by = q[2 * ((i + 1) % 4) + 1];
            float dx = bx - ax, dy = by - ay, L2 = dx * dx + dy * dy; if (L2 < 1) continue;
            float t = ((X - ax) * dx + (Y - ay) * dy) / L2;
            if (t < 0.12f || t > 0.88f) continue;                      /* corners are rounded: use the middle of each side */
            float d = fabsf((X - ax) * dy - (Y - ay) * dx) / sqrtf(L2);
            if (d < bd) { bd = d; best = i; }
        }
        if (best >= 0 && cnt[best] < cap) { px[best * cap + cnt[best]] = X; py[best * cap + cnt[best]] = Y; cnt[best]++; }
    }
    float lc[4][2], ld[4][2]; int ok[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4; i++) {
        if (cnt[i] < 20) continue;
        float *X = px + i * cap, *Y = py + i * cap; int m = cnt[i];
        char *use = (char *)malloc(m); memset(use, 1, m);
        float cx = 0, cy = 0, dx = 1, dy = 0;
        for (int it = 0; it < 4; it++) {                                /* least-squares line, dropping outliers (holes, notches) */
            double sx = 0, sy = 0, k = 0;
            for (int j = 0; j < m; j++) if (use[j]) { sx += X[j]; sy += Y[j]; k++; }
            if (k < 10) break;
            cx = (float)(sx / k); cy = (float)(sy / k);
            double sxx = 0, syy = 0, sxy = 0;
            for (int j = 0; j < m; j++) if (use[j]) { double a = X[j] - cx, b = Y[j] - cy; sxx += a * a; syy += b * b; sxy += a * b; }
            double ang = 0.5 * atan2(2 * sxy, sxx - syy); dx = (float)cos(ang); dy = (float)sin(ang);
            float *res = (float *)malloc(sizeof(float) * m); int r = 0;
            for (int j = 0; j < m; j++) res[r++] = fabsf((X[j] - cx) * dy - (Y[j] - cy) * dx);
            int hist[200] = {0}; for (int j = 0; j < m; j++) hist[imin(199, (int)(res[j] * 10))]++;
            float med = hist_quantile(hist, 200, m, 0.5f, 20.f), thr = fmaxf(1.5f, 3.f * med);
            for (int j = 0; j < m; j++) use[j] = res[j] <= thr;
            free(res);
        }
        free(use);
        lc[i][0] = cx; lc[i][1] = cy; ld[i][0] = dx; ld[i][1] = dy; ok[i] = 1;
    }
    for (int i = 0; i < 4; i++) {                                       /* corner i joins side i-1 and side i */
        int a = (i + 3) % 4, b = i;
        if (!ok[a] || !ok[b]) continue;
        float den = ld[a][0] * ld[b][1] - ld[a][1] * ld[b][0];
        if (fabsf(den) < 0.2f) continue;                                /* nearly parallel: no trustworthy corner */
        float t = ((lc[b][0] - lc[a][0]) * ld[b][1] - (lc[b][1] - lc[a][1]) * ld[b][0]) / den;
        float X = lc[a][0] + t * ld[a][0], Y = lc[a][1] + t * ld[a][1];
        /* rounding moves a corner by 1-2%; a bigger jump can mean a side was fitted to something lying next to
           the page (cream cloth beside Song of My Kingdom), so keep the original corner */
        if (hypotf(X - q[2 * i], Y - q[2 * i + 1]) > 0.02f * n) continue;
        q[2 * i] = clampf(X, 0, (float)w); q[2 * i + 1] = clampf(Y, 0, (float)h);
    }
    free(px); free(py);
}

int32_t cp_detect_page(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quad) {
    float full[8] = {0, 0, (float)w, 0, (float)w, (float)h, 0, (float)h}; memcpy(quad, full, sizeof(full));
    float s = 640.0f / imax(w, h); if (s > 1) s = 1;
    int sw = imax(8, (int)lroundf(w * s)), sh = imax(8, (int)lroundf(h * s)); size_t N = (size_t)sw * sh;
    float *rgb = (float *)malloc(sizeof(float) * N * 3); emitf_ctx e = {rgb, sw}; resize_rows(rgba, w, h, stride, sw, sh, emitf, &e);
    float *g = (float *)malloc(sizeof(float) * N);
    for (size_t i = 0; i < N; i++) g[i] = (rgb[3 * i] + rgb[3 * i + 1] + rgb[3 * i + 2]) / 3.0f;
    free(rgb); gauss_blur(g, sw, sh, 1, 1.5f);
    int hist[256] = {0}; for (size_t i = 0; i < N; i++) hist[(int)clampf(g[i] * 255.f, 0, 255)]++;
    double tot = 0; for (int i = 0; i < 256; i++) tot += (double)i * hist[i];
    double sumB = 0, wB = 0, best = -1; int thr = 127;                      /* Otsu */
    for (int t = 0; t < 256; t++) {
        wB += hist[t]; if (wB == 0) continue; double wF = (double)N - wB; if (wF == 0) break;
        sumB += (double)t * hist[t]; double mB = sumB / wB, mF = (tot - sumB) / wF, v = wB * wF * (mB - mF) * (mB - mF);
        if (v > best) { best = v; thr = t; }
    }
    float p95 = hist_quantile(hist, 256, (long)N, 0.95f, 256.f);
    float t = fmaxf((float)thr, 0.62f * p95) / 255.f;
    float *bw = (float *)malloc(sizeof(float) * N); double hi = 0, lo = 0; long nh = 0, nl = 0;
    for (size_t i = 0; i < N; i++) { bw[i] = g[i] > t ? 1.f : 0.f; if (bw[i] > 0) { hi += g[i]; nh++; } else { lo += g[i]; nl++; } }
    hi = nh ? hi / nh : 0; lo = nl ? lo / nl : 0;
    int found = 0;
    if (!((double)nh / N > 0.93 || (hi - lo) * 255 < 40)) {
        found = 2;
        int kc = oddi(0.02f * 640), ko = oddi(0.05f * 640);
        minmax(bw, sw, sh, 1, kc, 1); minmax(bw, sw, sh, 1, kc, 0);        /* close: heal strokes */
        minmax(bw, sw, sh, 1, ko, 0); minmax(bw, sw, sh, 1, ko, 1);        /* open: cut bridges to glare / cloth */
        int *lab = (int *)malloc(sizeof(int) * N); int cnt = label_cc(bw, sw, sh, lab);
        if (cnt > 0) {
            long *area = (long *)calloc(cnt + 1, sizeof(long)); for (size_t i = 0; i < N; i++) area[lab[i]]++;
            int bi = 1; for (int i = 2; i <= cnt; i++) if (area[i] > area[bi]) bi = i;
            if (area[bi] >= 0.15 * N) {
                /* corners = extreme points along the two diagonals */
                float q[8] = {0, 0, 0, 0, 0, 0, 0, 0}; float mn = 1e9f, mx = -1e9f, dmn = 1e9f, dmx = -1e9f;
                for (int y = 0; y < sh; y++) for (int x = 0; x < sw; x++) {
                    if (lab[y * sw + x] != bi) continue; float a = (float)(x + y), d = (float)(x - y);
                    if (a < mn) { mn = a; q[0] = (float)x; q[1] = (float)y; }
                    if (d > dmx) { dmx = d; q[2] = (float)x + 1; q[3] = (float)y; }
                    if (a > mx) { mx = a; q[4] = (float)x + 1; q[5] = (float)y + 1; }
                    if (d < dmn) { dmn = d; q[6] = (float)x; q[7] = (float)y + 1; }
                }
                refine_quad(lab, bi, sw, sh, q);
                double qa = 0; for (int i = 0; i < 4; i++) { int j = (i + 1) % 4; qa += (double)q[2 * i] * q[2 * j + 1] - (double)q[2 * j] * q[2 * i + 1]; }
                qa = fabs(qa) / 2;
                if (qa <= 0.93 * N && qa >= 0.15 * N) { for (int i = 0; i < 8; i++) quad[i] = q[i] / s; found = 1; }
            }
            free(area);
        }
        free(lab);
    }
    free(bw); free(g); return found;
}

/* ------------------------------------------------------------------ analysis */
static int trim_one(const float *prof, int n) {
    int lim = (int)(0.13f * n), start = imax(1, (int)(0.015f * n)), gap = imax(3, (int)(0.008f * n)), any = 0;
    for (int i = 0; i < start && i < n; i++) if (prof[i] > 0.2f) any = 1;
    if (!any) return 0;
    int last = 0;
    for (int i = 0; i < lim + gap && i < n; i++) {
        if (prof[i] > 0.10f) last = i + 1;
        else if (i - last >= gap) return last <= lim ? last + imax(2, (int)(0.004f * n)) : 0;
    }
    return 0;
}

CPField *cp_analyze(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, CPAnalysis *out) {
    memset(out, 0, sizeof(*out));
    float s = (float)CP_WORK / imax(w, h); if (s > 1) s = 1;
    int wr = imax(8, (int)lroundf(w * s)), hr = imax(8, (int)lroundf(h * s)), n = imax(wr, hr); size_t N = (size_t)wr * hr;
    float *lin = (float *)malloc(sizeof(float) * N * 3); emitf_ctx e = {lin, wr}; resize_rows(rgba, w, h, stride, wr, hr, emitf, &e);
    for (size_t i = 0; i < N * 3; i++) lin[i] = srgb_to_lin(lin[i]);
    float *den = (float *)malloc(sizeof(float) * N * 3); memcpy(den, lin, sizeof(float) * N * 3); gauss_blur(den, wr, hr, 3, 1.0f);

    /* local reference = morphological closing (removes strokes, keeps shadows) */
    float *closed = (float *)malloc(sizeof(float) * N * 3); memcpy(closed, den, sizeof(float) * N * 3);
    int kc = oddi(0.026f * n); minmax(closed, wr, hr, 3, kc, 1); minmax(closed, wr, hr, 3, kc, 0);

    /* bare paper = close to the reference in every channel, and smooth */
    float *Y = (float *)malloc(sizeof(float) * N), *mu = (float *)malloc(sizeof(float) * N), *m2 = (float *)malloc(sizeof(float) * N), *M = (float *)malloc(sizeof(float) * N);
    for (size_t i = 0; i < N; i++) Y[i] = 0.2126f * den[3 * i] + 0.7152f * den[3 * i + 1] + 0.0722f * den[3 * i + 2];
    gauss_blur(Y, wr, hr, 1, 1.2f);
    memcpy(mu, Y, sizeof(float) * N); gauss_blur(mu, wr, hr, 1, 4.0f);          /* local trend */
    for (size_t i = 0; i < N; i++) { float d = Y[i] / (mu[i] + 1e-4f) - 1.0f; mu[i] = 0; m2[i] = d * d; }
    box_mean(m2, wr, hr, 7);
    int *rh = (int *)calloc(2500, sizeof(int)); long nn = 0;
    for (size_t i = 0; i < N; i++) {
        float rmin = 1e9f, rmax = 0; for (int c = 0; c < 3; c++) { float r = den[3 * i + c] / (closed[3 * i + c] + 1e-4f); if (r < rmin) rmin = r; if (r > rmax) rmax = r; }
        float rel = sqrtf(m2[i]);
        Y[i] = rel; M[i] = (rmin > 0.93f && rmax < 1.10f) ? 1.f : 0.f;
        if (M[i] > 0) { rh[imin(2499, (int)(rel * 10000.f))]++; nn++; }
    }
    float thr = 0.03f; if (nn > 100) thr = fmaxf(0.03f, 2.5f * hist_quantile(rh, 2500, nn, 0.5f, 0.25f)); if (thr > 0.08f) thr = 0.08f;
    free(rh);
    for (size_t i = 0; i < N; i++) if (Y[i] >= thr) M[i] = 0;
    minmax(M, wr, hr, 1, 3, 0);
    /* A pale, even wash of colour (light pastel or paint) can pass the tests above: it is smooth and matches its
       own surroundings. Paper takes the colour of the light falling on it, which changes only gradually across
       the page, so a "paper" pixel whose colour (the balance of its channels) differs from the paper around it is
       artwork, not paper (user, Dec 21: a light pink sky whitened in one spot). Twice, as the first reference
       can still include some of the wash.
       The paper colour to compare with is taken only from where paper is plentiful: inside a large painted area
       the pale spots that pass the tests are scattered, and letting them set the reference made the wash look
       like paper (user, Dec 22: pale blue watercolour whitened in blotches). */
    {
        float *ref = (float *)malloc(sizeof(float) * N * 4), *dens = (float *)malloc(sizeof(float) * N);
        for (int it = 0; it < 2; it++) {
            memcpy(dens, M, sizeof(float) * N); gauss_blur(dens, wr, hr, 1, 0.015f * n);
            for (size_t i = 0; i < N; i++) {
                float m = M[i] * clampf((dens[i] - 0.45f) / 0.25f, 0, 1);
                ref[4 * i] = den[3 * i] * m; ref[4 * i + 1] = den[3 * i + 1] * m; ref[4 * i + 2] = den[3 * i + 2] * m; ref[4 * i + 3] = m;
            }
            gauss_blur(ref, wr, hr, 4, 0.08f * n);
            for (size_t i = 0; i < N; i++) {
                if (M[i] <= 0 || ref[4 * i + 3] < 1e-3f) continue;
                float q[3];
                for (int c = 0; c < 3; c++) q[c] = (den[3 * i + c] + 1e-4f) / (ref[4 * i + c] / ref[4 * i + 3] + 1e-4f);
                float rg = logf(q[0] / q[1]), bg = logf(q[2] / q[1]);
                if (fabsf(rg) > 0.10f || fabsf(bg) > 0.10f) M[i] = 0;
            }
        }
        free(ref); free(dens);
    }
    free(Y); free(mu); free(m2); free(closed);

    /* typical paper colour (fallback where no paper is near) */
    float med[3]; long cntM = 0; for (size_t i = 0; i < N; i++) if (M[i] > 0) cntM++;
    for (int c = 0; c < 3; c++) {
        int *hh = (int *)calloc(2048, sizeof(int)); long tot = 0;
        for (size_t i = 0; i < N; i++) if (cntM <= 50 || M[i] > 0) { hh[imin(2047, (int)(den[3 * i + c] * 2048.f / 1.5f))]++; tot++; }
        med[c] = hist_quantile(hh, 2048, tot, cntM > 50 ? 0.5f : 0.9f, 1.5f); free(hh);
    }
    /* paper/lighting field: masked blur at four scales, coarse to fine */
    float *bg = (float *)malloc(sizeof(float) * N * 3), *buf = (float *)malloc(sizeof(float) * N * 4);
    const float fr[5] = {0.30f, 0.10f, 0.035f, 0.012f, 0.006f};
    for (int j = 0; j < 5; j++) {
        for (size_t i = 0; i < N; i++) { float m = M[i]; buf[4 * i] = den[3 * i] * m; buf[4 * i + 1] = den[3 * i + 1] * m; buf[4 * i + 2] = den[3 * i + 2] * m; buf[4 * i + 3] = m; }
        gauss_blur(buf, wr, hr, 4, fr[j] * n);
        for (size_t i = 0; i < N; i++) {
            float d = buf[4 * i + 3], dd = d > 1e-4f ? d : 1e-4f;
            float wgt = j == 0 ? clampf(d / 0.02f, 0, 1) : clampf((d - 0.10f) / 0.30f, 0, 1);
            for (int c = 0; c < 3; c++) { float prev = j == 0 ? med[c] : bg[3 * i + c]; bg[3 * i + c] = prev * (1 - wgt) + (buf[4 * i + c] / dd) * wgt; }
        }
    }
    free(buf);
    gauss_blur(bg, wr, hr, 3, 0.003f * n);
    {   /* calibration: typical bare paper should land exactly on 1.0 (grainy paper biases the estimate bright) */
        float *zone = (float *)malloc(sizeof(float) * N); gauss_blur(den, wr, hr, 3, 2.0f);
        for (size_t i = 0; i < N; i++) { float m = 1e9f; for (int c = 0; c < 3; c++) { float r = den[3 * i + c] / (bg[3 * i + c] + 1e-4f); if (r < m) m = r; } zone[i] = m > 0.80f ? 0.f : 1.f; }
        minmax(zone, wr, hr, 1, oddi(0.02f * n), 1);                            /* keep away from ink */
        float cal[3] = {1, 1, 1}; long zc = 0; for (size_t i = 0; i < N; i++) if (zone[i] < 0.5f) zc++;
        if (zc > (long)(N / 50)) for (int c = 0; c < 3; c++) {
            int *hh = (int *)calloc(2000, sizeof(int));
            for (size_t i = 0; i < N; i++) if (zone[i] < 0.5f) hh[imin(1999, (int)(den[3 * i + c] / (bg[3 * i + c] + 1e-4f) * 1000.f))]++;
            cal[c] = clampf(hist_quantile(hh, 2000, zc, 0.5f, 2.0f), 0.90f, 1.05f); free(hh);
        }
        for (size_t i = 0; i < N; i++) for (int c = 0; c < 3; c++) bg[3 * i + c] *= cal[c];
        free(zone);
    }
    free(den);
    CPField *f = (CPField *)calloc(1, sizeof(CPField)); f->wr = wr; f->hr = hr; f->gain = bg;
    for (size_t i = 0; i < N * 3; i++) bg[i] = 1.0f / (bg[i] > 1e-4f ? bg[i] : 1e-4f);

    /* cleaned small image (min channel is all we need) */
    CPTone dt = cp_default_tone(); float *cmin = (float *)malloc(sizeof(float) * N), *chroma = (float *)malloc(sizeof(float) * N);
    for (size_t i = 0; i < N; i++) {
        float m = 1e9f, M = 0; for (int c = 0; c < 3; c++) { float v = tone_curve(lin_to_srgb(clampf(lin[3 * i + c] * f->gain[3 * i + c], 0, TONE_MAX)), &dt); if (v < m) m = v; if (v > M) M = v; }
        cmin[i] = m; chroma[i] = M - m;
    }
    free(lin);

    /* step past binding holes / table slivers */
    float *prof = (float *)malloc(sizeof(float) * n);
    int t4[4];
    for (int side = 0; side < 4; side++) {
        int len = side < 2 ? wr : hr, other = side < 2 ? hr : wr;
        for (int i = 0; i < len; i++) {
            int idx = (side == 1 || side == 3) ? len - 1 - i : i; long d = 0;
            for (int j = 0; j < other; j++) { float v = side < 2 ? cmin[(size_t)j * wr + idx] : cmin[(size_t)idx * wr + j]; if (v < 0.6f) d++; }
            prof[i] = (float)d / other;
        }
        t4[side] = trim_one(prof, len);
        if (t4[side] > 0) {
            /* Spiral coils, binding holes and table edges are grey or brown. If most of what would be cut away is
               colourful, it is artwork (a title written close to the edge), so keep it. */
            long dark = 0, colour = 0;
            for (int i = 0; i < t4[side]; i++) {
                int idx = (side == 1 || side == 3) ? len - 1 - i : i;
                for (int j = 0; j < other; j++) {
                    size_t g = side < 2 ? (size_t)j * wr + idx : (size_t)idx * wr + j;
                    if (cmin[g] < 0.6f) { dark++; if (chroma[g] > 0.35f) colour++; }
                }
            }
            if (dark > 0 && colour > 0.30f * dark) t4[side] = 0;
        }
    }
    free(prof);
    /* Artwork can reach into the binding strip (the tip of a stroke between the holes). Rather than cut it off with
       the strip, stop the cut just outside such artwork and paint out only the holes and coil around it. */
    float *pre = (float *)calloc(N, sizeof(float));
    if (t4[0] || t4[1] || t4[2] || t4[3]) {
        float *inkF = (float *)malloc(sizeof(float) * N); int *labF = (int *)malloc(sizeof(int) * N);
        for (size_t i = 0; i < N; i++) inkF[i] = cmin[i] < 0.85f ? 1.f : 0.f;
        int cntF = label_cc(inkF, wr, hr, labF);
        int *inBand = (int *)malloc(sizeof(int) * (cntF + 1)), *deep = (int *)malloc(sizeof(int) * (cntF + 1)), *outer = (int *)malloc(sizeof(int) * (cntF + 1));
        int reach = (int)(0.02f * n), pad = imax(2, (int)(0.005f * n));
        int band0[4] = {t4[0], t4[1], t4[2], t4[3]};
        for (int side = 0; side < 4; side++) {
            int t = t4[side]; if (t <= 0) continue;
            for (int i = 0; i <= cntF; i++) { inBand[i] = 0; deep[i] = 0; outer[i] = 1 << 30; }
            for (int y = 0; y < hr; y++) for (int x = 0; x < wr; x++) {
                int L = labF[(size_t)y * wr + x]; if (!L) continue;
                int d = side == 0 ? x : side == 1 ? wr - 1 - x : side == 2 ? y : hr - 1 - y;
                if (d < t) { inBand[L] = 1; if (d < outer[L]) outer[L] = d; }
                /* "deep" = well inside the page proper, clear of every edge strip (background lying along another
                   side, like the cloth above Messy Three, must not count as artwork) */
                if (x >= band0[0] + reach && wr - 1 - x >= band0[1] + reach && y >= band0[2] + reach && hr - 1 - y >= band0[3] + reach) deep[L] = 1;
            }
            int keepFrom = t;
            for (int i = 1; i <= cntF; i++) if (inBand[i] && deep[i] && outer[i] < keepFrom) keepFrom = outer[i];
            if (keepFrom >= t) continue;                                         /* nothing crosses the cut */
            int nt = imax(0, keepFrom - pad);
            for (int y = 0; y < hr; y++) for (int x = 0; x < wr; x++) {
                size_t g = (size_t)y * wr + x; int L = labF[g];
                int d = side == 0 ? x : side == 1 ? wr - 1 - x : side == 2 ? y : hr - 1 - y;
                if (d >= nt && d < t + pad && L && !(inBand[L] && deep[L])) pre[g] = 1.f;   /* holes, coil */
            }
            t4[side] = nt;
        }
        free(inkF); free(labF); free(inBand); free(deep); free(outer);
        minmax(pre, wr, hr, 1, 3, 1);
        for (size_t i = 0; i < N; i++) if (pre[i] > 0) cmin[i] = 1.f;            /* the rest of the analysis sees paper there */
    }
    int tL = t4[0], tR = t4[1], tT = t4[2], tB = t4[3], tw = wr - tL - tR, th = hr - tT - tB;
    if (tw < 16 || th < 16) { tL = tR = tT = tB = 0; tw = wr; th = hr; }
    out->trimL = (float)tL / wr; out->trimR = (float)tR / wr; out->trimT = (float)tT / hr; out->trimB = (float)tB / hr;

    /* artwork: groups of ink */
    size_t TN = (size_t)tw * th; int n2 = imax(tw, th);
    float *ink = (float *)calloc(TN, sizeof(float)), *raw = (float *)malloc(sizeof(float) * TN);
    for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) raw[(size_t)y * tw + x] = cmin[(size_t)(y + tT) * wr + x + tL] < 0.85f ? 1.f : 0.f;
    for (int y = 0; y + 1 < th; y++) for (int x = 0; x + 1 < tw; x++) {       /* 2x2 opening: drop single-pixel specks */
        size_t p = (size_t)y * tw + x;
        if (raw[p] > 0 && raw[p + 1] > 0 && raw[p + tw] > 0 && raw[p + tw + 1] > 0) ink[p] = ink[p + 1] = ink[p + tw] = ink[p + tw + 1] = 1.f;
    }
    int *lab = (int *)malloc(sizeof(int) * TN);
    float *junk = (float *)calloc(TN, sizeof(float)), *artg = (float *)calloc(TN, sizeof(float));
    int touch = imax(1, (int)(0.002f * n2));      /* "reaches the page boundary" */
    int thin = imax(2, (int)(0.015f * n2));       /* a sliver this shallow is never artwork */
    int band = (int)(0.07f * n2);                 /* deeper slivers must also be long and narrow along the edge */
    int near = imax(2, (int)(0.006f * n2));       /* "hugging the edge" for faint blobs */
    int bx0 = tw, by0 = th, bx1 = -1, by1 = -1;
    /* pass 0: lightly joined ink. Pieces that touch the boundary and are thin, or long and narrow along it
       (page-edge shadow lines, slivers of table), are junk and are removed from the ink.
       pass 1: ink grouped more generously. What is left is artwork; a group that reaches the boundary
       means the artwork runs off the page on that side. */
    for (int pass = 0; pass < 2; pass++) {
        memcpy(raw, ink, sizeof(float) * TN); minmax(raw, tw, th, 1, oddi((pass == 0 ? 0.006f : 0.0105f) * n2), 1);
        int cnt = label_cc(raw, tw, th, lab);
        int *st = (int *)malloc(sizeof(int) * 5 * (size_t)(cnt + 1));                       /* x0,y0,x1,y1,area of real ink */
        float *dk = (float *)malloc(sizeof(float) * (size_t)(cnt + 1));                     /* darkest value in the piece */
        char *mark = (char *)calloc(cnt + 1, 1);                                            /* 1 = junk, 2 = speck */
        for (int i = 0; i <= cnt; i++) { st[5 * i] = tw; st[5 * i + 1] = th; st[5 * i + 2] = -1; st[5 * i + 3] = -1; st[5 * i + 4] = 0; dk[i] = 1.f; }
        for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
            size_t p = (size_t)y * tw + x; if (ink[p] <= 0) continue; int *q = st + 5 * lab[p];
            if (x < q[0]) q[0] = x; if (y < q[1]) q[1] = y; if (x > q[2]) q[2] = x; if (y > q[3]) q[3] = y; q[4]++;
            float v = cmin[(size_t)(y + tT) * wr + x + tL]; if (v < dk[lab[p]]) dk[lab[p]] = v;
        }
        for (int i = 1; i <= cnt; i++) {
            int *q = st + 5 * i; if (q[2] < 0) { mark[i] = 2; continue; }
            int x0 = q[0], y0 = q[1], x1 = q[2] + 1, y1 = q[3] + 1, wd = x1 - x0, ht = y1 - y0, j = 0;
            int tl = x0 <= touch, tr = x1 >= tw - touch, tt = y0 <= touch, tb = y1 >= th - touch;
            if ((tl || tr) && !(tl && tr)) { int depth = tl ? x1 : tw - x0; if (depth <= thin || (depth <= band && ht >= 4 * depth)) j = 1; }
            if (!j && (tt || tb) && !(tt && tb)) { int depth = tt ? y1 : th - y0; if (depth <= thin || (depth <= band && wd >= 4 * depth)) j = 1; }
            /* a faint blob hugging the edge (leftover shadow) is junk too; real strokes have a dark core */
            if (!j && dk[i] >= 0.60f) {
                int nl = x0 <= near, nr = x1 >= tw - near, nt = y0 <= near, nb = y1 >= th - near;
                if ((nl && x1 <= band) || (nr && x0 >= tw - band) || (nt && y1 <= band) || (nb && y0 >= th - band)) j = 1;
            }
            if (j) { mark[i] = 1; continue; }
            if (pass == 0) continue;
            if (q[4] < 0.00004f * TN) { mark[i] = 2; continue; }                            /* specks */
            if (x0 < bx0) bx0 = x0; if (y0 < by0) by0 = y0; if (x1 > bx1) bx1 = x1; if (y1 > by1) by1 = y1;
        }
        if (pass == 1) {    /* how much of each side's length has artwork right at the boundary */
            int eg = imax(2, (int)(0.008f * n2)); int m = imax(tw, th);
            char *hit = (char *)calloc((size_t)4 * m, 1);
            for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
                size_t p = (size_t)y * tw + x; if (ink[p] <= 0 || mark[lab[p]] != 0) continue;
                if (x < eg) hit[y] = 1; if (x >= tw - eg) hit[m + y] = 1; if (y < eg) hit[2 * m + x] = 1; if (y >= th - eg) hit[3 * m + x] = 1;
            }
            long c[4] = {0, 0, 0, 0};
            for (int i = 0; i < th; i++) { c[0] += hit[i]; c[1] += hit[m + i]; }
            for (int i = 0; i < tw; i++) { c[2] += hit[2 * m + i]; c[3] += hit[3 * m + i]; }
            out->coverL = (float)c[0] / th; out->coverR = (float)c[1] / th; out->coverT = (float)c[2] / tw; out->coverB = (float)c[3] / tw;
            free(hit);
        }
        for (size_t p = 0; p < TN; p++) {
            if (ink[p] > 0 && mark[lab[p]] == 1) { junk[p] = 1.f; ink[p] = 0.f; }
            if (pass == 1 && raw[p] > 0 && mark[lab[p]] == 0) artg[p] = 1.f;
        }
        free(st); free(dk); free(mark);
    }
    {   /* Does the artwork run off the page on a side? Judged by how much of that side's length it occupies,
           because a letter or two touching the edge should still get a margin.
           If the artwork fills the page, every side counts as running off: the page is kept as it is. */
        float cov[4] = {out->coverL, out->coverR, out->coverT, out->coverB}; int strong = 0; float sum = 0;
        for (int i = 0; i < 4; i++) { if (cov[i] >= 0.10f) strong++; sum += cov[i]; }
        int spans = bx1 > bx0 && by1 > by0 && (bx1 - bx0) >= 0.92f * tw && (by1 - by0) >= 0.92f * th;
        if (strong >= 2 || (spans && sum >= 0.12f)) { out->bleedL = out->bleedR = out->bleedT = out->bleedB = 1; }
        else { out->bleedL = cov[0] >= 0.10f; out->bleedR = cov[1] >= 0.10f; out->bleedT = cov[2] >= 0.10f; out->bleedB = cov[3] >= 0.10f; }
    }
    if (bx1 > bx0 && by1 > by0) {
        out->hasArt = 1;
        out->boxX0 = (float)(tL + bx0) / wr; out->boxX1 = (float)(tL + bx1) / wr; out->boxY0 = (float)(tT + by0) / hr; out->boxY1 = (float)(tT + by1) / hr;
    } else { out->boxX0 = out->trimL; out->boxY0 = out->trimT; out->boxX1 = 1 - out->trimR; out->boxY1 = 1 - out->trimB; }
    {   /* paint out with paper: the junk, plus a narrow frame along the page boundary wherever no artwork is near
           (page edges collect shadows, curl and slivers of whatever the page is lying on) */
        f->erase = (float *)calloc(N, sizeof(float));
        minmax(junk, tw, th, 1, oddi(0.02f * CP_WORK), 1);
        minmax(artg, tw, th, 1, oddi(0.02f * n2), 1);
        int frame = imax(2, (int)(0.02f * n2));
        for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
            size_t p = (size_t)y * tw + x; float e = junk[p];
            int d = imin(imin(x, y), imin(tw - 1 - x, th - 1 - y));
            if (d < frame && artg[p] <= 0) e = 1.f;
            if (pre[(size_t)(y + tT) * wr + x + tL] > 0) e = 1.f;
            f->erase[(size_t)(y + tT) * wr + x + tL] = e;
        }
        gauss_blur(f->erase, wr, hr, 1, 0.004f * n);
    }
    /* largest square of bare paper (bright, away from ink): used to continue the paper into margins */
    {
        int *dp = (int *)calloc(TN, sizeof(int)); int bestS = 0, bxp = 0, byp = 0;
        for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
            size_t p = (size_t)y * tw + x; size_t g = (size_t)(y + tT) * wr + x + tL;
            int ok = raw[p] <= 0 && cmin[g] > 0.93f && (!f->erase || f->erase[g] < 0.01f) && x > 3 && y > 3 && x < tw - 4 && y < th - 4;
            if (!ok) { dp[p] = 0; continue; }
            int v = 1; if (x > 0 && y > 0) { int a = dp[p - 1], b = dp[p - tw], c = dp[p - tw - 1]; v = 1 + imin(a, imin(b, c)); }
            if (v > 256) v = 256;
            dp[p] = v; if (v > bestS) { bestS = v; bxp = x; byp = y; }
        }
        free(dp);
        if (bestS >= 24) {
            int sz = bestS - 4, x0 = tL + bxp - bestS + 3, y0 = tT + byp - bestS + 3;
            out->patchX = (float)x0 / wr; out->patchY = (float)y0 / hr; out->patchW = (float)sz / wr; out->patchH = (float)sz / hr;
        }
    }
    free(junk); free(artg); free(lab); free(raw); free(ink); free(cmin); free(chroma); free(pre); free(M);
    return f;
}
void cp_field_free(CPField *f) { if (!f) return; free(f->gain); free(f->erase); free(f); }

/* ------------------------------------------------------------------ layout */
/* Grow (or, when the artwork runs off both opposite sides, trim) a region to the proportion asp = width / height.
   Paper is added on the sides that have room, so the artwork is never cut to fit unless it fills the page. */
static void fit_aspect(const CPAnalysis *a, int keepPage, const CPRect *m, double asp, CPRect *out) {
    if (!(asp > 0.02 && asp < 50)) asp = 0.75;
    int bl = a->bleedL, br = a->bleedR, bt = a->bleedT, bb = a->bleedB;
    double x0 = m->x, y0 = m->y, W = m->w > 0 ? m->w : 1, H = m->h > 0 ? m->h : 1;
    double ix = x0, iy = y0, iw = W, ih = H;
    if (W / H < asp) {
        double nw = H * asp, extra = nw - W;
        if (bl && br && !keepPage) { ih = W / asp; iy = y0 + (H - ih) / 2; }
        else { iw = nw; ix = (bl && !br) ? x0 : ((br && !bl) ? x0 - extra : x0 - extra / 2); }
    } else {
        double nh = W / asp, extra = nh - H;
        if (bt && bb && !keepPage) { iw = H * asp; ix = x0 + (W - iw) / 2; }
        else { ih = nh; iy = (bt && !bb) ? y0 : ((bb && !bt) ? y0 - extra : y0 - extra / 2); }
    }
    out->x = (int)lround(ix); out->y = (int)lround(iy); out->w = imax(3, (int)lround(iw)); out->h = imax(3, (int)lround(ih));
}

void cp_layout(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, CPRect *mainR, CPRect *ig) {
    int tl = (int)lroundf(a->trimL * w), tr = (int)lroundf(a->trimR * w), tt = (int)lroundf(a->trimT * h), tb = (int)lroundf(a->trimB * h);
    int x0, y0, x1, y1; int bl = a->bleedL, br = a->bleedR, bt = a->bleedT, bb = a->bleedB;
    if (keepPage || !a->hasArt) { x0 = tl; y0 = tt; x1 = w - tr; y1 = h - tb; }
    else {
        x0 = bl ? tl : (int)lroundf(a->boxX0 * w); x1 = br ? w - tr : (int)lroundf(a->boxX1 * w);
        y0 = bt ? tt : (int)lroundf(a->boxY0 * h); y1 = bb ? h - tb : (int)lroundf(a->boxY1 * h);
        if (x1 - x0 < 8 || y1 - y0 < 8) { x0 = tl; y0 = tt; x1 = w - tr; y1 = h - tb; }
        int m = (int)lroundf(margin * sqrtf((float)(x1 - x0) * (float)(y1 - y0)));
        if (!bl) x0 -= m; if (!br) x1 += m; if (!bt) y0 -= m; if (!bb) y1 += m;
    }
    mainR->x = x0; mainR->y = y0; mainR->w = x1 - x0; mainR->h = y1 - y0;
    fit_aspect(a, keepPage, mainR, 0.75, ig);              /* 3:4 for Instagram */
}

void cp_layout_fit(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, double aspect, CPRect *out) {
    CPRect m, ig;
    cp_layout(a, w, h, keepPage, margin, &m, &ig);
    fit_aspect(a, keepPage, &m, aspect, out);
}

/* ------------------------------------------------------------------ render */
typedef struct {
    const CPField *f; const uint8_t *rgba; int w, h, stride; const float *linLUT; const float *toneLUT; float sat;
} RCtx;
static inline void finish_px(const RCtx *r, float lr, float lg, float lb, float *o) {
    float sc = (TONE_N - 1) / TONE_MAX;
    int ir = (int)(lr * sc), ig = (int)(lg * sc), ib = (int)(lb * sc);
    o[0] = r->toneLUT[ir > TONE_N - 1 ? TONE_N - 1 : ir]; o[1] = r->toneLUT[ig > TONE_N - 1 ? TONE_N - 1 : ig]; o[2] = r->toneLUT[ib > TONE_N - 1 ? TONE_N - 1 : ib];
    if (r->sat != 1.0f) {
        float y = 0.299f * o[0] + 0.587f * o[1] + 0.114f * o[2];
        o[0] = clampf(y + (o[0] - y) * r->sat, 0, 1); o[1] = clampf(y + (o[1] - y) * r->sat, 0, 1); o[2] = clampf(y + (o[2] - y) * r->sat, 0, 1);
    }
}
static void clean_at(const RCtx *r, int X, int Y, float *o) {      /* slow path: any page pixel */
    const CPField *f = r->f;
    float u = clampf((X + 0.5f) * f->wr / r->w - 0.5f, 0, (float)(f->wr - 1)), v = clampf((Y + 0.5f) * f->hr / r->h - 0.5f, 0, (float)(f->hr - 1));
    int x0 = (int)u, y0 = (int)v, x1 = imin(x0 + 1, f->wr - 1), y1 = imin(y0 + 1, f->hr - 1); float fx = u - x0, fy = v - y0;
    const float *g00 = f->gain + ((size_t)y0 * f->wr + x0) * 3, *g01 = f->gain + ((size_t)y0 * f->wr + x1) * 3, *g10 = f->gain + ((size_t)y1 * f->wr + x0) * 3, *g11 = f->gain + ((size_t)y1 * f->wr + x1) * 3;
    const uint8_t *p = r->rgba + (size_t)Y * r->stride + 4 * (size_t)X; float l[3];
    for (int c = 0; c < 3; c++) { float g = (g00[c] * (1 - fx) + g01[c] * fx) * (1 - fy) + (g10[c] * (1 - fx) + g11[c] * fx) * fy; l[c] = r->linLUT[p[c]] * g; }
    finish_px(r, l[0], l[1], l[2], o);
}

void cp_render(const CPField *f, const CPAnalysis *a, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride,
               int32_t srcX, int32_t srcY, uint8_t *out, int32_t outW, int32_t outH, int32_t outStride, const CPTone *tone) {
    float linLUT[256]; for (int i = 0; i < 256; i++) linLUT[i] = srgb_to_lin(i / 255.f);
    float *toneLUT = (float *)malloc(sizeof(float) * TONE_N);
    for (int i = 0; i < TONE_N; i++) toneLUT[i] = tone_curve(lin_to_srgb(i * TONE_MAX / (TONE_N - 1)), tone);
    RCtx r = {f, rgba, w, h, stride, linLUT, toneLUT, tone->saturation};
    int tl = (int)lroundf(a->trimL * w), tr = (int)lroundf(a->trimR * w), tt = (int)lroundf(a->trimT * h), tb = (int)lroundf(a->trimB * h);
    int px0 = tl, py0 = tt, px1 = w - tr, py1 = h - tb;                     /* usable page */
    int fl = srcX < px0, frr = srcX + outW > px1, ft = srcY < py0, fb = srcY + outH > py1;
    float F = (float)imax(2, (int)(0.0015f * imax(w, h)));   /* just enough to soften the page boundary */
    /* paper tile */
    int tw = (int)(a->patchW * w), th = (int)(a->patchH * h), tx0 = (int)(a->patchX * w), ty0 = (int)(a->patchY * h);
    if (tw > 512) tw = 512; if (th > 512) th = 512;
    int hasTile = tw >= 8 && th >= 8 && tx0 >= 0 && ty0 >= 0 && tx0 + tw <= w && ty0 + th <= h;
    int needTile = fl || frr || ft || fb || f->erase != NULL; float *tile = NULL;
    if (hasTile && needTile) {
        tile = (float *)malloc(sizeof(float) * (size_t)tw * th * 3);
        for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) clean_at(&r, tx0 + x, ty0 + y, tile + ((size_t)y * tw + x) * 3);
    }
    /* per-column gain sampling positions */
    int *gx0 = (int *)malloc(sizeof(int) * outW); float *gfx = (float *)malloc(sizeof(float) * outW);
    for (int ox = 0; ox < outW; ox++) { float u = clampf((srcX + ox + 0.5f) * f->wr / w - 0.5f, 0, (float)(f->wr - 1)); gx0[ox] = (int)u; gfx[ox] = u - gx0[ox]; }
    float *grow = (float *)malloc(sizeof(float) * f->wr * 3), *erow = f->erase ? (float *)malloc(sizeof(float) * f->wr) : NULL;
    const float white[3] = {1, 1, 1};
    for (int oy = 0; oy < outH; oy++) {
        int Y = srcY + oy; uint8_t *d = out + (size_t)oy * outStride; int rowIn = Y >= py0 && Y < py1;
        if (rowIn) {
            float v = clampf((Y + 0.5f) * f->hr / h - 0.5f, 0, (float)(f->hr - 1)); int y0 = (int)v, y1 = imin(y0 + 1, f->hr - 1); float fy = v - y0;
            const float *g0 = f->gain + (size_t)y0 * f->wr * 3, *g1 = f->gain + (size_t)y1 * f->wr * 3;
            for (int k = 0; k < f->wr * 3; k++) grow[k] = g0[k] * (1 - fy) + g1[k] * fy;
            if (erow) { const float *e0 = f->erase + (size_t)y0 * f->wr, *e1 = f->erase + (size_t)y1 * f->wr; for (int k = 0; k < f->wr; k++) erow[k] = e0[k] * (1 - fy) + e1[k] * fy; }
        }
        int tyy = 0; if (tile) { int m = (Y - ty0) % (2 * th); if (m < 0) m += 2 * th; tyy = m < th ? m : 2 * th - 1 - m; }
        for (int ox = 0; ox < outW; ox++) {
            int X = srcX + ox; float c[3]; const float *tp = white;
            if (tile) { int m = (X - tx0) % (2 * tw); if (m < 0) m += 2 * tw; int txx = m < tw ? m : 2 * tw - 1 - m; tp = tile + ((size_t)tyy * tw + txx) * 3; }
            if (rowIn && X >= px0 && X < px1) {
                int x0 = gx0[ox], x1 = imin(x0 + 1, f->wr - 1); float fx = gfx[ox];
                const uint8_t *p = rgba + (size_t)Y * stride + 4 * (size_t)X; const float *ga = grow + 3 * x0, *gb = grow + 3 * x1;
                finish_px(&r, linLUT[p[0]] * (ga[0] * (1 - fx) + gb[0] * fx), linLUT[p[1]] * (ga[1] * (1 - fx) + gb[1] * fx), linLUT[p[2]] * (ga[2] * (1 - fx) + gb[2] * fx), c);
                float wt = 1;
                if (fl) wt = fminf(wt, (X - px0 + 0.5f) / F); if (frr) wt = fminf(wt, (px1 - X - 0.5f) / F);
                if (ft) wt = fminf(wt, (Y - py0 + 0.5f) / F); if (fb) wt = fminf(wt, (py1 - Y - 0.5f) / F);
                if (erow) wt *= 1 - clampf(erow[x0] * (1 - fx) + erow[x1] * fx, 0, 1);
                if (wt < 1) { if (wt < 0) wt = 0; c[0] = c[0] * wt + tp[0] * (1 - wt); c[1] = c[1] * wt + tp[1] * (1 - wt); c[2] = c[2] * wt + tp[2] * (1 - wt); }
            } else { c[0] = tp[0]; c[1] = tp[1]; c[2] = tp[2]; }
            d[4 * ox] = (uint8_t)(c[0] * 255.f + 0.5f); d[4 * ox + 1] = (uint8_t)(c[1] * 255.f + 0.5f); d[4 * ox + 2] = (uint8_t)(c[2] * 255.f + 0.5f); d[4 * ox + 3] = 255;
        }
    }
    free(grow); free(erow); free(gx0); free(gfx); free(tile); free(toneLUT);
}

void cp_white_to_alpha(uint8_t *rgba, int32_t w, int32_t h, int32_t stride) {
    for (int y = 0; y < h; y++) {
        uint8_t *p = rgba + (size_t)y * stride;
        for (int x = 0; x < w; x++, p += 4) {
            int mn = imin(p[0], imin(p[1], p[2])), al = 255 - mn;
            if (al == 0) { p[0] = p[1] = p[2] = 255; p[3] = 0; continue; }
            for (int c = 0; c < 3; c++) { int v = (p[c] - mn) * 255 / al; p[c] = (uint8_t)(v > 255 ? 255 : v); }
            p[3] = (uint8_t)al;
        }
    }
}

/* ---------- straightening, rotation and page choice (used by the Windows, Linux and Android apps;
   the Mac app does the same steps with Core Image and Apple's Vision) ---------- */

static inline float qdist(const float *q, int a, int b) {
    float dx = q[2 * a] - q[2 * b], dy = q[2 * a + 1] - q[2 * b + 1];
    return sqrtf(dx * dx + dy * dy);
}

void cp_straighten_size(const float *quad, float inset, int32_t *outW, int32_t *outH) {
    float pw = fmaxf(qdist(quad, 0, 1), qdist(quad, 3, 2));        /* longer of top / bottom */
    float ph = fmaxf(qdist(quad, 0, 3), qdist(quad, 1, 2));        /* longer of left / right */
    int w = (int)lroundf(pw), h = (int)lroundf(ph);
    int i = (int)lroundf(inset * (float)imax(w, h));
    *outW = imax(1, w - 2 * i);
    *outH = imax(1, h - 2 * i);
}

/* Homography taking the unit square (0,0),(1,0),(1,1),(0,1) to the quad (TL,TR,BR,BL). Heckbert's closed form. */
static void square_to_quad(const float *q, double *m) {
    double x0 = q[0], y0 = q[1], x1 = q[2], y1 = q[3], x2 = q[4], y2 = q[5], x3 = q[6], y3 = q[7];
    double sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    double dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    double g = 0, hh = 0;
    double den = dx1 * dy2 - dx2 * dy1;
    if (fabs(den) > 1e-12 && (fabs(sx) > 1e-9 || fabs(sy) > 1e-9)) {
        g = (sx * dy2 - dx2 * sy) / den;
        hh = (dx1 * sy - sx * dy1) / den;
    }
    m[0] = x1 - x0 + g * x1; m[1] = x3 - x0 + hh * x3; m[2] = x0;
    m[3] = y1 - y0 + g * y1; m[4] = y3 - y0 + hh * y3; m[5] = y0;
    m[6] = g;                m[7] = hh;                m[8] = 1;
}

void cp_straighten(const uint8_t *src, int32_t w, int32_t h, int32_t stride, const float *quad, float inset,
                   uint8_t *dst, int32_t dw, int32_t dh, int32_t dstride) {
    int32_t fw, fh;
    cp_straighten_size(quad, 0, &fw, &fh);                          /* the whole page before the inset */
    int i = (int)lroundf(inset * (float)imax(fw, fh));
    double m[9]; square_to_quad(quad, m);
    for (int y = 0; y < dh; y++) {
        double v = ((double)(y + i) + 0.5) / fh;
        uint8_t *o = dst + (size_t)y * dstride;
        for (int x = 0; x < dw; x++) {
            double u = ((double)(x + i) + 0.5) / fw;
            double den = m[6] * u + m[7] * v + m[8];
            double sxp = (m[0] * u + m[1] * v + m[2]) / den - 0.5;
            double syp = (m[3] * u + m[4] * v + m[5]) / den - 0.5;
            if (sxp < 0) sxp = 0;
            if (syp < 0) syp = 0;
            if (sxp > w - 1) sxp = w - 1;
            if (syp > h - 1) syp = h - 1;
            int x0 = (int)sxp, y0 = (int)syp, x1 = imin(x0 + 1, w - 1), y1 = imin(y0 + 1, h - 1);
            float fx = (float)(sxp - x0), fy = (float)(syp - y0);
            const uint8_t *a = src + (size_t)y0 * stride + x0 * 4, *b = src + (size_t)y0 * stride + x1 * 4;
            const uint8_t *c = src + (size_t)y1 * stride + x0 * 4, *d = src + (size_t)y1 * stride + x1 * 4;
            for (int k = 0; k < 4; k++) {
                float top = a[k] + (b[k] - a[k]) * fx, bot = c[k] + (d[k] - c[k]) * fx;
                o[x * 4 + k] = (uint8_t)(top + (bot - top) * fy + 0.5f);
            }
        }
    }
}

void cp_rotate90(const uint8_t *src, int32_t w, int32_t h, int32_t stride, int32_t turns, uint8_t *dst, int32_t dstride) {
    turns = ((turns % 4) + 4) % 4;
    for (int y = 0; y < h; y++) {
        const uint32_t *s = (const uint32_t *)(src + (size_t)y * stride);
        for (int x = 0; x < w; x++) {
            int dx, dy;
            switch (turns) {
                case 1: dx = h - 1 - y; dy = x; break;              /* clockwise */
                case 2: dx = w - 1 - x; dy = h - 1 - y; break;
                case 3: dx = y; dy = w - 1 - x; break;
                default: dx = x; dy = y; break;
            }
            *(uint32_t *)(dst + (size_t)dy * dstride + dx * 4) = s[x];
        }
    }
}

static int lum_at(const uint8_t *rgba, int w, int h, int stride, float x, float y, float *out) {
    int xi = (int)x, yi = (int)y;
    if (x < 0 || y < 0 || xi >= w || yi >= h) return 0;
    const uint8_t *p = rgba + (size_t)yi * stride + xi * 4;
    *out = (p[0] + p[1] + p[2]) / 3.0f;
    return 1;
}

float cp_edge_score(const float *q, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride) {
    float cx = (q[0] + q[2] + q[4] + q[6]) / 4, cy = (q[1] + q[3] + q[5] + q[7]) / 4;
    float d = 0.02f * (float)imax(w, h);
    double good = 0, total = 0;
    for (int i = 0; i < 4; i++) {
        float p0x = q[2 * i], p0y = q[2 * i + 1], p1x = q[2 * ((i + 1) % 4)], p1y = q[2 * ((i + 1) % 4) + 1];
        float nx = -(p1y - p0y), ny = p1x - p0x;
        float len = fmaxf(1e-6f, sqrtf(nx * nx + ny * ny));
        nx /= len; ny /= len;
        for (int k = 1; k < 20; k++) {
            float t = k / 20.0f, px = p0x + (p1x - p0x) * t, py = p0y + (p1y - p0y) * t;
            float ax = nx, ay = ny;
            if ((cx - px) * ax + (cy - py) * ay < 0) { ax = -ax; ay = -ay; }     /* point the normal inward */
            total += 1;
            float in, out;
            if (!lum_at(rgba, w, h, stride, px + ax * d, py + ay * d, &in)) continue;
            if (lum_at(rgba, w, h, stride, px - ax * d, py - ay * d, &out)) { if (in - out > 12) good += 1; }
            else good += 0.6;                                                   /* edge runs along the frame */
        }
    }
    return total > 0 ? (float)(good / total) : 0;
}

int32_t cp_find_page(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quad) {
    float full[8] = {0, 0, (float)w, 0, (float)w, (float)h, 0, (float)h};
    float q[8];
    int32_t code = cp_detect_page(rgba, w, h, stride, q);
    if (code == 1 && cp_edge_score(q, rgba, w, h, stride) > 0.3f) {
        for (int i = 0; i < 4; i++) {
            quad[2 * i] = clampf(q[2 * i], 0, (float)w);
            quad[2 * i + 1] = clampf(q[2 * i + 1], 0, (float)h);
        }
        return 1;
    }
    memcpy(quad, full, sizeof full);
    return code == 0 ? 0 : 2;
}
