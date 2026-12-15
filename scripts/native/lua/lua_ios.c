/*
 * The Lua interpreter's state and its interruption, for the lua framework (lua_ios.h).
 *
 * Stopping a command. ios_kill() stops the session's command: when the process has a
 * SIGINT handler it calls that handler on its own thread and then cancels the command's
 * thread; without one, for a command named lua, it sends SIGINT to the thread, whose
 * default action would end the app. lua.c sets its handler only while Lua code runs and
 * puts the default action back after, so here a handler is installed whenever an
 * interpreter starts and stays installed. It does what lua.c's handler does, for every
 * interpreter that is running: sets a hook that raises "interrupted!" at the next
 * instruction (lua_sethook may be called from another thread or a signal handler). The
 * states are registered when lua.c creates them and leave the registry when lua.c or
 * os.exit() closes them, or when the run ends without closing its state (os.exit(),
 * cancellation), which then stays allocated.
 *
 * Cancellation. The cancellation that ios_kill() sends right after the handler would end
 * the thread at the next cancellation point, wherever that is: inside a write to a stream
 * or inside NSLog, whose locks would then stay taken for good (later commands hang, the
 * app aborts). The run therefore keeps cancellation off, and a count hook turns it on for
 * a moment every million instructions, between two instructions of the Lua VM, where the
 * thread holds no lock: a run whose SIGINT handler was replaced by another command's still
 * ends there. A Lua script that replaces the hook (debug.sethook) gives that up. When
 * lua.c returns, cancellation stays off, so a pending one never fires in ios_system's
 * cleanup of the command.
 */
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "lauxlib.h"
#include "lua.h"

extern char *ios_getenv(const char *name);

#define MAX_STATES 32
#define CANCEL_CHECK_INSTRUCTIONS 1000000

int dusk_lua_main(int argc, char **argv); /* lua.c's main() */
int lua_main(int argc, char **argv) __attribute__((visibility("default")));

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static lua_State *states[MAX_STATES];
static __thread lua_State *running; /* the state of this thread's run, until closed */

static void stop(lua_State *L, lua_Debug *ar) {
    (void)ar;
    lua_sethook(L, NULL, 0, 0);
    luaL_error(L, "interrupted!");
}

static void check_cancel(lua_State *L, lua_Debug *ar) {
    (void)L;
    (void)ar;
    pthread_setcancelstate(PTHREAD_CANCEL_ENABLE, NULL);
    pthread_testcancel();
    pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL);
}

/* SIGINT, or a direct call from ios_kill(): stop every running interpreter. A real signal
 * may arrive while this thread holds the lock, so it never waits for it. */
static void interrupt(int sig) {
    (void)sig;
    if (pthread_mutex_trylock(&lock) != 0)
        return;
    for (int i = 0; i < MAX_STATES; i++)
        if (states[i] != NULL)
            lua_sethook(states[i], stop, LUA_MASKCALL | LUA_MASKRET | LUA_MASKLINE | LUA_MASKCOUNT, 1);
    pthread_mutex_unlock(&lock);
}

static void unregister(lua_State *L) {
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_STATES; i++)
        if (states[i] == L)
            states[i] = NULL;
    pthread_mutex_unlock(&lock);
}

static void install_handler(void) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = interrupt;
    sigemptyset(&action.sa_mask);
    sigaction(SIGINT, &action, NULL);
}

lua_State *dusk_lua_newstate(void) {
    install_handler();
    lua_State *L = luaL_newstate();
    if (L == NULL)
        return NULL;
    bool registered = false;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_STATES && !registered; i++)
        if (states[i] == NULL) {
            states[i] = L;
            registered = true;
        }
    pthread_mutex_unlock(&lock);
    if (!registered) {
        lua_close(L);
        return NULL; /* lua.c: "cannot create state: not enough memory" */
    }
    running = L;
    lua_sethook(L, check_cancel, LUA_MASKCOUNT, CANCEL_CHECK_INSTRUCTIONS);
    return L;
}

void dusk_lua_close(lua_State *L) {
    if (running == L)
        running = NULL;
    unregister(L);
    lua_close(L);
}

/* A run that ends by os.exit() or cancellation, whose state lua.c did not close. */
static void forget_running(void *unused) {
    (void)unused;
    if (running != NULL) {
        unregister(running);
        running = NULL;
    }
}

int lua_main(int argc, char **argv) {
    int status;
    pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL);
    pthread_cleanup_push(forget_running, NULL);
    status = dusk_lua_main(argc, argv);
    pthread_cleanup_pop(1);
    return status;
}

/* os.tmpname(): a new empty file in TMPDIR (the app's tmp folder). */
int dusk_lua_tmpname(char *buffer, size_t size) {
    const char *folder = ios_getenv("TMPDIR");
    if (folder == NULL || *folder == '\0')
        return 1;
    const char *slash = folder[strlen(folder) - 1] == '/' ? "" : "/";
    if ((size_t)snprintf(buffer, size, "%s%slua_XXXXXX", folder, slash) >= size)
        return 1;
    int fd = mkstemp(buffer);
    if (fd == -1)
        return 1;
    close(fd);
    return 0;
}
