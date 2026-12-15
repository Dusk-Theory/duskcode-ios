/*
 * Force-included (`-include`) into every Lua source file that build-native.sh compiles
 * for the lua framework (the interpreter, lua_main). luac is built with ios_program.h
 * instead, like the other programs.
 *
 * The interpreter can run more than once at a time (`lua a.lua | lua b.lua`), so it is not
 * entered through ios_program.c: ios_command.h gives it the command's own streams and
 * environment, and this header the rest:
 *
 *   - no other programs: os.execute() reports that there is no shell, io.popen() fails;
 *   - no dynamic C modules (LUA_USE_DLOPEN is not defined): `require` loads Lua files only;
 *   - os.tmpname() creates its file in TMPDIR, not /tmp;
 *   - lua.c never changes SIGINT: lua_ios.c installs one handler for the process that stops
 *     every running interpreter, creates and closes the interpreter's state, and is the
 *     entry point (lua_main), around lua.c's main().
 */
#ifndef DUSK_LUA_IOS_H
#define DUSK_LUA_IOS_H

#include <signal.h>

#include "../ios_command.h"

struct lua_State;
extern struct lua_State *dusk_lua_newstate(void);
extern void dusk_lua_close(struct lua_State *L);
extern int dusk_lua_tmpname(char *buffer, size_t size);

#define l_system(cmd) ((cmd) == NULL ? 0 : -1)
#define l_popen(L, c, m) ((void)(c), (void)(m), luaL_error(L, "'popen' not supported"), (FILE *)0)
#define l_pclose(L, file) ((void)(L), (void)(file), -1)

#define LUA_TMPNAMBUFSIZE 1024
#define lua_tmpnam(b, e) { e = dusk_lua_tmpname(b, sizeof(b)); }

#define lua_stdin_is_tty() isatty(fileno(stdin))

/* lua.c (DUSK_LUA_MAIN) gets its state from lua_ios.c and leaves SIGINT alone; lua.c and
 * loslib.c (os.exit) close the state through lua_ios.c (DUSK_LUA_CLOSE). */
#ifdef DUSK_LUA_MAIN
#define luaL_newstate dusk_lua_newstate
#define sigaction(sig, act, old) 0
#endif
#ifdef DUSK_LUA_CLOSE
#define lua_close dusk_lua_close
#endif

#endif /* DUSK_LUA_IOS_H */
