/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * load-page: load a page with the engine's headless platform and check it
 * rendered, then list where the helper processes it started live. Used by
 * scripts/test-relocation.sh to show an unpacked or installed engine works
 * from wherever it is. Exit 0 when the page loaded and had the right title.
 */

#include <wpe/webkit.h>
#include <wpe/headless/wpe-headless.h>

#include <stdio.h>
#include <string.h>
#include <unistd.h>

static GMainLoop *loop;
static int loaded;

static void
load_changed(WebKitWebView *view, WebKitLoadEvent event, gpointer data)
{
	const char *title;

	(void)data;
	if (event != WEBKIT_LOAD_FINISHED)
		return;
	title = webkit_web_view_get_title(view);
	printf("load-page: title \"%s\"\n", title ? title : "");
	loaded = title && strcmp(title, "relocated") == 0;
	g_main_loop_quit(loop);
}

static gboolean
load_failed(WebKitWebView *view, WebKitLoadEvent event, char *uri, GError *error, gpointer data)
{
	(void)view; (void)event; (void)uri; (void)data;
	fprintf(stderr, "load-page: load failed: %s\n", error ? error->message : "unknown error");
	g_main_loop_quit(loop);
	return TRUE;
}

static void
process_terminated(WebKitWebView *view, WebKitWebProcessTerminationReason reason, gpointer data)
{
	(void)view; (void)data;
	fprintf(stderr, "load-page: the web process ended (reason %d)\n", (int)reason);
	g_main_loop_quit(loop);
}

static gboolean
timed_out(gpointer data)
{
	(void)data;
	fprintf(stderr, "load-page: timed out after 90 s\n");
	g_main_loop_quit(loop);
	return G_SOURCE_REMOVE;
}

/* The executables of this process's children: the engine's helpers. */
static void
list_helpers(void)
{
#ifdef __linux__
	GDir *proc = g_dir_open("/proc", 0, NULL);
	const char *name;
	pid_t self = getpid();

	if (!proc)
		return;
	while ((name = g_dir_read_name(proc))) {
		char *stat_path, *stat = NULL, *exe_path, *exe;
		const char *close_paren;
		int ppid = 0;

		if (!g_ascii_isdigit(name[0]))
			continue;
		stat_path = g_build_filename("/proc", name, "stat", NULL);
		if (g_file_get_contents(stat_path, &stat, NULL, NULL) &&
		    (close_paren = strrchr(stat, ')')) &&
		    sscanf(close_paren + 2, "%*c %d", &ppid) == 1 && ppid == self) {
			exe_path = g_build_filename("/proc", name, "exe", NULL);
			exe = g_file_read_link(exe_path, NULL);
			printf("load-page: helper %s\n", exe ? exe : "?");
			g_free(exe);
			g_free(exe_path);
		}
		g_free(stat);
		g_free(stat_path);
	}
	g_dir_close(proc);
#endif
}

int
main(void)
{
	GError *error = NULL;
	WPEDisplay *display;
	WebKitWebView *view;

	display = wpe_display_headless_new();
	if (!wpe_display_connect(display, &error)) {
		fprintf(stderr, "load-page: no headless display: %s\n", error->message);
		return 1;
	}
	view = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", display, NULL));
	g_signal_connect(view, "load-changed", G_CALLBACK(load_changed), NULL);
	g_signal_connect(view, "load-failed", G_CALLBACK(load_failed), NULL);
	g_signal_connect(view, "web-process-terminated", G_CALLBACK(process_terminated), NULL);

	loop = g_main_loop_new(NULL, FALSE);
	g_timeout_add_seconds(90, timed_out, NULL);
	webkit_web_view_load_html(view, "<title>relocated</title><p>The engine runs from here.</p>", NULL);
	g_main_loop_run(loop);

	list_helpers();
	printf("load-page: %s\n", loaded ? "ok" : "FAILED");
	return loaded ? 0 : 1;
}
