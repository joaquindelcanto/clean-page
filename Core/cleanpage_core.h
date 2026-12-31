// Clean Page core: lighting / white-paper correction (or, on a dark surface such as a chalkboard, evening out the
// surface in its own colour) and artwork framing.
// Plain C, no dependencies, so it can be tested anywhere and stays fast and cool on a laptop.
#ifndef CLEANPAGE_CORE_H
#define CLEANPAGE_CORE_H
#include <stdint.h>

// On Windows the engine is a DLL (cleanpage.dll) and its functions must be exported. Elsewhere this is empty.
#if defined(_WIN32) && defined(CP_BUILDING_DLL)
#define CP_API __declspec(dllexport)
#else
#define CP_API
#endif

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
    int32_t surface;                        // 0 = white paper (made white); 1 = a surface kept in its own colour: a dark one such as a chalkboard (Dec 22, 2026)
                                            // or a light coloured one such as kraft paper or coloured card (Dec 31);
                                            // 2 = no bare surface at all (a painting covering its canvas): kept as photographed (Dec 29)
    float surfaceR, surfaceG, surfaceB;     // the bare surface's colour after cleaning (sRGB 0...1): white for paper
} CPAnalysis;

typedef struct { int32_t x, y, w, h; } CPRect;
typedef struct CPField CPField;

CP_API CPTone cp_default_tone(void);

// Find the page in a photo. quad = TL,TR,BR,BL (x,y pairs, pixels). Returns 0 if the paper fills the frame,
// 1 if a page outline was found, 2 if there is background but no clean outline (quad = whole image for 0 and 2).
CP_API int32_t cp_detect_page(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quad);

// Analyse a straightened page (RGBA8, sRGB). Returns the lighting field; free with cp_field_free.
CP_API CPField *cp_analyze(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, CPAnalysis *out);
CP_API void cp_field_free(CPField *f);

// Where to cut. keepPage = keep the page as photographed; otherwise centre the artwork in an even margin
// (margin = fraction of the artwork's size). ig = a 3:4 region for Instagram.
CP_API void cp_layout(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, CPRect *main, CPRect *ig);

// The same framing grown to the proportion aspect = width / height (used for print sizes).
CP_API void cp_layout_fit(const CPAnalysis *a, int32_t w, int32_t h, int32_t keepPage, float margin, double aspect, CPRect *out);

// Render cleaned pixels 1:1. Output pixel (ox,oy) is page pixel (srcX+ox, srcY+oy); anything outside the
// page is filled with continued paper. The page buffer may be any scale of the analysed page.
CP_API void cp_render(const CPField *f, const CPAnalysis *a, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride,
               int32_t srcX, int32_t srcY, uint8_t *out, int32_t outW, int32_t outH, int32_t outStride, const CPTone *tone);

// High-quality resize (area average when shrinking, bilinear when enlarging).
CP_API void cp_resize(const uint8_t *src, int32_t sw, int32_t sh, int32_t sstride, uint8_t *dst, int32_t dw, int32_t dh, int32_t dstride);

// Turn white paper transparent in place (result is non-premultiplied RGBA).
// The same for a surface of any colour (r, g, b 0...255), as given by CPAnalysis.surfaceR/G/B: a chalkboard's
// colour becomes transparent and the chalk stays.
CP_API void cp_color_to_alpha(uint8_t *rgba, int32_t w, int32_t h, int32_t stride, int32_t r, int32_t g, int32_t b);
// What the apps call for a transparent picture: the page's bare surface becomes transparent, using the analysis and
// the tone the picture was rendered with (white paper: cp_white_to_alpha; a kept surface: its colour).
CP_API void cp_surface_to_alpha(const CPAnalysis *a, const CPTone *tone, uint8_t *rgba, int32_t w, int32_t h, int32_t stride);
CP_API void cp_white_to_alpha(uint8_t *rgba, int32_t w, int32_t h, int32_t stride);

// ---- Used by the Windows, Linux and Android apps (the Mac app does these with Core Image and Apple's Vision). ----

// Choose the page outline: cp_detect_page plus the same plausibility check the Mac applies to every candidate
// (the outline must sit on an edge that is brighter inside than outside). Pass a copy about 1280 px on its long
// side. Returns 1 and the quad (TL,TR,BR,BL) if an outline is used; otherwise 0 or 2 and the whole frame.
CP_API int32_t cp_find_page(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quad);

// Outlines worth considering (Dec 22, 2026): the bright-paper outline (cp_detect_page) and one found for a surface of
// any colour (a chalkboard, coloured card, a canvas), best first, with their cp_surface_score. quads holds up to 2
// (16 floats), scores up to 2; fills = 1 when the paper seems to fill the photo. Returns how many (0-2).
CP_API int32_t cp_page_candidates(const uint8_t *rgba, int32_t w, int32_t h, int32_t stride, float *quads, float *scores, int32_t *fills);

// How well an outline sits on the edge of a surface of any colour (0...1): colour clearly different across the edge,
// and different in the same way all along each side.
CP_API float cp_surface_score(const float *quad, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride);

// The plausibility check on its own: share of border samples clearly brighter inside than outside (0...1).
CP_API float cp_edge_score(const float *quad, const uint8_t *rgba, int32_t w, int32_t h, int32_t stride);

// Size of the straightened page for a quad (longer of each pair of opposite sides), after shaving `inset`
// (a fraction of the long side) from every edge: 0.003 for found outlines, 0 for corners placed by hand.
CP_API void cp_straighten_size(const float *quad, float inset, int32_t *outW, int32_t *outH);

// Straighten the page (perspective correction, bilinear). dst must be the size cp_straighten_size gives.
CP_API void cp_straighten(const uint8_t *src, int32_t w, int32_t h, int32_t stride, const float *quad, float inset,
                   uint8_t *dst, int32_t dw, int32_t dh, int32_t dstride);

// Rotate by quarter turns clockwise. dst is h x w for odd turns, w x h otherwise.
CP_API void cp_rotate90(const uint8_t *src, int32_t w, int32_t h, int32_t stride, int32_t turns, uint8_t *dst, int32_t dstride);
#endif
