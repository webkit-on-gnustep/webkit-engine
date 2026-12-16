/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * load-page [URL]: load a page with the engine's headless platform and check
 * it ran (its title arrives and a script runs in it), then list where the
 * helper processes it started live. Used by scripts/test-relocation.sh and
 * scripts/test-gmake-install.sh to show an unpacked or installed engine
 * works from wherever it is. Exit 0 when both happened.
 *
 * With a URL it loads that instead, and any title will do: with an https
 * URL this checks TLS works, including this system's CA certificates.
 */

#include <wpe/webkit.h>
#include <wpe/headless/wpe-headless.h>
#include <jsc/jsc.h>

#include <stdio.h>
#include <string.h>
#include <unistd.h>
#ifdef __FreeBSD__
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <stdlib.h>
#endif

static GMainLoop *loop;
static int loaded;
static int titled;
static const char *url;

static void
finish_if_done(void)
{
	if (loaded && titled)
		g_main_loop_quit(loop);
}

/* The script's result: proof the web process runs JavaScript. */
static void
script_done(GObject *object, GAsyncResult *result, gpointer data)
{
	GError *error = NULL;
	JSCValue *value;

	(void)data;
	value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(object), result, &error);
	if (!value) {
		fprintf(stderr, "load-page: script failed: %s\n", error ? error->message : "?");
		g_main_loop_quit(loop);
		return;
	}
	if (jsc_value_is_number(value) && jsc_value_to_int32(value) == 42) {
		printf("load-page: script ran (6 * 7 = 42)\n");
		loaded = 1;
	} else {
		fprintf(stderr, "load-page: script gave the wrong answer\n");
	}
	g_object_unref(value);
	if (loaded)
		finish_if_done();
	else
		g_main_loop_quit(loop);
}

static void
load_changed(WebKitWebView *view, WebKitLoadEvent event, gpointer data)
{
	(void)data;
	if (event != WEBKIT_LOAD_FINISHED)
		return;
	webkit_web_view_evaluate_javascript(view, "6 * 7", -1, NULL, NULL, NULL, script_done, NULL);
}

/* The title can arrive after the load has finished. */
static void
title_changed(GObject *object, GParamSpec *pspec, gpointer data)
{
	const char *title = webkit_web_view_get_title(WEBKIT_WEB_VIEW(object));

	(void)pspec; (void)data;
	if (title && (url ? title[0] != '\0' : strcmp(title, "relocated") == 0)) {
		printf("load-page: title \"%s\"\n", title);
		titled = 1;
		finish_if_done();
	}
}

static gboolean
load_failed(WebKitWebView *view, WebKitLoadEvent event, char *uri, GError *error, gpointer data)
{
	(void)view; (void)event; (void)uri; (void)data;
	fprintf(stderr, "load-page: load failed: %s\n", error ? error->message : "unknown error");
	g_main_loop_quit(loop);
	return TRUE;
}

static gboolean
tls_failed(WebKitWebView *view, char *failing_uri, GTlsCertificate *certificate,
    GTlsCertificateFlags errors, gpointer data)
{
	(void)view; (void)certificate; (void)data;
	fprintf(stderr, "load-page: TLS error for %s (flags 0x%x)\n", failing_uri,
	    (unsigned)errors);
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
#elif defined(__FreeBSD__)
	/* Every process, then each child's executable by its pid (FreeBSD
	   and NextBSD have no /proc by default). */
	int all[3] = { CTL_KERN, KERN_PROC, KERN_PROC_PROC };
	struct kinfo_proc *procs;
	size_t len = 0, i;
	pid_t self = getpid();

	if (sysctl(all, 3, NULL, &len, NULL, 0) != 0)
		return;
	len += len / 4;
	if (!(procs = malloc(len)))
		return;
	if (sysctl(all, 3, procs, &len, NULL, 0) == 0) {
		for (i = 0; i < len / sizeof(*procs); i++) {
			int path[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PATHNAME,
			    procs[i].ki_pid };
			char exe[1024];
			size_t exelen = sizeof(exe);

			if (procs[i].ki_ppid != self)
				continue;
			if (sysctl(path, 4, exe, &exelen, NULL, 0) != 0)
				strcpy(exe, "?");
			printf("load-page: helper %s\n", exe);
		}
	}
	free(procs);
#endif
}

int
main(int argc, char **argv)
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
	g_signal_connect(view, "notify::title", G_CALLBACK(title_changed), NULL);
	g_signal_connect(view, "load-failed", G_CALLBACK(load_failed), NULL);
	g_signal_connect(view, "load-failed-with-tls-errors", G_CALLBACK(tls_failed), NULL);
	g_signal_connect(view, "web-process-terminated", G_CALLBACK(process_terminated), NULL);

	loop = g_main_loop_new(NULL, FALSE);
	g_timeout_add_seconds(90, timed_out, NULL);
	url = argc > 1 ? argv[1] : NULL;
	if (url)
		webkit_web_view_load_uri(view, url);
	else
		webkit_web_view_load_html(view, "<title>relocated</title><p>The engine runs from here.</p>", NULL);
	g_main_loop_run(loop);

	list_helpers();
	printf("load-page: %s\n", loaded && titled ? "ok" : "FAILED");
	return loaded && titled ? 0 : 1;
}
