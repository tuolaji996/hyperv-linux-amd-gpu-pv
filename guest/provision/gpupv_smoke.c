/* SPDX-License-Identifier: GPL-2.0-only
 * Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only.
 * Upstream file: smoke/gpupv_smoke.c at commit 6276c419293ddc9bf469ab911cfd292914063aa4 (Speedstu).
 * Copied unchanged apart from this header. Built and run by verify.sh.
 */
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static void die(const char *s) {
    fprintf(stderr, "%s (EGL error 0x%x)\n", s, eglGetError());
    exit(1);
}

static double now_s(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

int main(void) {
    PFNEGLGETPLATFORMDISPLAYEXTPROC getPlatformDisplay =
        (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
    if (!getPlatformDisplay) die("eglGetPlatformDisplayEXT unavailable");

    EGLDisplay dpy = getPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    if (dpy == EGL_NO_DISPLAY) die("no EGL display");

    EGLint major = 0, minor = 0;
    if (!eglInitialize(dpy, &major, &minor)) die("eglInitialize");

    const EGLint cfg_attrs[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_NONE
    };
    EGLConfig cfg;
    EGLint ncfg = 0;
    if (!eglChooseConfig(dpy, cfg_attrs, &cfg, 1, &ncfg) || ncfg < 1) die("eglChooseConfig");

    const EGLint pb_attrs[] = { EGL_WIDTH, 512, EGL_HEIGHT, 512, EGL_NONE };
    EGLSurface surf = eglCreatePbufferSurface(dpy, cfg, pb_attrs);
    if (surf == EGL_NO_SURFACE) die("eglCreatePbufferSurface");

    if (!eglBindAPI(EGL_OPENGL_ES_API)) die("eglBindAPI");
    const EGLint ctx_attrs[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
    EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx_attrs);
    if (ctx == EGL_NO_CONTEXT) die("eglCreateContext");
    if (!eglMakeCurrent(dpy, surf, surf, ctx)) die("eglMakeCurrent");

    printf("EGL %d.%d\n", major, minor);
    printf("VENDOR=%s\n", glGetString(GL_VENDOR));
    printf("RENDERER=%s\n", glGetString(GL_RENDERER));
    printf("VERSION=%s\n", glGetString(GL_VERSION));

    glViewport(0, 0, 512, 512);
    glClearColor(0.25f, 0.50f, 0.75f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    glFinish();

    unsigned char px[4] = {0};
    glReadPixels(256, 256, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
    GLenum err = glGetError();
    printf("PIXEL=%u,%u,%u,%u GLERR=0x%x\n", px[0], px[1], px[2], px[3], err);

    const int loops = 5000;
    double t0 = now_s();
    for (int i = 0; i < loops; ++i) {
        float x = (float)(i & 255) / 255.0f;
        glClearColor(x, 1.0f - x, 0.33f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
    }
    glFinish();
    double dt = now_s() - t0;
    printf("CLEARS=%d TIME=%.6f CLEARS_PER_SEC=%.1f\n", loops, dt, loops / dt);

    glReadPixels(128, 128, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
    printf("FINAL_PIXEL=%u,%u,%u,%u GLERR=0x%x\n", px[0], px[1], px[2], px[3], glGetError());

    eglDestroyContext(dpy, ctx);
    eglDestroySurface(dpy, surf);
    eglTerminate(dpy);
    return 0;
}
