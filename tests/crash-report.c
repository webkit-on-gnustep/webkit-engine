/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * crash-report.so: preloaded by scripts/test-relocation.sh when a page
 * doesn't load. In every process the engine starts, a fatal signal prints
 * the stack as "crash-report: <pid> <library> 0x<offset>" lines on stderr,
 * then the signal goes on as before. The script turns the offsets into
 * function names with llvm-symbolizer and the build's unstripped libraries
 * (the SDK's are stripped). Diagnostics only: dladdr isn't async-signal-safe,
 * which doesn't matter for a process that's about to die.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <execinfo.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static void
report(int sig)
{
	void *frames[64];
	int n = backtrace(frames, 64);
	char line[1024];
	int len = snprintf(line, sizeof line, "crash-report: %d signal %d (%s)\n",
	    (int)getpid(), sig, strsignal(sig));
	write(2, line, len);
	for (int i = 0; i < n; i++) {
		Dl_info info;
		if (dladdr(frames[i], &info) && info.dli_fname != NULL)
			len = snprintf(line, sizeof line, "crash-report: %d %s 0x%lx\n", (int)getpid(),
			    info.dli_fname, (unsigned long)((char *)frames[i] - (char *)info.dli_fbase));
		else
			len = snprintf(line, sizeof line, "crash-report: %d ? %p\n", (int)getpid(), frames[i]);
		write(2, line, len);
	}
	signal(sig, SIG_DFL);
	raise(sig);
}

__attribute__((constructor)) static void
install(void)
{
	static const int sigs[] = { SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE };
	struct sigaction sa;
	memset(&sa, 0, sizeof sa);
	sa.sa_handler = report;
	sa.sa_flags = SA_RESETHAND | SA_NODEFER;
	for (unsigned i = 0; i < sizeof sigs / sizeof sigs[0]; i++)
		sigaction(sigs[i], &sa, NULL);
}
