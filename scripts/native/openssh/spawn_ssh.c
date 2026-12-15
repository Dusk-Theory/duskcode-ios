/*
 * scp and sftp carry their protocol over an ssh they start as a child process. In the app
 * they start the ssh command of ssh.framework in-process instead (dusk_spawn() in
 * ios_program.c), with the given descriptors as its stdin and stdout; the patch
 * openssh-*-ios.patch calls this in place of fork() and execvp().
 *
 * Only ssh can be started this way: `scp -S program`, `sftp -S program` and
 * `sftp -D server` name a local program to run, and there are none.
 */
#include <errno.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

pid_t dusk_spawn(int (*entry)(int, char **), char *const argv[], int in_fd, int out_fd);
pid_t dusk_spawn_ssh(const char *program, char *const argv[], int in_fd, int out_fd);

/* The entry point of ssh.framework. */
extern int ssh_main(int argc, char **argv);

pid_t dusk_spawn_ssh(const char *program, char *const argv[], int in_fd, int out_fd) {
    const char *name = strrchr(program, '/');
    name = name != NULL ? name + 1 : program;
    if (strcmp(name, "ssh") != 0) {
        if (in_fd >= 0)
            close(in_fd);
        if (out_fd >= 0)
            close(out_fd);
        errno = ENOENT;
        return -1;
    }
    return dusk_spawn(ssh_main, argv, in_fd, out_fd);
}
