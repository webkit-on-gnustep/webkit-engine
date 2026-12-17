/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * render-page: load a page that's one colour with the engine's headless
 * platform and check a frame of it arrives, the way an application that
 * draws WebKit's frames itself (WebKit.framework's WebView) receives them:
 * the view's "buffer-rendered" signal. Prints each frame's kind and size
 * and the colour at its centre. Exit 0 once a shared-memory frame shows the
 * page's colour.
 */

#include <wpe/webkit.h>
#include <wpe/wpe-platform.h>
#include <wpe/headless/wpe-headless.h>

#include <stdio.h>

static GMainLoop *loop;
static int frames;
static int rendered;

static void
buffer_rendered(WPEView *view, WPEBuffer *buffer, gpointer data)
{
	int w = wpe_buffer_get_width(buffer), h = wpe_buffer_get_height(buffer);

	(void)view; (void)data;
	frames++;
	if (WPE_IS_BUFFER_SHM(buffer)) {
		WPEBufferSHM *shm = WPE_BUFFER_SHM(buffer);
		GBytes *bytes = wpe_buffer_shm_get_data(shm);
		gsize size = 0;
		const guint8 *p = g_bytes_get_data(bytes, &size);
		guint stride = wpe_buffer_shm_get_stride(shm);
		gsize at = (gsize)(h / 2) * stride + (gsize)(w / 2) * 4;

		if (p && at + 4 <= size) {
			/* premultiplied ARGB8888: B, G, R, A in memory */
			printf("render-page: frame %d shm %dx%d centre r=%u g=%u b=%u a=%u\n",
			    frames, w, h, p[at + 2], p[at + 1], p[at], p[at + 3]);
			if (p[at + 1] > 200 && p[at + 2] < 60 && p[at] < 60) {
				rendered = 1;
				g_main_loop_quit(loop);
			}
		} else {
			printf("render-page: frame %d shm %dx%d, no data\n", frames, w, h);
		}
	} else {
		printf("render-page: frame %d %s %dx%d (not shared memory)\n", frames,
		    G_OBJECT_TYPE_NAME(buffer), w, h);
	}
}

static gboolean
timed_out(gpointer data)
{
	(void)data;
	fprintf(stderr, "render-page: no frame of the page after 60 s\n");
	g_main_loop_quit(loop);
	return G_SOURCE_REMOVE;
}

int
main(void)
{
	GError *error = NULL;
	WPEDisplay *display;
	WebKitWebView *view;
	WPEView *wpe;

	display = wpe_display_headless_new();
	if (!wpe_display_connect(display, &error)) {
		fprintf(stderr, "render-page: no headless display: %s\n", error->message);
		return 1;
	}
	view = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", display, NULL));
	wpe = webkit_web_view_get_wpe_view(view);
	if (!wpe) {
		fprintf(stderr, "render-page: the web view has no WPEView\n");
		return 1;
	}
	wpe_toplevel_resize(wpe_view_get_toplevel(wpe), 320, 200);
	wpe_view_focus_in(wpe);
	g_signal_connect(wpe, "buffer-rendered", G_CALLBACK(buffer_rendered), NULL);

	loop = g_main_loop_new(NULL, FALSE);
	g_timeout_add_seconds(60, timed_out, NULL);
	webkit_web_view_load_html(view,
	    "<html style='background:#00ff00'><body style='margin:0'></body></html>", NULL);
	g_main_loop_run(loop);

	printf("render-page: %d frame(s); %s\n", frames, rendered ? "ok" : "FAILED");
	return rendered ? 0 : 1;
}
