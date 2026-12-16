// CPython as an ios_system command: python3_main() is what commandDictionary.plist names for
// `python3` and `python`. The app calls python3_ios_interrupt() to stop running commands.
//
// python3_ios_abandoned() counts the commands abandoned so far (below), and
// python3_ios_abandoned_alive() those of them whose thread still runs: the shell refuses every
// command after one stays alive, since it may still change the process. python3_ios_running()
// counts the commands still waited for: ios_system never waits for the middle stage of a
// pipeline of three, so the shell interrupts what is left when its line ends.
//
// ios_system runs every command as a thread of the app, and CPython runs once per process, so:
//
// - The main interpreter is initialised once, on first use; the shim runs nothing in it after
//   that. Every command runs in a fresh sub-interpreter with its own GIL (PEP 684) and is
//   ended with it: modules, sys.path, sys.argv, sys.stdout and __main__ of one command never
//   reach the next, and two commands of a pipeline run side by side. No shipped module can
//   run code in another interpreter: _interpreters and its kin are not built, and the audit
//   hook below refuses them and any extension module from outside the app bundle.
// - CPython reads and writes the process descriptors 0, 1 and 2. The command's thread_stdin,
//   thread_stdout and thread_stderr are duplicated, and the runner (_duskcode_runner.py) makes
//   sys.stdin, sys.stdout and sys.stderr of the sub-interpreter from the duplicates.
// - Python runs on its own thread with cancellation disabled. ios_kill() cancels a command's
//   thread with pthread_cancel(), which would unwind C frames that hold the interpreter's
//   locks; here the command thread only waits. python3_ios_interrupt() raises
//   KeyboardInterrupt in each running command instead. A command that does not stop within
//   ABANDON_SECONDS (blocked in a system call, or in C code that holds its GIL) is abandoned:
//   its descriptors are pointed at /dev/null and the command returns 130, while its thread and
//   sub-interpreter finish in the background or never.
// - SystemExit is handled by the runner and becomes the command's status; os._exit() and
//   os.abort() raise SystemExit instead of ending the app. What cannot be contained in-process
//   (a crash in C code, os.kill() of the app) is listed in Packages/IOSSystem/NATIVE.md.
#include <Python.h>

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

// Exported by ios_system.framework (its header pulls in Foundation).
extern __thread FILE *thread_stdin;
extern __thread FILE *thread_stdout;
extern __thread FILE *thread_stderr;
extern int ios_isatty(int fd);
extern int ios_getstdin(void);
extern pid_t ios_currentPid(void);
extern char **environmentVariables(pid_t pid);

#define EXPORT __attribute__((visibility("default")))
EXPORT int python3_main(int argc, char **argv);
EXPORT void python3_ios_interrupt(void);
EXPORT int python3_ios_abandoned(void);
EXPORT int python3_ios_abandoned_alive(void);
EXPORT int python3_ios_running(void);

enum { ABANDON_SECONDS = 3, MAX_INTERRUPTS = 5, WORKER_STACK = 16 << 20 };
static const uint64_t NANOSECONDS = 1000000000; // per second

typedef enum { RUN_STARTING, RUN_RUNNING, RUN_CLOSING, RUN_DONE } RunState;

// One command. The command thread and the worker each hold a reference, and so does an
// interrupter while it runs; the last one frees it. `lock` guards everything below it.
typedef struct Run {
    pthread_mutex_t lock;
    pthread_cond_t changed;
    int refs;
    RunState state;
    bool interrupted; // python3_ios_interrupt() was called: the abandon clock runs once RUNNING
    bool abandoned;
    int interrupts;   // interrupters started
    int interrupters; // interrupters running; the worker ends the interpreter only at 0
    PyInterpreterState *interp;
    unsigned long thread_id;
    int status;
    int argc;
    char **argv;
    char **env; // the command's environment, NULL-terminated
    int fds[3]; // owned by the worker
    dev_t dev[3]; // what fds[i] was when the shim opened it (owns())
    ino_t ino[3];
    bool tty_in, tty_out;
    struct Run *next; // in `runs`
} Run;

static pthread_mutex_t runs_lock = PTHREAD_MUTEX_INITIALIZER;
static Run *runs;

static pthread_mutex_t init_lock = PTHREAD_MUTEX_INITIALIZER;
static int init_state;         // 0 not yet, 1 ready, -1 failed
static _Atomic(bool) broken;   // a worker died inside the interpreter: do not use it again
static _Atomic(int) abandoned; // commands left running after an interrupt
static _Atomic(int) abandoned_alive; // of them, those whose worker has not ended yet
// "<App>.app/Frameworks/", resolved: the only place extension modules load from. Written
// once by initialize(), before the audit hook can run.
static char frameworks[PATH_MAX];

// --- Small helpers ---------------------------------------------------------------------------

static void say(int fd, const char *message) {
    size_t left = strlen(message);
    while (left > 0) {
        ssize_t n = write(fd, message, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        message += n;
        left -= (size_t)n;
    }
}

static void release(Run *run) {
    pthread_mutex_lock(&run->lock);
    bool last = --run->refs == 0;
    pthread_mutex_unlock(&run->lock);
    if (!last) return;
    for (int i = 0; i < run->argc; i++) free(run->argv[i]);
    free(run->argv);
    for (char **entry = run->env; entry != NULL && *entry != NULL; entry++) free(*entry);
    free(run->env);
    pthread_mutex_destroy(&run->lock);
    pthread_cond_destroy(&run->changed);
    free(run);
}

static void unlist(Run *run) {
    pthread_mutex_lock(&runs_lock);
    for (Run **p = &runs; *p != NULL; p = &(*p)->next) {
        if (*p == run) {
            *p = run->next;
            break;
        }
    }
    pthread_mutex_unlock(&runs_lock);
}

// A private copy of a command stream's descriptor, so that ios_system closing its FILE does
// not close what Python still uses. /dev/null when the stream is missing.
static int private_fd(FILE *stream, int flags) {
    int fd = stream != NULL ? fileno(stream) : -1;
    return fd >= 0 ? fcntl(fd, F_DUPFD_CLOEXEC, 3) : open("/dev/null", flags | O_CLOEXEC);
}

// Notes which file run->fds[i] is, for owns(). False when it cannot be read.
static bool note_owned(Run *run, int i) {
    struct stat info;
    if (fstat(run->fds[i], &info) != 0) return false;
    run->dev[i] = info.st_dev;
    run->ino[i] = info.st_ino;
    return true;
}

// True while run->fds[i] is still the file the shim opened. The command may close one of its
// descriptors and reuse the number for a file of its own (or the app may, once it is closed):
// the shim then never closes it or points it at /dev/null.
static bool owns(const Run *run, int i) {
    struct stat info;
    return fstat(run->fds[i], &info) == 0 && info.st_dev == run->dev[i] && info.st_ino == run->ino[i];
}

// --- The audit hook --------------------------------------------------------------------------

// Modules no command may import, whatever file would provide them. build-python.sh does not
// ship them; the hook also keeps a file of that name on sys.path from standing in for one.
// _interpreters, _interpchannels and _interpqueues reach every interpreter of the process
// (the main one included); _ctypes calls any C function; _remote_debugging reads process
// memory; resource's setrlimit would starve the app of descriptors.
static const char *const denied_modules[] = {
    "_interpreters", "_interpchannels", "_interpqueues", "_ctypes", "_remote_debugging", "resource",
};

// An import names a denied module when its full name is one: a package's own `pkg.resource`
// is not. An extension module (`extension`, loaded by _imp.create_dynamic()) is compared by
// the last part of its name, since its init function is named after that part.
static bool denied_module(const char *name, bool extension) {
    const char *dot = extension ? strrchr(name, '.') : NULL;
    const char *compared = dot != NULL ? dot + 1 : name;
    for (size_t i = 0; i < sizeof(denied_modules) / sizeof(*denied_modules); i++) {
        if (strcmp(compared, denied_modules[i]) == 0) return true;
    }
    return false;
}

// Audited events no command may raise. ctypes.dlopen loads native code; sys.remote_exec runs
// code in another process. sys._current_frames() and sys._current_exceptions() return the
// frames of every interpreter of the process: one command could read and change another's
// variables, and touching a frame of another interpreter crashes the app. os.kill(),
// os.killpg() and signal.pthread_kill() could only reach the app itself, its process group
// or one of its threads: the app is the only process.
static const char *const denied_events[] = {
    "ctypes.dlopen", "sys.remote_exec", "sys._current_frames", "sys._current_exceptions",
    "os.kill", "os.killpg", "signal.pthread_kill",
};

static bool denied_event(const char *event) {
    for (size_t i = 0; i < sizeof(denied_events) / sizeof(*denied_events); i++) {
        if (strcmp(event, denied_events[i]) == 0) return true;
    }
    return false;
}

// True when `path` resolves to a file under `frameworks`, the signed bundle's Frameworks.
static bool in_frameworks(PyObject *path) {
    PyObject *bytes = NULL;
    if (!PyUnicode_FSConverter(path, &bytes)) {
        PyErr_Clear();
        return false;
    }
    char resolved[PATH_MAX];
    bool inside = realpath(PyBytes_AS_STRING(bytes), resolved) != NULL &&
                  strncmp(resolved, frameworks, strlen(frameworks)) == 0;
    Py_DECREF(bytes);
    return inside;
}

// Runs for every audited event of every interpreter, with that interpreter's GIL held. The
// "import" event names the module and, when _imp.create_dynamic() loads an extension module,
// its file. This is defence in depth, not a boundary: code that already runs in-process can
// do harm without imports, and iOS code signing is what keeps foreign native code out.
static int audit(const char *event, PyObject *args, void *data) {
    if (denied_event(event)) {
        PyErr_Format(PyExc_PermissionError, "%s is not available in this app", event);
        return -1;
    }
    if (strcmp(event, "import") != 0 || !PyTuple_Check(args) || PyTuple_GET_SIZE(args) < 2) return 0;
    PyObject *name = PyTuple_GET_ITEM(args, 0);
    PyObject *file = PyTuple_GET_ITEM(args, 1);
    const char *utf8 = PyUnicode_Check(name) ? PyUnicode_AsUTF8(name) : NULL;
    if (utf8 == NULL) {
        PyErr_Clear();
        PyErr_SetString(PyExc_ImportError, "import of a module without a name");
        return -1;
    }
    if (denied_module(utf8, file != Py_None)) {
        PyErr_Format(PyExc_ModuleNotFoundError, "No module named '%s'", utf8);
        return -1;
    }
    if (file != Py_None && !in_frameworks(file)) {
        PyErr_Format(PyExc_ImportError, "%s: extension modules outside the app bundle are not loaded", utf8);
        return -1;
    }
    return 0;
}

// --- The main interpreter --------------------------------------------------------------------

// Finds the app bundle from this framework's path (<App>.app/Frameworks/python3_ios.framework/
// python3_ios): sets `frameworks` and writes the standard library's home, <App>.app/python.
static bool locate_bundle(int err, char *home, size_t size) {
    Dl_info info;
    if (dladdr((const void *)&python3_main, &info) == 0 || info.dli_fname == NULL) {
        say(err, "python3: cannot locate the app bundle\n");
        return false;
    }
    const char *marker = NULL;
    for (const char *p = strstr(info.dli_fname, "/Frameworks/"); p != NULL; p = strstr(p + 1, "/Frameworks/")) {
        marker = p; // the last one
    }
    char bundle[PATH_MAX], resolved[PATH_MAX];
    if (marker == NULL || (size_t)(marker - info.dli_fname) >= sizeof(bundle)) {
        say(err, "python3: unexpected framework location\n");
        return false;
    }
    snprintf(bundle, sizeof(bundle), "%.*s", (int)(marker - info.dli_fname), info.dli_fname);
    if (realpath(bundle, resolved) == NULL ||
        snprintf(frameworks, sizeof(frameworks), "%s/Frameworks/", resolved) >= (int)sizeof(frameworks) ||
        snprintf(home, size, "%s/python", resolved) >= (int)size) {
        say(err, "python3: unexpected framework location\n");
        return false;
    }
    return true;
}

// Initialises CPython on the calling thread with a configuration that reads nothing from the
// environment: the standard library comes from the app bundle (python/lib/python3.14) whatever
// PYTHONHOME or PYTHONPATH say, nothing installs signal handlers (ios_kill() calls a SIGINT
// handler from another thread), and no bytecode is written (the bundled standard library is
// precompiled; a writable cache would let one command change what later imports run). The
// audit hook goes in first, so that it sees every interpreter.
// Per-command settings (PYTHONPATH, the user site, -I, -E) are applied by the runner.
static bool initialize(int err) {
    char home[PATH_MAX];
    if (!locate_bundle(err, home, sizeof(home))) return false;
    PyStatus status = PySys_AddAuditHook(audit, NULL) == 0 ? PyStatus_Ok() : PyStatus_Error("no audit hook");
    if (PyStatus_Exception(status)) goto failed;

    PyPreConfig preconfig;
    PyPreConfig_InitPythonConfig(&preconfig);
    preconfig.use_environment = 0;
    preconfig.utf8_mode = 1;
    preconfig.configure_locale = 0;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) goto failed;

    PyConfig config;
    PyConfig_InitPythonConfig(&config);
    config.use_environment = 0;
    config.user_site_directory = 0; // the runner adds it per command
    config.parse_argv = 0;
    config.configure_c_stdio = 0;
    config.install_signal_handlers = 0;
    config.write_bytecode = 0;
    config.site_import = 1;
    config.pathconfig_warnings = 0;
    config.remote_debug = 0; // sys.remote_exec() into this process

    status = PyConfig_SetBytesString(&config, &config.home, home);
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) goto failed;

    // ios_system dlclose()s the command's library after every run. Python must stay mapped:
    // sub-interpreters of abandoned commands may still be running.
    Dl_info info;
    if (dladdr((const void *)&python3_main, &info) != 0 && info.dli_fname != NULL) {
        dlopen(info.dli_fname, RTLD_NOW | RTLD_NODELETE);
    }
    PyEval_SaveThread();
    return true;

failed:
    say(err, "python3: cannot initialise Python: ");
    say(err, status.err_msg != NULL ? status.err_msg : "unknown error");
    say(err, "\n");
    return false;
}

static bool ensure_initialized(int err) {
    pthread_mutex_lock(&init_lock);
    if (init_state == 0) init_state = initialize(err) ? 1 : -1;
    bool ready = init_state == 1;
    pthread_mutex_unlock(&init_lock);
    if (!ready) say(err, "python3: Python is not available\n");
    return ready;
}

// --- One command in a sub-interpreter --------------------------------------------------------

// A list of str (argv) or bytes (environment entries) from a NULL-terminated array.
static PyObject *string_list(char **strings, bool as_bytes) {
    PyObject *list = PyList_New(0);
    for (char **s = strings; list != NULL && s != NULL && *s != NULL; s++) {
        PyObject *item = as_bytes ? PyBytes_FromString(*s) : PyUnicode_DecodeFSDefault(*s);
        if (item == NULL || PyList_Append(list, item) < 0) Py_CLEAR(list);
        Py_XDECREF(item);
    }
    return list;
}

// Calls _duskcode_runner.main(), which never lets an exception out on purpose. An exception
// that escapes anyway (a KeyboardInterrupt raised between two of its statements) is reported
// here; PyErr_Print() is never used, because for SystemExit it ends the process.
static int call_runner(Run *run) {
    PyObject *result = NULL;
    PyObject *module = PyImport_ImportModule("_duskcode_runner");
    PyObject *args = module != NULL ? string_list(run->argv, false) : NULL;
    PyObject *env = args != NULL ? string_list(run->env, true) : NULL;
    if (env != NULL) {
        result = PyObject_CallMethod(module, "main", "OOiiiii", args, env, run->fds[0],
                                     run->fds[1], run->fds[2], run->tty_in, run->tty_out);
    }
    Py_XDECREF(env);
    Py_XDECREF(args);
    Py_XDECREF(module);
    if (result != NULL) {
        long status = PyLong_AsLong(result);
        Py_DECREF(result);
        if (!PyErr_Occurred()) return (int)status;
    }
    PyObject *exc = PyErr_GetRaisedException();
    int status = PyErr_GivenExceptionMatches(exc, PyExc_KeyboardInterrupt) ? 130 : 1;
    PyObject *text = exc != NULL ? PyObject_Repr(exc) : NULL;
    const char *message = text != NULL ? PyUnicode_AsUTF8(text) : NULL;
    say(run->fds[2], "python3: ");
    say(run->fds[2], message != NULL ? message : "internal error");
    say(run->fds[2], "\n");
    PyErr_Clear();
    Py_XDECREF(text);
    Py_XDECREF(exc);
    return status;
}

static int run_in_subinterpreter(Run *run) {
    if (!ensure_initialized(run->fds[2])) return 1;

    PyGILState_STATE gil = PyGILState_Ensure();
    PyThreadState *main_state = PyThreadState_Get();
    PyThreadState *state = NULL;
    const PyInterpreterConfig config = {
        .use_main_obmalloc = 0,
        .allow_fork = 0,
        .allow_exec = 0,
        .allow_threads = 1,
        .allow_daemon_threads = 0,
        .check_multi_interp_extensions = 1,
        .gil = PyInterpreterConfig_OWN_GIL,
    };
    PyStatus status = Py_NewInterpreterFromConfig(&state, &config);
    if (PyStatus_Exception(status)) {
        say(run->fds[2], "python3: cannot start an interpreter: ");
        say(run->fds[2], status.err_msg != NULL ? status.err_msg : "unknown error");
        say(run->fds[2], "\n");
        PyGILState_Release(gil);
        return 1;
    }

    // The interrupter needs this thread's id and interpreter; it waits for the GIL, so the
    // run lock is never taken while holding it. A command interrupted while it was starting
    // never runs: the interrupt had nothing to raise KeyboardInterrupt in.
    bool interrupted;
    Py_BEGIN_ALLOW_THREADS
    pthread_mutex_lock(&run->lock);
    run->interp = PyThreadState_GetInterpreter(state);
    run->thread_id = PyThread_get_thread_ident();
    run->state = RUN_RUNNING;
    interrupted = run->interrupted;
    pthread_cond_broadcast(&run->changed);
    pthread_mutex_unlock(&run->lock);
    Py_END_ALLOW_THREADS

    int result = interrupted ? 130 : call_runner(run);

    // No interrupter may touch the interpreter once it is being ended.
    Py_BEGIN_ALLOW_THREADS
    pthread_mutex_lock(&run->lock);
    run->state = RUN_CLOSING;
    while (run->interrupters > 0) pthread_cond_wait(&run->changed, &run->lock);
    pthread_mutex_unlock(&run->lock);
    Py_END_ALLOW_THREADS
    PyThreadState_SetAsyncExc(PyThread_get_thread_ident(), NULL); // drop a late interrupt
    PyErr_Clear();

    Py_EndInterpreter(state); // joins the command's threads, runs its atexit handlers
    PyThreadState_Swap(main_state);
    PyGILState_Release(gil);
    return result;
}

static void finish(Run *run, int status) {
    unlist(run);
    // Under the lock: wait_for() may be pointing these descriptors at /dev/null.
    pthread_mutex_lock(&run->lock);
    for (int i = 0; i < 3; i++) {
        if (owns(run, i)) close(run->fds[i]);
    }
    if (run->abandoned) abandoned_alive--;
    run->status = status;
    run->state = RUN_DONE;
    pthread_cond_broadcast(&run->changed);
    pthread_mutex_unlock(&run->lock);
    release(run);
}

// The worker thread ended inside the interpreter: ios_system's SIGSEGV/SIGBUS handler ends the
// faulting thread with pthread_exit(). The interpreter may hold locks that are never released.
static void worker_died(void *arg) {
    broken = true;
    finish((Run *)arg, 139);
}

static void *worker(void *arg) {
    Run *run = arg;
    pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL);
    int status;
    pthread_cleanup_push(worker_died, run);
    status = run_in_subinterpreter(run);
    pthread_cleanup_pop(0);
    finish(run, status);
    return NULL;
}

// --- Interrupts ------------------------------------------------------------------------------

// Raises KeyboardInterrupt in the command's main thread. Runs on its own thread: getting the
// sub-interpreter's GIL can take as long as the command holds it.
static void *interrupter(void *arg) {
    Run *run = arg;
    pthread_mutex_lock(&run->lock);
    bool running = run->state == RUN_RUNNING;
    if (running) run->interrupters++;
    PyInterpreterState *interp = run->interp;
    unsigned long thread_id = run->thread_id;
    pthread_mutex_unlock(&run->lock);
    if (running) {
        PyThreadState *state = PyThreadState_New(interp);
        PyEval_RestoreThread(state);
        PyThreadState_SetAsyncExc(thread_id, PyExc_KeyboardInterrupt);
        PyThreadState_Clear(state);
        PyThreadState_DeleteCurrent();
        pthread_mutex_lock(&run->lock);
        run->interrupters--;
        pthread_cond_broadcast(&run->changed);
        pthread_mutex_unlock(&run->lock);
    }
    release(run);
    return NULL;
}

void python3_ios_interrupt(void) {
    pthread_mutex_lock(&runs_lock);
    for (Run *run = runs; run != NULL; run = run->next) {
        pthread_mutex_lock(&run->lock);
        bool start = run->state == RUN_RUNNING && !run->abandoned && run->interrupters == 0 &&
                     run->interrupts < MAX_INTERRUPTS;
        if (start) {
            run->interrupts++;
            run->refs++;
        }
        run->interrupted = true;
        pthread_cond_broadcast(&run->changed); // starts the abandon clock
        pthread_mutex_unlock(&run->lock);
        pthread_t thread;
        if (start && pthread_create(&thread, NULL, interrupter, run) == 0) {
            pthread_detach(thread);
        } else if (start) {
            release(run);
        }
    }
    pthread_mutex_unlock(&runs_lock);
}

// --- The command -----------------------------------------------------------------------------

static bool copy_environment(Run *run, char **env) {
    size_t count = 0;
    while (env != NULL && env[count] != NULL) count++;
    run->env = calloc(count + 1, sizeof(char *));
    if (run->env == NULL) return false;
    for (size_t i = 0; i < count; i++) {
        run->env[i] = strdup(env[i]);
        if (run->env[i] == NULL) return false;
    }
    return true;
}

static Run *new_run(int argc, char **argv) {
    Run *run = calloc(1, sizeof(Run));
    char **copy = calloc((size_t)argc + 1, sizeof(char *));
    if (run == NULL || copy == NULL) {
        free(run);
        free(copy);
        return NULL;
    }
    pthread_mutex_init(&run->lock, NULL);
    pthread_cond_init(&run->changed, NULL);
    run->refs = 2; // command thread and worker
    run->argv = copy;
    for (int i = 0; i < argc; i++) {
        // ios_system renames concurrent Python commands pythonA, pythonB, …
        copy[i] = strdup(i == 0 ? "python3" : argv[i]);
        if (copy[i] == NULL) break;
        run->argc = i + 1;
    }
    // ios_system keeps each command's environment apart from the process's (`VAR=x cmd`,
    // `env VAR=x cmd`, `export`): copy it now, before another command starts.
    bool env_copied = copy_environment(run, environmentVariables(ios_currentPid()));
    run->fds[0] = private_fd(thread_stdin, O_RDONLY);
    run->fds[1] = private_fd(thread_stdout, O_WRONLY);
    run->fds[2] = private_fd(thread_stderr, O_WRONLY);
    run->tty_in = thread_stdin != NULL && ios_isatty(fileno(thread_stdin));
    run->tty_out = thread_stdout != NULL && ios_isatty(fileno(thread_stdout));
    bool noted = true;
    for (int i = 0; i < 3; i++) noted = noted && run->fds[i] >= 0 && note_owned(run, i);
    if (run->argc != argc || !env_copied || !noted) {
        for (int i = 0; i < 3; i++) if (run->fds[i] >= 0) close(run->fds[i]);
        run->refs = 1;
        release(run);
        return NULL;
    }
    return run;
}

int python3_ios_abandoned(void) {
    return abandoned;
}

int python3_ios_abandoned_alive(void) {
    return abandoned_alive;
}

int python3_ios_running(void) {
    int count = 0;
    pthread_mutex_lock(&runs_lock);
    for (Run *run = runs; run != NULL; run = run->next) {
        pthread_mutex_lock(&run->lock);
        if (!run->abandoned) count++;
        pthread_mutex_unlock(&run->lock);
    }
    pthread_mutex_unlock(&runs_lock);
    return count;
}

// Waits for the worker. After the first interrupt it waits ABANDON_SECONDS more, then lets go:
// /dev/null replaces the command's descriptors (so readers of its pipes see end of file and
// writers fail) and the command ends with 130. The deadline is on the monotonic clock, so a
// change of the wall clock neither shortens nor stretches it. The clock starts once the
// command runs: starting Python the first time can take longer than the deadline, and an
// interrupt that comes earlier keeps the command from running at all.
static int wait_for(Run *run) {
    pthread_mutex_lock(&run->lock);
    uint64_t deadline = 0; // CLOCK_MONOTONIC nanoseconds; 0 until the first interrupt
    while (run->state != RUN_DONE) {
        if (run->interrupted && run->state != RUN_STARTING && deadline == 0) {
            deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC) + (uint64_t)ABANDON_SECONDS * NANOSECONDS;
        }
        int waited;
        if (deadline == 0) {
            waited = pthread_cond_wait(&run->changed, &run->lock);
        } else {
            uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
            uint64_t left = deadline > now ? deadline - now : 0;
            struct timespec relative = {(time_t)(left / NANOSECONDS), (long)(left % NANOSECONDS)};
            waited = left == 0 ? ETIMEDOUT : pthread_cond_timedwait_relative_np(&run->changed, &run->lock, &relative);
        }
        if (waited == ETIMEDOUT && run->state != RUN_DONE) {
            run->abandoned = true;
            abandoned++;
            abandoned_alive++;
            int null = open("/dev/null", O_RDWR | O_CLOEXEC);
            if (owns(run, 2)) say(run->fds[2], "python3: still running after an interrupt; left in the background\n");
            for (int i = 0; i < 3 && null >= 0; i++) {
                if (owns(run, i) && dup2(null, run->fds[i]) >= 0) note_owned(run, i);
            }
            if (null >= 0) close(null);
            pthread_mutex_unlock(&run->lock);
            return 130;
        }
    }
    int status = run->status;
    pthread_mutex_unlock(&run->lock);
    return status;
}

// ios_system does not close the stdin of a command named python* (it expects CPython to). A
// pipe left open would block the command writing into it, so it is closed here unless it is
// the session's own stdin, the rule ios_system applies to every other command.
static void close_command_stdin(void) {
    if (thread_stdin == NULL) return;
    int fd = fileno(thread_stdin);
    if (fd > 2 && fd != ios_getstdin()) fclose(thread_stdin);
}

int python3_main(int argc, char **argv) {
    // Never unwind this thread: it only waits, and pthread_cancel() from ios_kill() is
    // answered by python3_ios_interrupt().
    pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL);
    FILE *err = thread_stderr != NULL ? thread_stderr : stderr;
    if (broken) {
        fputs("python3: Python crashed earlier in this session; restart the app to use it again\n", err);
        return 1;
    }
    Run *run = new_run(argc, argv);
    if (run == NULL) {
        fprintf(err, "python3: %s\n", strerror(errno != 0 ? errno : ENOMEM));
        return 1;
    }
    pthread_mutex_lock(&runs_lock);
    run->next = runs;
    runs = run;
    pthread_mutex_unlock(&runs_lock);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, WORKER_STACK);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t thread;
    int created = pthread_create(&thread, &attr, worker, run);
    pthread_attr_destroy(&attr);
    if (created != 0) {
        fprintf(err, "python3: %s\n", strerror(created));
        finish(run, 1); // drops the worker's reference
        release(run);
        return 1;
    }
    int status = wait_for(run);
    release(run);
    close_command_stdin();
    return status;
}
