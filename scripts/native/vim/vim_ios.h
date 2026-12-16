/*
 * Force-included (`-include`) into every source file of vim and xxd, after nothing else:
 * it includes ios_program.h, which makes them ios_system commands entered through
 * ios_program.c (fresh data per run, one run at a time, no child processes or signals).
 *
 * vim talks to its terminal through the descriptors 0, 1 and 2, which in the app belong
 * to the app. ios_command.h already sends write() on them to the command's own streams;
 * here the other calls that take a descriptor do the same, and the patch
 * (patches/vim-*-ios.patch) makes read_cmd_fd, the descriptor vim reads its keys from,
 * the command's stdin instead of 0 and never closes or replaces 0.
 *
 * The command's streams are pipes, never a terminal device, so isatty() would make vim warn
 * "Output is not to a terminal" and wait 2 s on every start at the terminal. ios_isatty()
 * answers as ios_system's own commands see it: a stream is a tty when it is the session's own
 * (a line typed at the terminal), not a pipe or a redirection of the command line.
 *
 * vim bounds a regexp (syntax highlighting, 'redrawtime', search) with an interval timer and
 * SIGALRM. The timer is process-wide and its signal would reach the app, so ios_program.c
 * refuses setitimer() and vim reported E1286 at every redraw. Here vim's setitimer() succeeds
 * without arming anything: the timeout never fires, as if 'redrawtime' were unlimited, and
 * Ctrl-C still stops a slow regexp.
 *
 * The system headers come first: their declarations must be seen before the macros rename
 * the functions they declare.
 */
#ifndef DUSK_VIM_IOS_H
#define DUSK_VIM_IOS_H

#include <fcntl.h>
#include <sys/ioctl.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <termios.h>

#include "../ios_program.h"

/* The command's own descriptor for 0, 1 or 2; any other descriptor as it is. */
static inline int dusk_fd(int fd) {
    switch (fd) {
    case 0: return fileno(thread_stdin);
    case 1: return fileno(thread_stdout);
    case 2: return fileno(thread_stderr);
    default: return fd;
    }
}

extern int ios_isatty(int fd);

/* A name for the terminal ios_isatty() reports; vim compares it with "/dev/console". */
static inline char *dusk_ttyname(int fd) {
    return ios_isatty(dusk_fd(fd)) ? "/dev/tty" : NULL;
}

/* An interval timer that is never armed (see above). */
static inline int dusk_vim_setitimer(int which, const struct itimerval *value, struct itimerval *old) {
    (void)which;
    (void)value;
    if (old != NULL) memset(old, 0, sizeof *old);
    return 0;
}

#define read(fd, buffer, size) read(dusk_fd(fd), buffer, size)
#define isatty(fd) ios_isatty(dusk_fd(fd))
#define ttyname(fd) dusk_ttyname(fd)
#undef setitimer
#define setitimer dusk_vim_setitimer
#define ioctl(fd, ...) ioctl(dusk_fd(fd), __VA_ARGS__)
#define tcgetattr(fd, t) tcgetattr(dusk_fd(fd), t)
#define tcsetattr(fd, action, t) tcsetattr(dusk_fd(fd), action, t)
#define fstat(fd, s) fstat(dusk_fd(fd), s)

#endif /* DUSK_VIM_IOS_H */
