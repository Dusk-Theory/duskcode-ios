/*
 * Force-included (`-include`) into every source file of a program that build-native.sh
 * turns into an ios_system command with ios_program.c: the OpenSSH clients and vim.
 *
 * These programs are written for a process of their own. In the app they run as a thread
 * of the app's process, so on top of ios_command.h:
 *
 *   - exit(), _exit() and abort() end the run (ios_program.c), never the thread or the app;
 *   - there are no child processes: fork(), vfork(), daemon(), the exec family,
 *     posix_spawn(), system() and popen() fail with ENOSYS, so whatever would run a local
 *     program (ProxyCommand, LocalCommand, `Match exec`, ssh-askpass, vim's `:!`) fails
 *     closed;
 *   - no process-wide signal handlers and no signals: signal() and sigaction() install
 *     nothing, and kill(), killpg() and raise() reach only the program's own in-process
 *     children (dusk_spawn), never the app;
 *   - interval timers are not available (a SIGALRM without a handler ends the app);
 *   - closefrom() does nothing: the descriptors above stderr belong to the app;
 *   - fclose() on the command's stdin, stdout or stderr only flushes it: ios_system closes
 *     them after the command (xxd closes its output, for one);
 *   - getpwuid() reports HOME as the home directory of the current user, so `~` and the
 *     default paths (~/.ssh, ~/.vimrc) are under the workspace;
 *   - with DUSK_TRACK_FDS (the OpenSSH clients), the descriptors a run makes with dup(),
 *     socket(), socketpair(), pipe() and accept() and has not closed when it ends are closed
 *     then, as a process's are when it exits: ssh's fatal() ends a run without closing its
 *     connection or its copies of the command's pipes, and a reader of those pipes (scp,
 *     sftp, the shell) would wait for good.
 *
 * The system headers come first: their declarations must be seen before the macros rename
 * the functions they declare.
 */
#ifndef DUSK_IOS_PROGRAM_H
#define DUSK_IOS_PROGRAM_H

#include <pwd.h>
#include <signal.h>
#include <sys/wait.h>
#ifdef DUSK_TRACK_FDS
#include <sys/socket.h>
#include <unistd.h>
#endif

#include "ios_command.h"

#ifdef __cplusplus
extern "C" {
#endif

struct itimerval; /* <sys/time.h> would declare select(), a name some sources reuse */

/* Ending the program: unwinds to the entry point of the run (ios_program.c). */
extern void dusk_exit(int status) __dead2;
extern void dusk_abort(void) __dead2;

/* Child processes: never. */
extern pid_t dusk_fork(void);
extern int dusk_daemon(int nochdir, int noclose);
extern int dusk_exec(void);
extern int dusk_posix_spawn(void);
extern int dusk_system(const char *command);
extern FILE *dusk_popen(const char *command, const char *mode);

/* In-process children (dusk_spawn) and signals. */
extern pid_t dusk_spawn(int (*entry)(int, char **), char *const argv[], int in_fd, int out_fd);
extern pid_t dusk_waitpid(pid_t pid, int *status, int options);
extern int dusk_kill(pid_t pid, int sig);
extern int dusk_raise(int sig);
extern sig_t dusk_signal(int sig, sig_t handler);
extern int dusk_sigaction(int sig, const struct sigaction *act, struct sigaction *old);
extern int dusk_setitimer(int which, const struct itimerval *value, struct itimerval *old);
extern unsigned int dusk_alarm(unsigned int seconds);

#ifdef DUSK_TRACK_FDS
/* Descriptors the run owns: closed when it ends. */
extern int dusk_dup(int fd);
extern int dusk_socket(int domain, int type, int protocol);
extern int dusk_socketpair(int domain, int type, int protocol, int fds[2]);
extern int dusk_pipe(int fds[2]);
extern int dusk_accept(int fd, struct sockaddr *address, socklen_t *length);
extern int dusk_close(int fd);
#endif

/* Standard streams of the run, descriptors and the user database. */
extern int dusk_stdfd_devnull(int do_stdin, int do_stdout, int do_stderr);
extern void dusk_closefrom(int lowfd);
extern int dusk_fclose(FILE *stream);
extern struct passwd *dusk_getpwuid(uid_t uid);

#ifdef __cplusplus
}
#endif

#undef exit
#undef _exit
#undef abort
#define exit dusk_exit
#define _exit dusk_exit
#define _Exit dusk_exit
#define abort() dusk_abort()

#undef execv
#undef execvp
#undef execve
#undef system
#undef popen
#undef pclose
#define fork dusk_fork
#define vfork dusk_fork
#define daemon dusk_daemon
#define execl(...) dusk_exec()
#define execlp(...) dusk_exec()
#define execle(...) dusk_exec()
#define execv(...) dusk_exec()
#define execvp(...) dusk_exec()
#define execve(...) dusk_exec()
#define execvP(...) dusk_exec()
#define posix_spawn(...) dusk_posix_spawn()
#define posix_spawnp(...) dusk_posix_spawn()
#define system dusk_system
#define popen dusk_popen
#define pclose fclose

#undef kill
#undef killpg
#undef signal
#define waitpid dusk_waitpid
#define kill dusk_kill
#define killpg dusk_kill
#define raise dusk_raise
#define signal dusk_signal
#define sigaction(sig, act, old) dusk_sigaction(sig, act, old)
#define setitimer dusk_setitimer
#define alarm dusk_alarm

#ifdef DUSK_TRACK_FDS
#define dup(fd) dusk_dup(fd)
#define socket(domain, type, protocol) dusk_socket(domain, type, protocol)
#define socketpair(domain, type, protocol, fds) dusk_socketpair(domain, type, protocol, fds)
#define pipe(fds) dusk_pipe(fds)
#define accept(fd, address, length) dusk_accept(fd, address, length)
#define close(fd) dusk_close(fd)
#endif

#define closefrom(fd) dusk_closefrom(fd)
#define fclose(stream) dusk_fclose(stream)
#define getpwuid dusk_getpwuid

#endif /* DUSK_IOS_PROGRAM_H */
