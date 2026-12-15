/*
 * Force-included (`-include`) into every library source file that build-native.sh compiles
 * for ios_system (libcurl, libarchive).
 *
 * ios_system runs each command on a thread of the app's process. The process-wide stdin,
 * stdout and stderr belong to the app; a command's own streams are the thread-locals that
 * ios_system sets up (thread_stdin, thread_stdout, thread_stderr). Pointing the standard
 * names at them is what ios_system's own ports do file by file.
 */
#ifndef DUSK_IOS_STDIO_H
#define DUSK_IOS_STDIO_H

#include <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Exported by ios_system.framework. */
extern __thread FILE *thread_stdin;
extern __thread FILE *thread_stdout;
extern __thread FILE *thread_stderr;

#ifdef __cplusplus
}
#endif

#undef stdin
#undef stdout
#undef stderr
#define stdin thread_stdin
#define stdout thread_stdout
#define stderr thread_stderr

#endif /* DUSK_IOS_STDIO_H */
