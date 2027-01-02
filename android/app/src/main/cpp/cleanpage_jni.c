// Clean Page for Android: the bridge between Kotlin (app.cleanpage.CleanPageEngine) and the C engine.
// Only converts arguments; the work is in cp_session.c and Core/cleanpage_core.c.
#include <jni.h>
#include <android/bitmap.h>
#include <stdint.h>
#include "cp_session.h"

#define FN(name) Java_app_cleanpage_CleanPageEngine_##name

// Locks an ARGB_8888 bitmap (its bytes are R,G,B,A in memory). Returns NULL if it isn't one.
static uint8_t *lock(JNIEnv *env, jobject bmp, AndroidBitmapInfo *info) {
    void *px = NULL;
    if (AndroidBitmap_getInfo(env, bmp, info) != ANDROID_BITMAP_RESULT_SUCCESS) return NULL;
    if (info->format != ANDROID_BITMAP_FORMAT_RGBA_8888) return NULL;
    if (AndroidBitmap_lockPixels(env, bmp, &px) != ANDROID_BITMAP_RESULT_SUCCESS) return NULL;
    return (uint8_t *)px;
}

JNIEXPORT jlong JNICALL FN(nativeOpen)(JNIEnv *env, jobject thiz, jobject photo, jfloatArray quad) {
    (void)thiz;
    AndroidBitmapInfo info;
    uint8_t *px = lock(env, photo, &info);
    if (!px) return 0;
    float q[8];
    int hasQuad = 0;
    if (quad && (*env)->GetArrayLength(env, quad) == 8) { (*env)->GetFloatArrayRegion(env, quad, 0, 8, q); hasQuad = 1; }
    CPSession *s = cps_open(px, (int32_t)info.width, (int32_t)info.height, (int32_t)info.stride, hasQuad ? q : NULL);
    AndroidBitmap_unlockPixels(env, photo);
    return (jlong)(intptr_t)s;
}

JNIEXPORT void JNICALL FN(nativeClose)(JNIEnv *env, jobject thiz, jlong h) {
    (void)env; (void)thiz;
    cps_close((CPSession *)(intptr_t)h);
}

// out: 8 floats (TL,TR,BR,BL). Returns true if the outline was found, false if it is the whole photo.
JNIEXPORT jboolean JNICALL FN(nativeQuad)(JNIEnv *env, jobject thiz, jlong h, jfloatArray out) {
    (void)thiz;
    float q[8];
    int32_t found = cps_quad((CPSession *)(intptr_t)h, q);
    (*env)->SetFloatArrayRegion(env, out, 0, 8, q);
    return found ? JNI_TRUE : JNI_FALSE;
}

// sides: 4 ints (left, right, top, bottom: -1 = as the app decides, 0 = no margin, 1 = margin).
// out: 8 ints, the main picture's x, y, w, h and then the Instagram region's, on the straightened page.
JNIEXPORT void JNICALL FN(nativeLayout)(JNIEnv *env, jobject thiz, jlong h, jboolean keepPage, jfloat margin,
                                        jintArray sides, jintArray out) {
    (void)thiz;
    jint sd[4] = {-1, -1, -1, -1};
    if (sides && (*env)->GetArrayLength(env, sides) == 4) (*env)->GetIntArrayRegion(env, sides, 0, 4, sd);
    int32_t si[4] = {sd[0], sd[1], sd[2], sd[3]};
    CPRect m, ig;
    cps_layout((CPSession *)(intptr_t)h, keepPage ? 1 : 0, margin, si, &m, &ig);
    jint v[8] = {m.x, m.y, m.w, m.h, ig.x, ig.y, ig.w, ig.h};
    (*env)->SetIntArrayRegion(env, out, 0, 8, v);
}

// out: 4 ints, 1 where the app itself adds a margin (left, right, top, bottom).
JNIEXPORT void JNICALL FN(nativeAutoMargins)(JNIEnv *env, jobject thiz, jlong h, jintArray out) {
    (void)thiz;
    int32_t v[4];
    cps_auto_margins((CPSession *)(intptr_t)h, v);
    jint j[4] = {v[0], v[1], v[2], v[3]};
    (*env)->SetIntArrayRegion(env, out, 0, 4, j);
}

JNIEXPORT jdouble JNICALL FN(nativePreviewScale)(JNIEnv *env, jobject thiz, jlong h) {
    (void)env; (void)thiz;
    return cps_preview_scale((CPSession *)(intptr_t)h);
}

// 0 = white paper, 1 = a surface kept in its own colour, 2 = no bare surface (see CPAnalysis.surface).
JNIEXPORT jint JNICALL FN(nativeSurface)(JNIEnv *env, jobject thiz, jlong h) {
    (void)env; (void)thiz;
    return cps_analysis((CPSession *)(intptr_t)h).surface;
}

// Renders the region x, y, w, h of the straightened page into `out` (an ARGB_8888 bitmap of any size).
JNIEXPORT jboolean JNICALL FN(nativeRender)(JNIEnv *env, jobject thiz, jlong h, jint x, jint y, jint w, jint hh,
                                           jfloat whitening, jfloat contrast, jfloat vividness, jobject out) {
    (void)thiz;
    AndroidBitmapInfo info;
    uint8_t *px = lock(env, out, &info);
    if (!px) return JNI_FALSE;
    CPRect r = {x, y, w, hh};
    CPTone tone = cps_tone(whitening, contrast, vividness);
    int32_t err = cps_render((CPSession *)(intptr_t)h, r, &tone, px, (int32_t)info.width, (int32_t)info.height, (int32_t)info.stride);
    AndroidBitmap_unlockPixels(env, out);
    return err == 0 ? JNI_TRUE : JNI_FALSE;
}
