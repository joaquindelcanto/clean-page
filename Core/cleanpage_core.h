// Clean Page core: lighting / white-paper correction and artwork framing.
// Plain C, no dependencies, so it can be tested anywhere and stays fast and cool on a laptop.
#ifndef CLEANPAGE_CORE_H
#define CLEANPAGE_CORE_H
#include <stdint.h>

typedef struct {
    float knee0, knee1;   // paper-white knee on the corrected image (defaults 0.915 / 0.975)
    float contrast;       // 1 = neutral
    float saturation;     // 1 = neutral
} CPTone;

typedef struct {
    // everything is a fraction of the page buffer's width / height, so it applies at any scale
    float trimL, trimR, trimT, trimB;       // binding holes / table slivers to step past
    float boxX0, boxY0, boxX1, boxY1;       // artwork bounds
    int32_t bleedL, bleedR, bleedT, bleedB; // artwork runs off the page on this side
    int32_t hasArt;
    float patchX, patchY, patchW, patchH;   // a square of bare paper used to continue the paper into margins
    float coverL, coverR, coverT, coverB;   // share of each side's length with artwork at the boundary (for tuning)
} CPAnalysis;

typedef struct { int32_t x, y, w, h; } CPRect;
typedef struct CPField CPField;

CPTone cp_default_tone(void);

// Find the page in a photo. quad = TL,TR,BR,BL (x,y pairs, pixels). Returns 0 if the paper fills the frame,
// 1 if a page outline was found, 2 if there is background but no clean outline (quad = whole image for 0 and 2).
int32_t cp_detect_page(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quad);

// Analyse a straightened page (RGBA8, sRGB). Returns the lighting field; free with cp_field_free.
CPField *cp_analyze(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, CPAnalysis *out);
void cp_field_free(CPField *f);

// Where to cut. keepPage = keep the page as photographed; otherwise centre the artwork in an even margin
// (margin = fraction of the artwork's size). ig = a 3:4 region for Instagram.
void cp_layout(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, CPRect *main, CPRect *ig);

// The same framing grown to the proportion aspect = width / height (used for print sizes).
void cp_layout_fit(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, double aspect, CPRect *out);

// Render cleaned pixels 1:1. Output pixel (ox,oy) is page pixel (srcX+ox, srcY+oy); anything outside the
// page is filled with continued paper. The page buffer may be any scale of the analysed page.
void cp_render(const CPField *f, const CPAnalysis *a, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride,
               int32_t srcX, int32_t srcY, uint8_t *out, int32_t outW, int32_t outH, int32_t outStride, const CPTone *tone);

// High-quality resize (area average when shrinking, bilinear when enlarging).
void cp_resize(const uint8_t *src, int32_t sw, int32_t sh, int32_t sstride, uint8_t *dst, int32_t dw, int32_t dh, int32_t dstride);

// Turn white paper transparent in place (result is non-premultiplied RGBA).
void cp_white_to_alpha(uint8_t *rgba, int32_t w, int32_t h, int32_t stride);
#endif
