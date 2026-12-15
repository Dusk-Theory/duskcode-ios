# Passed by build-native.sh as CMAKE_PROJECT_INCLUDE: every target of the project compiles
# with ios_stdio.h force-included. Directory compile options do not reach the configure
# checks (try_compile), so those still probe the plain SDK.
add_compile_options("SHELL:-include ${CMAKE_CURRENT_LIST_DIR}/ios_stdio.h")
