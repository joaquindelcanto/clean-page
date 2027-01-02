// Clean Page for Android: one open photo, from the photo as taken to the cleaned picture.
// Plain C on top of Core/cleanpage_core.c, with no Android or JNI code, so it can also be built and tested on a
// computer (tools/test_android_session.py). Same steps as PageSession in desktop/CleanPage.Shared/Engine.cs:
// find the page on a copy about 1280 px across, straighten it, analyse the lighting, then render on request.
#ifndef CP_SESSION_H
#define CP_SESSION_H
#include <stdint.h>
#include "cleanpage_core.h"

typedef struct CPSession CPSession;

// Opens a photo (RGBA8, sRGB, upright). The pixels are copied, so the caller may free them afterwards.
// quad: page corners in photo pixels (TL,TR,BR,BL as x,y pairs), or NULL to find the page automatically.
// Returns NULL if the photo is too small or memory runs out.
CPSession *cps_open(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, const float *quad);
void cps_close(CPSession *s);

// The page corners used, in photo pixels (8 floats), and whether they were found (1) or are the whole frame (0).
int32_t cps_quad(const CPSession *s, float *quad);

// The analysis of the straightened page (surface kind, artwork bounds...).
CPAnalysis cps_analysis(const CPSession *s);

// Size of the straightened page.
void cps_page_size(const CPSession *s, int32_t *w, int32_t *h);

// The sides that get a margin in "Center artwork" when left to the app (left, right, top, bottom: 1 = margin,
// 0 = none because the artwork runs off the page there), as the "Add margin on" switches show them.
void cps_auto_margins(const CPSession *s, int32_t *sides);

// How much smaller the preview copy is than the page (1 when they are the same). Pictures for the screen are
// rendered at this scale, so moving a slider only works on the smaller copy.
double cps_preview_scale(const CPSession *s);

// Where to cut, on the straightened page: the main picture and the 3:4 Instagram region.
// sides: the person's "Add margin on" choices (left, right, top, bottom: -1 = as the app decides, 0 = no margin,
// 1 = margin), like marginL...marginB in Shared/Engine.swift's PhotoSettings; NULL = all as the app decides.
void cps_layout(const CPSession *s, int32_t keepPage, float margin, const int32_t *sides, CPRect *mainRect, CPRect *igRect);

// The tone for the app's sliders (whitening 0...1, contrast and vividness 1 = neutral), as PhotoSettings.tone.
CPTone cps_tone(float whitening, float contrast, float vividness);

// Renders the page region `r` (from cps_layout) into out (RGBA8), scaled to outW x outH.
// Returns 0 on success.
int32_t cps_render(const CPSession *s, CPRect r, const CPTone *tone, uint8_t *out, int32_t outW, int32_t outH, int32_t outStride);
#endif
