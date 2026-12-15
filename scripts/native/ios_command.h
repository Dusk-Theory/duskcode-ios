/*
 * Force-included (`-include`) into the front-end sources of a command (the curl tool,
 * bsdtar) that build-native.sh compiles for ios_system.
 *
 * A command runs on a thread of the app, so it must not end the process, touch the app's
 * standard streams or change the process environment behind ios_system's back. These macros
 * route those calls to ios_system, as ios_system's ios_error.h does for its own ports
 * (https://github.com/holzschu/ios_system, BSD-3-Clause); the declarations match the
 * functions that ios_system.framework v3.0.6 exports.
 *
 * The system headers come first: their declarations must be seen before the macros rename
 * the functions they declare.
 */
#ifndef DUSK_IOS_COMMAND_H
#define DUSK_IOS_COMMAND_H

#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>
#include <wchar.h>
#include <wctype.h>

#include "ios_stdio.h"

#ifdef __cplusplus
extern "C" {
#endif

extern void ios_exit(int status) __dead2;
extern char *ios_getenv(const char *name);
extern int ios_setenv(const char *name, const char *value, int overwrite);
extern int ios_unsetenv(const char *name);
extern int ios_putenv(char *string);
extern sig_t ios_signal(int sig, sig_t handler);
extern int ios_killpid(pid_t pid, int sig);
extern FILE *ios_popen(const char *command, const char *type);
extern int ios_system(const char *command);
extern int ios_execv(const char *path, char *const argv[]);
extern int ios_execve(const char *path, char *const argv[], char **envp);
extern int ios_dup2(int from, int to);
extern int ios_fchdir(int fd);
extern ssize_t ios_write(int fd, const void *buf, size_t count);
extern size_t ios_fwrite(const void *ptr, size_t size, size_t count, FILE *stream);
extern int ios_puts(const char *s);
extern int ios_fputs(const char *s, FILE *stream);
extern int ios_fputc(int c, FILE *stream);
extern int ios_putw(int w, FILE *stream);
extern int ios_fflush(FILE *stream);

#ifdef __cplusplus
}
#endif

/* Ending the command ends its thread, never the app. */
#define exit ios_exit
#define _exit ios_exit
#define abort() ios_exit(1)

/* The environment of the ios_system session. */
#define getenv ios_getenv
#define setenv ios_setenv
#define unsetenv ios_unsetenv
#define putenv ios_putenv

/* Processes and signals are simulated by ios_system. */
#define signal ios_signal
#define kill ios_killpid
#define killpg ios_killpid
#define popen ios_popen
#define pclose fclose
#define system ios_system
#define execv ios_execv
#define execvp ios_execv
#define execve ios_execve
#define dup2 ios_dup2
#define fchdir ios_fchdir

/* Output through the command's own streams. */
#define write ios_write
#define fwrite ios_fwrite
#define puts ios_puts
#define fputs ios_fputs
#define fputc ios_fputc
#define putw ios_putw
#define fflush ios_fflush
#define putchar(c) fputc(c, thread_stdout)
#define getchar() fgetc(thread_stdin)
#undef printf
#define printf(...) fprintf(thread_stdout, ##__VA_ARGS__)

#undef STDIN_FILENO
#undef STDOUT_FILENO
#undef STDERR_FILENO
#define STDIN_FILENO fileno(thread_stdin)
#define STDOUT_FILENO fileno(thread_stdout)
#define STDERR_FILENO fileno(thread_stderr)

#endif /* DUSK_IOS_COMMAND_H */
