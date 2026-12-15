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
 * The system headers come first: their declarations must be seen before the macros rename
 * the functions they declare.
 */
#ifndef DUSK_VIM_IOS_H
#define DUSK_VIM_IOS_H

#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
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

#define read(fd, buffer, size) read(dusk_fd(fd), buffer, size)
#define isatty(fd) isatty(dusk_fd(fd))
#define ttyname(fd) ttyname(dusk_fd(fd))
#define ioctl(fd, ...) ioctl(dusk_fd(fd), __VA_ARGS__)
#define tcgetattr(fd, t) tcgetattr(dusk_fd(fd), t)
#define tcsetattr(fd, action, t) tcsetattr(dusk_fd(fd), action, t)
#define fstat(fd, s) fstat(dusk_fd(fd), s)

#endif /* DUSK_VIM_IOS_H */
