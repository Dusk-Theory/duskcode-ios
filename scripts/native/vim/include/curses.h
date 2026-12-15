/*
 * The iOS SDK has libncurses but not its headers. vim (os_mac.h) includes <curses.h> for
 * the termcap functions, the only part of curses it uses; these are their declarations
 * as in ncurses' termcap.h. The variables ospeed, PC, UP and BC are declared by vim
 * itself (OSPEED_EXTERN, UP_BC_PC_EXTERN).
 */
#ifndef DUSK_CURSES_H
#define DUSK_CURSES_H

#ifdef __cplusplus
extern "C" {
#endif

extern int tgetent(char *buffer, const char *name);
extern int tgetflag(const char *id);
extern int tgetnum(const char *id);
extern char *tgetstr(const char *id, char **area);
extern char *tgoto(const char *capability, int column, int row);
extern int tputs(const char *string, int lines, int (*put)(int));

#ifdef __cplusplus
}
#endif

#endif /* DUSK_CURSES_H */
