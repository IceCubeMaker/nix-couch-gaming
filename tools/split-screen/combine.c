/* split-screen-combine SPEC: one fullscreen window showing split-screen's
 * windows (backdrop, every player's screens, name labels), so Steam sees a
 * single game window: its in-game overlay covers the whole screen and takes the
 * pads, and Remote Play captures one window.
 *
 * SPEC is a text file of window ids (0x...), bottom to top, re-read whenever it
 * changes (scripts/split-screen/split-screen.py writes it). Each listed window is redirected
 * off-screen with XComposite and drawn every frame at its own position through
 * GLX_EXT_texture_from_pixmap. The window itself comes from Xlib's
 * XCreateWindow and frames go out through glXMakeCurrent/glXSwapBuffers: the
 * calls Steam's overlay (gameoverlayrenderer.so) hooks to find and draw into a
 * game window. Its X events are read through Xlib for the same reason.
 * Runs until killed; listed windows return to normal when it exits. */
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glx.h>
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/Xcomposite.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MAX_WINDOWS 64

typedef struct {
    Window id;
    int x, y, w, h, depth;
    int dirty;   /* moved, resized or (re)mapped: look again */
    Pixmap pixmap;
    GLXPixmap glx;
    GLuint texture;
    int y_inverted;
} Source;

static Display *dpy;
static Window root, win;
static int screen_w, screen_h;
static Source sources[MAX_WINDOWS];
static int n_sources;
static PFNGLXBINDTEXIMAGEEXTPROC bind_tex;
static PFNGLXRELEASETEXIMAGEEXTPROC release_tex;
static volatile sig_atomic_t quit;
static int x_error;

static int on_x_error(Display *d, XErrorEvent *e) {
    (void)d; (void)e;
    x_error = 1;   /* a window went away mid-frame: it is dropped on the next check */
    return 0;
}

static void on_signal(int sig) { (void)sig; quit = 1; }

static GLXFBConfig pixmap_config(int depth, int *rgba, int *y_inverted) {
    int n = 0;
    GLXFBConfig *configs = glXGetFBConfigs(dpy, DefaultScreen(dpy), &n);
    GLXFBConfig found = NULL;
    for (int i = 0; configs && i < n && !found; i++) {
        XVisualInfo *vi = glXGetVisualFromFBConfig(dpy, configs[i]);
        if (!vi) continue;
        int value = 0, ok = vi->depth == depth;
        XFree(vi);
        if (!ok) continue;
        glXGetFBConfigAttrib(dpy, configs[i], GLX_DRAWABLE_TYPE, &value);
        if (!(value & GLX_PIXMAP_BIT)) continue;
        glXGetFBConfigAttrib(dpy, configs[i], GLX_BIND_TO_TEXTURE_TARGETS_EXT, &value);
        if (!(value & GLX_TEXTURE_2D_BIT_EXT)) continue;
        int attr = depth == 32 ? GLX_BIND_TO_TEXTURE_RGBA_EXT : GLX_BIND_TO_TEXTURE_RGB_EXT;
        glXGetFBConfigAttrib(dpy, configs[i], attr, &value);
        if (!value) continue;
        glXGetFBConfigAttrib(dpy, configs[i], GLX_Y_INVERTED_EXT, &value);
        *y_inverted = value;
        *rgba = depth == 32;
        found = configs[i];
    }
    if (configs) XFree(configs);
    return found;
}

static void release(Source *s) {
    if (s->glx) glXDestroyPixmap(dpy, s->glx);
    if (s->pixmap) XFreePixmap(dpy, s->pixmap);
    if (s->texture) glDeleteTextures(1, &s->texture);
    s->glx = 0; s->pixmap = 0; s->texture = 0;
}

/* (Re)binds a window's off-screen pixmap after it was mapped or resized. */
static int attach(Source *s) {
    XWindowAttributes a;
    XSync(dpy, False);   /* errors of earlier requests land now, not below */
    x_error = 0;
    if (!XGetWindowAttributes(dpy, s->id, &a) || x_error || a.map_state != IsViewable) {
        /* destroyed or unmapped: drop the old pixmap so its last frame isn't drawn on */
        release(s);
        return 0;
    }
    int rx = 0, ry = 0;
    Window child;
    XTranslateCoordinates(dpy, s->id, root, 0, 0, &rx, &ry, &child);
    if (s->glx && a.width == s->w && a.height == s->h) { s->x = rx; s->y = ry; return 1; }
    release(s);
    s->x = rx; s->y = ry; s->w = a.width; s->h = a.height; s->depth = a.depth;
    int rgba = 0;
    GLXFBConfig config = pixmap_config(a.depth, &rgba, &s->y_inverted);
    if (!config) return 0;
    s->pixmap = XCompositeNameWindowPixmap(dpy, s->id);
    const int attrs[] = {GLX_TEXTURE_TARGET_EXT, GLX_TEXTURE_2D_EXT, GLX_TEXTURE_FORMAT_EXT,
                         rgba ? GLX_TEXTURE_FORMAT_RGBA_EXT : GLX_TEXTURE_FORMAT_RGB_EXT, None};
    s->glx = glXCreatePixmap(dpy, config, s->pixmap, attrs);
    XSync(dpy, False);
    if (x_error || !s->glx) { release(s); return 0; }
    glGenTextures(1, &s->texture);
    glBindTexture(GL_TEXTURE_2D, s->texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    return 1;
}

/* Reads SPEC; windows no longer listed go back to being drawn normally. */
static void load_spec(const char *path) {
    Window ids[MAX_WINDOWS];
    int n = 0;
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[64];
    while (n < MAX_WINDOWS && fgets(line, sizeof line, f)) {
        unsigned long id = strtoul(line, NULL, 0);
        if (id && id != win) ids[n++] = (Window)id;
    }
    fclose(f);
    Source next[MAX_WINDOWS];
    int m = 0;
    for (int i = 0; i < n; i++) {
        int found = -1;
        for (int j = 0; j < n_sources; j++)
            if (sources[j].id == ids[i]) found = j;
        if (found >= 0) {
            next[m] = sources[found];
            sources[found].id = 0;   /* moved */
        } else {
            memset(&next[m], 0, sizeof next[m]);
            next[m].id = ids[i];
            x_error = 0;
            XCompositeRedirectWindow(dpy, ids[i], CompositeRedirectManual);
            XSelectInput(dpy, ids[i], StructureNotifyMask);
            XSync(dpy, False);
            if (x_error) continue;
        }
        m++;
    }
    for (int j = 0; j < n_sources; j++)
        if (sources[j].id) {
            release(&sources[j]);
            x_error = 0;
            XCompositeUnredirectWindow(dpy, sources[j].id, CompositeRedirectManual);
            XSync(dpy, False);
        }
    memcpy(sources, next, sizeof(Source) * m);
    n_sources = m;
}

static void set_cardinal(const char *name, unsigned long value) {
    XChangeProperty(dpy, win, XInternAtom(dpy, name, False), XA_CARDINAL, 32, PropModeReplace,
                    (unsigned char *)&value, 1);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: split-screen-combine SPEC\n");
        return 2;
    }
    const char *spec = argv[1];
    XInitThreads();
    dpy = XOpenDisplay(NULL);
    if (!dpy) { fprintf(stderr, "split-screen-combine: no display\n"); return 1; }
    int ev, er;
    if (!XCompositeQueryExtension(dpy, &ev, &er)) { fprintf(stderr, "split-screen-combine: no Composite\n"); return 1; }
    XSetErrorHandler(on_x_error);
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    const int screen = DefaultScreen(dpy);
    root = RootWindow(dpy, screen);
    screen_w = DisplayWidth(dpy, screen);
    screen_h = DisplayHeight(dpy, screen);

    int visual_attrs[] = {GLX_RGBA, GLX_DOUBLEBUFFER, GLX_RED_SIZE, 8, GLX_GREEN_SIZE, 8, GLX_BLUE_SIZE, 8, None};
    XVisualInfo *vi = glXChooseVisual(dpy, screen, visual_attrs);
    if (!vi) { fprintf(stderr, "split-screen-combine: no GLX visual\n"); return 1; }
    XSetWindowAttributes wa = {0};
    wa.colormap = XCreateColormap(dpy, root, vi->visual, AllocNone);
    wa.background_pixel = BlackPixel(dpy, screen);
    wa.border_pixel = 0;
    wa.event_mask = StructureNotifyMask | FocusChangeMask | KeyPressMask | KeyReleaseMask | ExposureMask;
    win = XCreateWindow(dpy, root, 0, 0, screen_w, screen_h, 0, vi->depth, InputOutput, vi->visual,
                        CWColormap | CWBackPixel | CWBorderPixel | CWEventMask, &wa);
    XStoreName(dpy, win, "split-screen");
    char res_name[] = "split-screen", res_class[] = "split-screen";
    XClassHint hint = {res_name, res_class};
    XSetClassHint(dpy, win, &hint);
    set_cardinal("_NET_WM_PID", (unsigned long)getpid());
    const char *game = getenv("SteamGameId");
    if (game) set_cardinal("STEAM_GAME", strtoul(game, NULL, 10));
    Atom fullscreen = XInternAtom(dpy, "_NET_WM_STATE_FULLSCREEN", False);
    XChangeProperty(dpy, win, XInternAtom(dpy, "_NET_WM_STATE", False), XA_ATOM, 32, PropModeReplace,
                    (unsigned char *)&fullscreen, 1);
    XMapRaised(dpy, win);

    GLXContext ctx = glXCreateContext(dpy, vi, NULL, True);
    XFree(vi);
    if (!ctx || !glXMakeCurrent(dpy, win, ctx)) { fprintf(stderr, "split-screen-combine: no GL context\n"); return 1; }
    bind_tex = (PFNGLXBINDTEXIMAGEEXTPROC)glXGetProcAddress((const GLubyte *)"glXBindTexImageEXT");
    release_tex = (PFNGLXRELEASETEXIMAGEEXTPROC)glXGetProcAddress((const GLubyte *)"glXReleaseTexImageEXT");
    if (!bind_tex || !release_tex) { fprintf(stderr, "split-screen-combine: no texture_from_pixmap\n"); return 1; }
    PFNGLXSWAPINTERVALEXTPROC swap_interval =
        (PFNGLXSWAPINTERVALEXTPROC)glXGetProcAddress((const GLubyte *)"glXSwapIntervalEXT");
    if (swap_interval) swap_interval(dpy, win, 1);   /* one frame per refresh */

    struct timespec spec_mtime = {0};
    struct timespec last_check = {0};
    while (!quit) {
        while (XPending(dpy)) {   /* through Xlib, where Steam's overlay sees focus and input */
            XEvent e;
            XNextEvent(dpy, &e);
            if (e.type == ConfigureNotify || e.type == MapNotify)
                for (int i = 0; i < n_sources; i++)
                    if (sources[i].id == e.xany.window) sources[i].dirty = 1;
        }
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        if (now.tv_sec != last_check.tv_sec) {   /* once a second: the spec, moved windows */
            last_check = now;
            struct stat st;
            if (stat(spec, &st) == 0 && (st.st_mtim.tv_sec != spec_mtime.tv_sec ||
                                         st.st_mtim.tv_nsec != spec_mtime.tv_nsec)) {
                spec_mtime = st.st_mtim;
                load_spec(spec);
            }
            for (int i = 0; i < n_sources; i++) sources[i].dirty = 1;
        }
        glViewport(0, 0, screen_w, screen_h);
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        glMatrixMode(GL_PROJECTION);
        glLoadIdentity();
        glOrtho(0, screen_w, screen_h, 0, -1, 1);
        glMatrixMode(GL_MODELVIEW);
        glLoadIdentity();
        glEnable(GL_TEXTURE_2D);
        glEnable(GL_BLEND);
        glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
        for (int i = 0; i < n_sources; i++) {
            Source *s = &sources[i];
            if (s->dirty || !s->glx) {
                s->dirty = 0;
                if (!attach(s)) continue;
            }
            x_error = 0;
            glBindTexture(GL_TEXTURE_2D, s->texture);
            bind_tex(dpy, s->glx, GLX_FRONT_LEFT_EXT, NULL);
            const float t0 = s->y_inverted ? 0.0f : 1.0f, t1 = s->y_inverted ? 1.0f : 0.0f;
            glBegin(GL_QUADS);
            glTexCoord2f(0, t0); glVertex2i(s->x, s->y);
            glTexCoord2f(1, t0); glVertex2i(s->x + s->w, s->y);
            glTexCoord2f(1, t1); glVertex2i(s->x + s->w, s->y + s->h);
            glTexCoord2f(0, t1); glVertex2i(s->x, s->y + s->h);
            glEnd();
            release_tex(dpy, s->glx, GLX_FRONT_LEFT_EXT);
            XSync(dpy, False);   /* so x_error is this source's */
            if (x_error) s->dirty = 1;
        }
        glXSwapBuffers(dpy, win);
    }
    for (int i = 0; i < n_sources; i++) {
        release(&sources[i]);
        XCompositeUnredirectWindow(dpy, sources[i].id, CompositeRedirectManual);
    }
    XSync(dpy, False);
    return 0;
}
