/*
 * The entry point of a program that ios_system runs as a command more than once in the
 * same process (the OpenSSH clients, vim), and the replacements that ios_program.h maps
 * their process calls to. build-native.sh compiles this file into the program's framework
 * with DUSK_ENTRY set to the exported entry point (ssh_main, vim_main, ...); the program's
 * own main() is renamed to dusk_program_main().
 *
 * Fresh state for every run. These programs keep their state in global and static
 * variables and expect them to start from their initial values, as in a new process.
 * ios_system loads a framework once and calls its entry point again for every command, so
 * before each run the entry point copies the framework's writable data (__data, __bss and
 * __common of its __DATA segments) back from a snapshot taken before the first run. The
 * snapshot holds what dyld left after loading: the initial values with pointers already
 * rebased. build-native.sh checks that the framework has no static initializers, which
 * could otherwise leave pointers to memory that a later run frees. The bookkeeping of this
 * file lives in its own section (__DATA,__dusk_keep) and in thread-local storage, which the
 * restore does not touch. Memory a run allocated and did not free is not reclaimed.
 *
 * One run at a time. Two runs of the same framework would share its data, so a second
 * command started while one is running fails at once with a message (waiting could
 * deadlock a pipeline). The lock is released when the run returns, calls exit(), or is
 * cancelled by ios_kill() (pthread_cancel). A program whose state the build has made
 * thread-local (xxd) is compiled with DUSK_THREAD_DATA: no snapshot and no lock, any number
 * of runs at a time.
 *
 * The standard streams of a run belong to ios_system, which closes them after the command:
 * fclose() on one of them only flushes it.
 *
 * In-process children. scp and sftp start ssh to carry their protocol: dusk_spawn() runs
 * an entry point on a new thread with the given descriptors as its stdin and stdout, and
 * dusk_waitpid() and dusk_kill() (cancellation) work on the pid it returns. A run that
 * ends cancels the children it has not waited for.
 *
 * Descriptors a run owns (DUSK_TRACK_FDS in ios_program.h). A process's descriptors close
 * when it exits; a run's would stay open in the app. The run records the device and inode
 * of each descriptor it makes, forgets one it closes or hands to a child, and when it ends
 * closes the rest that still refer to the same file: a number the run closed some other way
 * and another thread reopened is left alone. A run that makes more than MAX_OWNED keeps
 * the others open, as before.
 */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <pwd.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef DUSK_ENTRY
#error "DUSK_ENTRY must name the exported entry point"
#endif

/* Exported by ios_system.framework. */
extern __thread FILE *thread_stdin;
extern __thread FILE *thread_stdout;
extern __thread FILE *thread_stderr;
extern void ios_exit(int status) __dead2;
extern char *ios_getenv(const char *name);

int dusk_program_main(int argc, char **argv);
int DUSK_ENTRY(int argc, char **argv) __attribute__((visibility("default")));

/* The entry point's name, which no argument of a run can change: OpenSSH's
 * read_passphrase() tells the app with it which client asks
 * (patches/openssh-*-ios.patch). Read-only: the fresh-data restore never touches it. */
#define DUSK_NAME_OF(entry) #entry
#define DUSK_NAME(entry) DUSK_NAME_OF(entry)
__attribute__((visibility("hidden"))) const char dusk_program_entry[] = DUSK_NAME(DUSK_ENTRY);

#define KEEP __attribute__((section("__DATA,__dusk_keep")))
#define MAX_CHILDREN 4
#define CHILD_STACK (4 * 1024 * 1024)
#define FIRST_CHILD_PID 0x40000000
#define MAX_OWNED 64

static KEEP atomic_int next_child_pid = FIRST_CHILD_PID;

/* --- Fresh data for every run -------------------------------------------------------- */

#ifndef DUSK_THREAD_DATA
struct region {
    void *address;
    unsigned long size;
    void *initial;
};

static KEEP struct region regions[16];
static KEEP int region_count = -1; /* -1 until the snapshot is taken */
static KEEP atomic_flag busy = ATOMIC_FLAG_INIT;

/* The writable data of this framework: __data, __bss and __common of every __DATA*
 * segment except __DATA_CONST (read-only after dyld's fixups). */
static int find_regions(void) {
    Dl_info info;
    if (dladdr((const void *)&DUSK_ENTRY, &info) == 0 || info.dli_fbase == NULL)
        return -1;
    const struct mach_header_64 *header = info.dli_fbase;
    const struct load_command *command = (const void *)(header + 1);
    int count = 0;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment = (const void *)command;
            if (strncmp(segment->segname, "__DATA", 6) == 0 &&
                strcmp(segment->segname, "__DATA_CONST") != 0) {
                const struct section_64 *section = (const void *)(segment + 1);
                for (uint32_t s = 0; s < segment->nsects; s++, section++) {
                    if (strcmp(section->sectname, "__data") != 0 &&
                        strcmp(section->sectname, "__bss") != 0 &&
                        strcmp(section->sectname, "__common") != 0)
                        continue;
                    unsigned long size = 0;
                    uint8_t *address = getsectiondata(header, segment->segname, section->sectname, &size);
                    if (address == NULL || count == (int)(sizeof regions / sizeof regions[0]))
                        return -1;
                    regions[count].address = address;
                    regions[count].size = size;
                    count++;
                }
            }
        }
        command = (const void *)((const char *)command + command->cmdsize);
    }
    return count;
}

static int snapshot_or_restore(void) {
    if (region_count < 0) {
        int count = find_regions();
        if (count < 0)
            return -1;
        for (int i = 0; i < count; i++) {
            regions[i].initial = malloc(regions[i].size ? regions[i].size : 1);
            if (regions[i].initial == NULL)
                return -1;
            memcpy(regions[i].initial, regions[i].address, regions[i].size);
        }
        region_count = count;
        return 0;
    }
    for (int i = 0; i < region_count; i++)
        memcpy(regions[i].address, regions[i].initial, regions[i].size);
    return 0;
}

/* The framework's data for a new run: fails while another run holds it. */
static bool take_data(const char *name) {
    if (atomic_flag_test_and_set(&busy)) {
        fprintf(thread_stderr, "%s: another %s command is still running (they run one at a time)\n",
                name, name);
        return false;
    }
    if (snapshot_or_restore() != 0) {
        fprintf(thread_stderr, "%s: cannot prepare a fresh run\n", name);
        atomic_flag_clear(&busy);
        return false;
    }
    return true;
}

static void release_data(void) {
    atomic_flag_clear(&busy);
}
#else
/* DUSK_THREAD_DATA: every run has its own data already. */
static bool take_data(const char *name) {
    (void)name;
    return true;
}

static void release_data(void) {}
#endif

/* --- Runs ------------------------------------------------------------------------------- */

struct child {
    pthread_t thread;
    pid_t pid;
    int (*entry)(int, char **);
    int argc;
    char **argv;
    FILE *in, *out, *err;
    pthread_mutex_t lock;
    pthread_cond_t finished;
    bool done;
    bool abandoned;
    int wait_status;
};

struct owned {
    int fd;
    dev_t dev;
    ino_t ino;
};

struct run {
    jmp_buf exit_jump;
    int status;
    FILE *in, *out, *err;       /* the thread's streams when the run started */
    FILE *devnull[3];           /* opened by dusk_stdfd_devnull */
    struct child *children[MAX_CHILDREN];
    struct owned owned[MAX_OWNED];
    int owned_count;
};

static __thread struct run *current;

static void abandon_children(struct run *run);
static void close_owned(struct run *run);

static void finish(void *argument) {
    struct run *run = argument;
    if (thread_stdout != NULL)
        fflush(thread_stdout);
    if (thread_stderr != NULL)
        fflush(thread_stderr);
    abandon_children(run);
    close_owned(run);
    thread_stdin = run->in;
    thread_stdout = run->out;
    thread_stderr = run->err;
    for (int i = 0; i < 3; i++)
        if (run->devnull[i] != NULL)
            fclose(run->devnull[i]);
    current = NULL;
    release_data();
}

int DUSK_ENTRY(int argc, char **argv) {
    const char *name = argc > 0 && argv[0] != NULL ? argv[0] : "command";
    if (!take_data(name))
        return 1;
    struct run run = {.in = thread_stdin, .out = thread_stdout, .err = thread_stderr};
    volatile int status = 0;
    current = &run;
    pthread_cleanup_push(finish, &run);
    if (setjmp(run.exit_jump) == 0)
        status = dusk_program_main(argc, argv);
    else
        status = run.status;
    pthread_cleanup_pop(1);
    return status;
}

void dusk_exit(int status) {
    struct run *run = current;
    if (run == NULL)
        ios_exit(status);
    run->status = status;
    longjmp(run->exit_jump, 1);
}

void dusk_abort(void) {
    if (thread_stderr != NULL)
        fputs("abort\n", thread_stderr);
    dusk_exit(128 + SIGABRT);
}

/* --- No child processes ---------------------------------------------------------------- */

pid_t dusk_fork(void) {
    errno = ENOSYS;
    return -1;
}

int dusk_daemon(int nochdir, int noclose) {
    (void)nochdir;
    (void)noclose;
    errno = ENOSYS;
    return -1;
}

int dusk_exec(void) {
    errno = ENOSYS;
    return -1;
}

int dusk_posix_spawn(void) {
    return ENOSYS;
}

int dusk_system(const char *command) {
    /* system(NULL) asks whether a shell exists: it does not. */
    if (command == NULL)
        return 0;
    errno = ENOSYS;
    return -1;
}

FILE *dusk_popen(const char *command, const char *mode) {
    (void)command;
    (void)mode;
    errno = ENOSYS;
    return NULL;
}

/* --- Descriptors the run owns ----------------------------------------------------------- */

#ifdef DUSK_TRACK_FDS
static void own(int fd) {
    struct run *run = current;
    struct stat status;
    if (run == NULL || fd < 0 || run->owned_count == MAX_OWNED || fstat(fd, &status) != 0)
        return;
    run->owned[run->owned_count++] = (struct owned){.fd = fd, .dev = status.st_dev, .ino = status.st_ino};
}

static void forget(int fd) {
    struct run *run = current;
    for (int i = 0; run != NULL && i < run->owned_count;) {
        if (run->owned[i].fd == fd)
            run->owned[i] = run->owned[--run->owned_count];
        else
            i++;
    }
}

static void close_owned(struct run *run) {
    for (int i = 0; i < run->owned_count; i++) {
        struct owned *owned = &run->owned[i];
        struct stat status;
        if (fstat(owned->fd, &status) == 0 && status.st_dev == owned->dev && status.st_ino == owned->ino)
            close(owned->fd);
    }
    run->owned_count = 0;
}

int dusk_dup(int fd) {
    int copy = dup(fd);
    own(copy);
    return copy;
}

int dusk_socket(int domain, int type, int protocol) {
    int fd = socket(domain, type, protocol);
    own(fd);
    return fd;
}

int dusk_socketpair(int domain, int type, int protocol, int fds[2]) {
    int result = socketpair(domain, type, protocol, fds);
    if (result == 0) {
        own(fds[0]);
        own(fds[1]);
    }
    return result;
}

int dusk_pipe(int fds[2]) {
    int result = pipe(fds);
    if (result == 0) {
        own(fds[0]);
        own(fds[1]);
    }
    return result;
}

int dusk_accept(int fd, struct sockaddr *address, socklen_t *length) {
    int accepted = accept(fd, address, length);
    own(accepted);
    return accepted;
}

int dusk_close(int fd) {
    forget(fd);
    return close(fd);
}
#else
/* Without DUSK_TRACK_FDS nothing is recorded (and nothing calls fstat(), a required-reason
 * API, for the program). */
static void forget(int fd) {
    (void)fd;
}

static void close_owned(struct run *run) {
    (void)run;
}
#endif

/* --- In-process children --------------------------------------------------------------- */

static void free_child(struct child *child) {
    if (child->argv != NULL)
        for (int i = 0; i < child->argc; i++)
            free(child->argv[i]);
    free(child->argv);
    if (child->in != NULL)
        fclose(child->in);
    if (child->out != NULL)
        fclose(child->out);
    if (child->err != NULL)
        fclose(child->err);
    pthread_mutex_destroy(&child->lock);
    pthread_cond_destroy(&child->finished);
    free(child);
}

static void child_finished(void *argument) {
    struct child *child = argument;
    /* Closing its ends tells the parent that the child is gone (EOF, EPIPE). */
    fclose(child->in);
    fclose(child->out);
    fclose(child->err);
    child->in = child->out = child->err = NULL;
    pthread_mutex_lock(&child->lock);
    child->done = true;
    bool abandoned = child->abandoned;
    pthread_cond_broadcast(&child->finished);
    pthread_mutex_unlock(&child->lock);
    if (abandoned)
        free_child(child);
}

static void *child_main(void *argument) {
    struct child *child = argument;
    thread_stdin = child->in;
    thread_stdout = child->out;
    thread_stderr = child->err;
    /* getopt() state is process-wide; the parent has finished parsing its options. */
    optind = 1;
    optreset = 1;
    child->wait_status = SIGTERM; /* as if killed, until the entry point returns */
    pthread_cleanup_push(child_finished, child);
    int status = child->entry(child->argc, child->argv);
    child->wait_status = (status & 0xff) << 8;
    pthread_cleanup_pop(1);
    return NULL;
}

/* A FILE on the descriptor, which it takes over, or on a duplicate of it; unbuffered for
 * output. A descriptor it takes over is closed on failure. */
static FILE *stream(int fd, const char *mode, bool duplicate) {
    if (fd < 0)
        return NULL;
    if (duplicate && (fd = dup(fd)) < 0)
        return NULL;
    /* A write to a closed pipe returns EPIPE instead of raising SIGPIPE. */
    fcntl(fd, F_SETNOSIGPIPE, 1);
    FILE *file = fdopen(fd, mode);
    if (file == NULL) {
        close(fd);
        return NULL;
    }
    if (mode[0] == 'w')
        setvbuf(file, NULL, _IONBF, 0);
    return file;
}

pid_t dusk_spawn(int (*entry)(int, char **), char *const argv[], int in_fd, int out_fd) {
    struct run *run = current;
    /* The child takes both descriptors over, whatever happens below. */
    forget(in_fd);
    forget(out_fd);
    int slot = -1;
    for (int i = 0; run != NULL && i < MAX_CHILDREN; i++)
        if (run->children[i] == NULL) {
            slot = i;
            break;
        }
    struct child *child = slot < 0 ? NULL : calloc(1, sizeof *child);
    if (child == NULL) {
        close(in_fd);
        close(out_fd);
        errno = EAGAIN;
        return -1;
    }
    pthread_mutex_init(&child->lock, NULL);
    pthread_cond_init(&child->finished, NULL);
    child->in = stream(in_fd, "r", false);
    child->out = stream(out_fd, "w", false);
    child->err = stream(thread_stderr != NULL ? fileno(thread_stderr) : -1, "w", true);
    while (argv[child->argc] != NULL)
        child->argc++;
    child->argv = calloc((size_t)child->argc + 1, sizeof(char *));
    bool ready = child->in != NULL && child->out != NULL && child->err != NULL && child->argv != NULL;
    for (int i = 0; ready && i < child->argc; i++)
        ready = (child->argv[i] = strdup(argv[i])) != NULL;
    if (!ready) {
        free_child(child);
        errno = EAGAIN;
        return -1;
    }
    child->entry = entry;
    child->pid = atomic_fetch_add(&next_child_pid, 1);

    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, CHILD_STACK);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    int error = pthread_create(&child->thread, &attributes, child_main, child);
    pthread_attr_destroy(&attributes);
    if (error != 0) {
        free_child(child);
        errno = error;
        return -1;
    }
    run->children[slot] = child;
    return child->pid;
}

static int find_child(struct run *run, pid_t pid) {
    if (run == NULL)
        return -1;
    for (int i = 0; i < MAX_CHILDREN; i++) {
        struct child *child = run->children[i];
        if (child != NULL && (pid == -1 || child->pid == pid))
            return i;
    }
    return -1;
}

pid_t dusk_waitpid(pid_t pid, int *status, int options) {
    struct run *run = current;
    int slot = find_child(run, pid);
    if (slot < 0) {
        errno = ECHILD;
        return -1;
    }
    struct child *child = run->children[slot];
    pthread_mutex_lock(&child->lock);
    if (!child->done && (options & WNOHANG)) {
        pthread_mutex_unlock(&child->lock);
        return 0;
    }
    while (!child->done)
        pthread_cond_wait(&child->finished, &child->lock);
    pthread_mutex_unlock(&child->lock);
    pid_t found = child->pid;
    if (status != NULL)
        *status = child->wait_status;
    run->children[slot] = NULL;
    free_child(child);
    return found;
}

/* Cancels the children the run has not waited for and gives them a moment to end; one
 * that is still running then frees itself when it ends. */
static void abandon_children(struct run *run) {
    for (int i = 0; i < MAX_CHILDREN; i++) {
        struct child *child = run->children[i];
        if (child == NULL)
            continue;
        run->children[i] = NULL;
        pthread_mutex_lock(&child->lock);
        if (!child->done) {
            pthread_cancel(child->thread);
            struct timespec deadline;
            clock_gettime(CLOCK_REALTIME, &deadline);
            deadline.tv_sec += 5;
            while (!child->done &&
                   pthread_cond_timedwait(&child->finished, &child->lock, &deadline) != ETIMEDOUT)
                ;
        }
        bool done = child->done;
        child->abandoned = !done;
        pthread_mutex_unlock(&child->lock);
        if (done)
            free_child(child);
    }
}

int dusk_kill(pid_t pid, int sig) {
    int slot = find_child(current, pid);
    if (pid <= 0 || pid == getpid() || slot < 0) {
        /* Never the app, a process group or another process. */
        errno = pid > 0 && pid != getpid() ? ESRCH : EPERM;
        return -1;
    }
    switch (sig) {
    case 0:
    case SIGSTOP:
    case SIGTSTP:
    case SIGTTIN:
    case SIGTTOU:
    case SIGCONT:
    case SIGWINCH:
    case SIGCHLD:
    case SIGINFO:
        return 0;
    default: {
        struct child *child = current->children[slot];
        pthread_mutex_lock(&child->lock);
        if (!child->done)
            pthread_cancel(child->thread);
        pthread_mutex_unlock(&child->lock);
        return 0;
    }
    }
}

/* --- Signals ----------------------------------------------------------------------------- */

int dusk_raise(int sig) {
    switch (sig) {
    case SIGHUP:
    case SIGINT:
    case SIGQUIT:
    case SIGTERM:
    case SIGKILL:
    case SIGABRT:
        dusk_exit(128 + sig);
    default:
        return 0; /* stop, continue, window size: nothing to do in the app */
    }
}

sig_t dusk_signal(int sig, sig_t handler) {
    (void)sig;
    (void)handler;
    return SIG_DFL;
}

int dusk_sigaction(int sig, const struct sigaction *act, struct sigaction *old) {
    (void)sig;
    (void)act;
    if (old != NULL) {
        memset(old, 0, sizeof *old);
        old->sa_handler = SIG_DFL;
    }
    return 0;
}

int dusk_setitimer(int which, const struct itimerval *value, struct itimerval *old) {
    (void)which;
    (void)value;
    if (old != NULL)
        memset(old, 0, sizeof *old);
    errno = ENOSYS;
    return -1;
}

unsigned int dusk_alarm(unsigned int seconds) {
    (void)seconds;
    return 0;
}

/* --- Streams, descriptors, user -------------------------------------------------------- */

/* The program wants its stdin, stdout or stderr on /dev/null: point the run's stream
 * there instead of replacing a descriptor that the app shares with other commands. */
int dusk_stdfd_devnull(int do_stdin, int do_stdout, int do_stderr) {
    struct run *run = current;
    int wanted[3] = {do_stdin, do_stdout, do_stderr};
    for (int i = 0; i < 3; i++) {
        if (!wanted[i])
            continue;
        if (run == NULL)
            return -1;
        if (run->devnull[i] == NULL && (run->devnull[i] = fopen("/dev/null", i == 0 ? "r" : "w")) == NULL)
            return -1;
        switch (i) {
        case 0: thread_stdin = run->devnull[i]; break;
        case 1: thread_stdout = run->devnull[i]; break;
        default: thread_stderr = run->devnull[i]; break;
        }
    }
    return 0;
}

/* fclose() of the program: the run's standard streams, and the /dev/null ones that
 * dusk_stdfd_devnull() put in their place, stay open for ios_system and finish(). */
int dusk_fclose(FILE *stream) {
    struct run *run = current;
    if (stream == NULL) {
        errno = EBADF;
        return EOF;
    }
    bool standard = stream == thread_stdin || stream == thread_stdout || stream == thread_stderr;
    if (run != NULL) {
        standard = standard || stream == run->in || stream == run->out || stream == run->err;
        for (int i = 0; i < 3; i++)
            standard = standard || stream == run->devnull[i];
    }
    if (!standard) {
        forget(fileno(stream));
        return fclose(stream);
    }
    return stream == thread_stdin || (run != NULL && stream == run->in) ? 0 : fflush(stream);
}

void dusk_closefrom(int lowfd) {
    (void)lowfd;
}

struct user {
    struct passwd entry;
    char buffer[2048];
    char home[MAXPATHLEN];
};

static __thread struct user user;

struct passwd *dusk_getpwuid(uid_t uid) {
    struct passwd *found = NULL;
    if (getpwuid_r(uid, &user.entry, user.buffer, sizeof user.buffer, &found) != 0 || found == NULL) {
        if (uid != getuid())
            return NULL;
        memset(&user.entry, 0, sizeof user.entry);
        user.entry.pw_name = "mobile";
        user.entry.pw_passwd = "*";
        user.entry.pw_uid = uid;
        user.entry.pw_gid = getgid();
        user.entry.pw_gecos = "";
        user.entry.pw_shell = "/bin/sh";
    }
    const char *home = ios_getenv("HOME");
    if (uid == getuid() && home != NULL && *home != '\0' && strlen(home) < sizeof user.home) {
        strcpy(user.home, home);
        user.entry.pw_dir = user.home;
    }
    return &user.entry;
}
