# Native components of the built-in shell

`scripts/build-native.sh` builds every framework of this package into `Frameworks/`
(git-ignored). This file records what goes into them, where it comes from, which commands
the app exposes, and which known vulnerabilities each version has. A full build takes about
7 minutes on an Apple silicon Mac once the sources are downloaded. `--only openssh,vim`
rebuilds some components after a full build in the same work directory.

## Frameworks

| Framework | Contents | Version | Built from |
|---|---|---|---|
| `openssl` | libssl + libcrypto, one dylib | OpenSSL 3.5.10 (3.5 LTS) | source |
| `libssh2` | libssh2 (OpenSSL backend, zlib) | main snapshot, commit `62acd79` (reports `1.11.2_DEV`) | source |
| `curl_ios` | curl tool as `curl_main` + static libcurl | curl 8.24.0 | source |
| `tar` | bsdtar as `tar_main` + static libarchive | libarchive 3.8.11 | source |
| `ios_system` | command runner, built-in commands | ios_system main, commit `14db4f1` (2026-12-15) | source, with patches |
| `files`, `shell`, `text`, `awk` | BSD file, shell, text and awk commands | the same commit | source, with patches |
| `ssh`, `scp`, `sftp`, `ssh_keygen` | one OpenSSH client each (libssh and openbsd-compat linked in; scp and sftp link `ssh`) | OpenSSH 10.6p2 | source |
| `lua`, `luac` | Lua interpreter (with the Lua library) and compiler | Lua 5.4.9 | source |
| `vim`, `xxd` | Vim (`huge` features without interpreters, GUI or channels) and xxd | Vim 9.2.1523 | source |
| `dash`, `dashA` to `dashW` | the shell: every line runs in it (see The shell) | dash_iOS master, commit `9da628f` (2026-12-14), dash 0.5.12 | source, with patches |
| `network_ios` | `ping`, `ping6`, `nc`, `telnet`, `whois`, `dig`, `host`, `nslookup`, `ifconfig` | network_ios 0.2 | release binary |
| `bc_ios`, `jq`, `make`, `mandoc`, `unrar` | `bc`/`dc`, `jq`, bmake, `man` and its tools, `unrar` | as a-Shell ships them | release binary |
| `lg2` | libgit2's example client (`lg2 clone`, `lg2 status`, ...) | libgit2 1.1.0 | release binary |
| `perl` | Perl 5.34.0; its library is `DuskCode.app/Perl` | Perl 5.34.0 | release binary |

ios_system and dash are built from source because the 3.0.6 release (2023) lacks what the
current dash needs to pass its environment on, and because both needed fixes (see How the
source builds match ios_system). a-Shell itself ships ios_system's main branch. The
`network_ios` to `perl` frameworks are a-Shell's: the release binaries its
`xcfs/frameworks.json` names (commit `deb8ab8`), so they match what a-Shell runs. Their
imports resolve against our ios_system (the script checks every undefined symbol against the
exports of the frameworks it builds) and lg2's libssh2 calls resolve against
our libssh2, so the app has one copy of each library. a-Shell's frameworks and dash are
embedded but not linked (`project.yml`: `link: false`): ios_system `dlopen()`s a command's
framework and `dlclose()`s it after the command, and only a framework nobody links can be
unloaded. dash keeps its variables per thread (`__thread`), which pins its image in dyld: it
stays loaded, and the rest of its state is reset at the start of each run (see The shell).
Some releases have no simulator slice: the script copies the device slice and relabels it
for the simulator with `vtool` (arm64 only), which needs no rebuild because the instructions
are the same.

Besides the frameworks the build writes `Frameworks/share`, which the app bundles as
`DuskCode.app/share` (a folder resource in `project.yml`):

| Folder | Contents | Size |
|---|---|---|
| `share/vim` | Vim runtime trimmed to `autoload`, `colors`, `ftplugin`, `import`, `indent`, `pack`, `plugin`, `syntax` and the startup scripts (`defaults.vim`, `filetype.vim`, ...); no help files, no test or generator scripts, no executables | about 16 MB |
| `share/terminfo` | compiled entries for `xterm-256color`, `xterm`, `xterm-color`, `screen-256color`, `screen`, `tmux-256color`, `tmux`, `vt100`, `vt220`, `ansi`, `linux`, `dumb`, from ncurses 6.6 `misc/terminfo.src` | about 60 KB |

`IOSSystemShell` sets `VIM` and `VIMRUNTIME` to `share/vim`, `TERMINFO` to `share/terminfo`,
and `COLORTERM=truecolor` next to `TERM` when colours are on. The curses library itself is
iOS's `libncurses` (linked from the SDK; the SDK has no headers, so
`scripts/native/vim/include/curses.h` declares the termcap functions vim uses).

Every framework has a device slice (arm64) and a simulator slice (arm64, x86_64), the install
name `@rpath/<name>.framework/<name>` that `commandDictionary.plist` and the other frameworks
expect, and its own `PrivacyInfo.xcprivacy`. The Mac Catalyst slices of the release binaries are
dropped: the app does not build for Catalyst.

## Sources

| Component | Source archive | SHA-256 | Signature |
|---|---|---|---|
| OpenSSL 3.5.10 | `https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz` | `809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03` | PGP, OpenSSL key `B146647E45A7B33947AB226B2A2C87D161692D40` (listed in OpenSSL `doc/fingerprints.txt`) |
| libssh2 `62acd79952013163f79871eaa83271a135468b08` | `https://github.com/libssh2/libssh2/archive/62acd79952013163f79871eaa83271a135468b08.tar.gz` | `7c2848735a1ef479d1489c887c419595ae200f3a027fbc343d59a45fd3baab04` | none for a commit archive; the commit is SSH-signed on GitHub, the hash pins the content (see below) |
| curl 8.24.0 | `https://curl.se/download/curl-8.24.0.tar.xz` | `fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174` | PGP, Daniel Stenberg `27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2` |
| libarchive 3.8.11 | `https://github.com/libarchive/libarchive/releases/download/v3.8.11/libarchive-3.8.11.tar.xz` | `a3dc0872b1b39da34dc18ef1b944f0f11ffd37425d70ae04be679279f1cf43d2` | PGP, Martin Matuška `659C84C0E23EA1FA97E0B58CC040B508D63D2B36` |
| ios_system `14db4f1ad30a6ef80ef0131aaaea5b58b1e67bd4` | `https://codeload.github.com/holzschu/ios_system/tar.gz/<commit>` | `508d10f6c064d0ef9d801590a95f836dd31939c4f9292b2b69ddd3d918c123bc` | none upstream; the hash pins the content |
| dash_iOS `9da628f21ab26c32dd2f9cb795f467bcbe0cd048` | `https://codeload.github.com/holzschu/dash_iOS/tar.gz/<commit>` | `757cd617518198861591717c055f5a8bcf672fb84854a4ac266d756c15ad9a5f` | none upstream |
| automake 1.19 (dash's `compile`, `depcomp`, `install-sh`, `missing` only) | `https://ftp.gnu.org/gnu/automake/automake-1.19.tar.xz` | `e3e2c2e3abf37898138db5b6c1d1dc35c9160c5978be7947d2c741705251d445` | not checked; GNU signs it, but only four helper scripts of the build are used |
| OpenSSH 10.6p2 | `https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-10.6p2.tar.gz` | `9ae44872090cf2f06b3cf9ff147e7f16f309671340763ed2f99248398ae29d5b` | PGP, Damien Miller `7168B983815A5EEF59A4ADFD2A3F414E736060BA` |
| Lua 5.4.9 | `https://www.lua.org/ftp/lua-5.4.9.tar.gz` | `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6` (as listed on lua.org) | none upstream; the sources are identical to the `v5.4.9` tag of `github.com/lua/lua` |
| Vim 9.2.1523 (and xxd) | `https://github.com/vim/vim/archive/refs/tags/v9.2.1523.tar.gz` | `2a207975b99147ef7f0d40bf149cea582d10359b8caf9551dde3889760e048cf` | the tag object `08e0c193d1c9` is signed (GitHub reports it verified); the archive hash pins the content. Commit `70af076f9522`, 2026-12-14 |
| ncurses 6.6 (terminfo only) | `https://ftp.gnu.org/gnu/ncurses/ncurses-6.6.tar.gz` | `355b4cbbed880b0381a04c46617b7656e362585d52e9cf84a67e2009b749ff11` | PGP, Thomas E. Dickey `19882D92DDA4C400C22C0D56CC2AF4472167BE03` (also in the GNU keyring) |
| a-Shell frameworks (`network_ios` to `perl`) | the `url` of each entry of a-Shell's `xcfs/frameworks.json` at commit `deb8ab8` (`github.com/holzschu/ios_system/releases/download/Auxiliary/`, `.../network_ios/releases/download/v0.2/`, `.../bc/releases/download/v1.0/`, `.../libgit2/releases/download/ios_1.0/`, `github.com/fprimex/jq/releases/download/ios/`, `.../perl5/releases/download/iOS_1.0/`) | the `checksum` of that entry, pinned in `scripts/build-native.sh` | none upstream |
| a-Shell `deb8ab856bed3a4d26fc7461de40718b631582cb` (Perl library, manual pages) | `https://github.com/holzschu/a-shell.git`, by `scripts/build-ashell.sh` | the commit id: git checks every object it fetches against its id (`fetch.fsckObjects`) | none; `Packages/IOSSystem/AShell/bin` (pkg, ssh-copy-id, perl's tools) is copied from the same commit and committed |

The public keys are in `scripts/native/keys/`. The script verifies each signature in a
throw-away GnuPG home and accepts it only when the primary key fingerprint matches the pinned
one. Any hash or signature mismatch stops the build.

Lua 5.4.9 is the current release; 5.4.8, the version first planned, was superseded by it.
Vim's build date is the tag's commit time (`SOURCE_DATE_EPOCH`) and the compiler line it
prints names no build-machine path, so two builds of the same pins give the same `:version`.

GitHub generates the libssh2, Vim, ios_system and dash_iOS archives on request and does not promise that its bytes
stay the same. If they ever change, the hash no longer matches and the build stops; it never
builds unverified content. To recover, check the new archive's contents against the commit
(for example against a `git archive` of a verified clone) and update the pinned hash.

## Known vulnerabilities

Counts are as of 2026-12-15, from OSV (`api.osv.dev/v1/query`) and NVD (CVE API 2.0,
`cpeName` match); they grow as new CVEs are published.

| Component | Before (ios_system 3.0.6 release) | After |
|---|---|---|
| OpenSSL | 1.1.1w, end of life since 2023-09-11. NVD: 37 CVEs, 3 critical (CVE-2024-4741, CVE-2024-5535, CVE-2025-9230), 15 high. OSV: 13. | 3.5.10. OSV: 0. NVD: 5 matches, all old CVEs of other products whose configurations list OpenSSL as a platform (CVE-2009-1390, CVE-2009-3765/3766/3767, CVE-2019-0190); none is in OpenSSL. |
| libssh2 | 1.11.0. NVD: 10 (CVE-2023-48795 Terrapin, CVE-2025-15661, CVE-2026-7598, CVE-2026-55199, CVE-2026-58050, CVE-2026-58051, CVE-2026-66032..66035). OSV: 13. Also affected by CVE-2026-55200 (out-of-bounds write in `ssh2_transport_read()`): NVD lists only 1.11.1, but OSV's range starts at the 1.11.0 release commit `1c3f1b7`. | Commit `62acd79` (2026-12-14) of the main branch, 678 commits after the CVE-2026-55200 fix `97acf3d`. OSV commit query: 0. The latest release, 1.11.1, still has these CVEs, fixed only on the main branch, so a pinned commit is used until 1.11.2 is released. |
| curl | 8.1.2. NVD: 41, OSV: 61, including CVE-2023-38545 (SOCKS5 heap overflow) and CVE-2023-38546. | 8.24.0. OSV: 0, NVD: 0. |
| libarchive (inside `tar`) | 2.8.3 (2010). NVD: 47, 19 high (for example CVE-2016-1541, CVE-2019-18408, CVE-2021-31566, CVE-2024-48615, CVE-2025-5914). | 3.8.11. OSV: 0, NVD: 0. |
| ios_system, files, shell, text, awk | 3.0.6, ports of Apple's BSD commands. OSV: 0; no NVD product. | Commit `14db4f1` of the main branch, built from source with nine patches (see How the source builds match ios_system). Not yet queried by commit; no NVD product. |
| dash | a-Shell's Auxiliary build (2023). | dash_iOS `9da628f` (dash 0.5.12), built from source with six patches. Not yet queried. |
| OpenSSH | Not shipped. ios_system's `ssh_cmd` is OpenSSH 8.5 against the OpenSSL 1.1 API and does not load with OpenSSL 3. | 10.6p2, the current portable release. OSV (commit `d449e662`, tag `V_10_6_P2`): 0. NVD (`virtualMatchString` 10.6:p2): 2 matches, CVE-2016-0777 and CVE-2016-0778, whose configurations list only 5.x to 7.1; neither applies. |
| Lua | Not shipped (a-Shell's lua is not in ios_system 3.0.6). | 5.4.9, the current release. OSV (commit `312b9ef`, tag `v5.4.9`): 0. NVD: 10 matches, all for named older versions (5.1 to 5.4.3, for example CVE-2020-15888 in 5.4.0, CVE-2021-44647 in 5.4.3); none applies. |
| Vim, xxd | Not shipped. The ios_system/a-Shell fork is Vim 8.2.5172 (June 2022). OSV (commit `c19f1a34`, tag `v8.2.5172`): 137. | 9.2.1523, the latest tag. OSV (commit `70af076f`): 0. NVD: 14 matches, all for named older versions (5.0 to 9.1.0000, for example CVE-2023-3896 in 9.0.1367, CVE-2025-9389 in 9.1.0000); none applies. Vim takes many patches a week; security fixes land as new patch numbers, so update the pin regularly. |
| ncurses terminfo | Not shipped. | 6.6. Only the compiled terminal descriptions are bundled (data, read by iOS's own `libncurses`); NVD: 0. |

The libssh2 snapshot reports itself as `1.11.2_DEV` (`libssh2_version()`, the SSH banner),
a version that has no release. Scanners that match by version (NVD CPE, SBOM tools reading
the version string) cannot tell which fixes it contains: check it by commit, with an OSV
query for `62acd79952013163f79871eaa83271a135468b08` in `https://github.com/libssh2/libssh2`.

a-Shell's frameworks are old releases, taken as a-Shell ships them and not rebuilt:
libgit2 1.1.0 (`lg2`) predates the fixes for CVE-2023-22742 (no SSH host-key check with
libssh2), CVE-2024-24575 and CVE-2024-24577 (heap corruption in `git_index_add`); Perl
5.34.0 has CVE-2023-47038 (regex heap overflow) and CVE-2024-56406 (`tr` heap overflow);
jq is a 1.6 development snapshot, bmake 20200606, mandoc 1.14.5. They run only what the
user or the model gives them, inside the app sandbox. Rebuilding them from current sources
like the rest is the fix; until then, treat repositories `lg2` clones and Perl scripts as
untrusted input.

Residual: the ios_system command ports have no vulnerability feed of their own. They are
Apple open-source BSD utilities (file_cmds, shell_cmds, text_cmds, awk) built in 2024; an
advisory against those Apple projects would apply here too.

## How the source builds match ios_system

ios_system runs commands as threads inside the app, so a command must write to the
thread-local `thread_stdout`/`thread_stderr`, must not call `exit()`, and is entered through a
named function. The ios_system fork of curl does this with edits across the tree; here the same
effect comes from small, reviewable pieces in `scripts/native/`:

- `ios_stdio.h` is force-included into libcurl and libarchive: `stdin`, `stdout` and `stderr`
  become the thread-local streams.
- `ios_command.h` is force-included into the curl tool and bsdtar: it also routes `exit`,
  `getenv`, `signal`, `system`, `write`, `printf` and similar calls to their `ios_*`
  versions exported by ios_system.
- `patches/curl-8.24.0-tool-threadlocal.patch` makes the curl tool's mutable globals and
  function-local statics `__thread`, so two curl commands can run at once and each run
  starts from fresh state (ios_system starts every command on a new thread). The build fails
  when an object file of the tool still has writable data outside thread-local storage; the
  only exceptions are `tool_libinfo.c`'s tables of libcurl's protocols and features, which
  other tables point at and every run fills with the same values. The patch also counts
  those features into a local: the shared counter grew with every run, and a second
  `curl -V` in the same process read past the feature list and crashed.
- `patches/curl-8.24.0-no-default-config.patch` removes the curl tool's search for a default
  `.curlrc` (in `CURL_HOME`, `XDG_CONFIG_HOME` or `HOME`). `HOME` is the workspace, which
  every command and the Files app can write: a planted `.curlrc` with `insecure`, `cacert`,
  `proxy` or `write-out` would change every later curl run. `-K`/`--config` still reads a
  file named on the command line, and `-q` is still accepted.
- `patches/libarchive-3.8.11-ios-stdio.patch` makes libarchive use `fileno(stdout)` instead of
  the literal descriptors 0 and 1.

ios_system and dash are built from their pinned commits with these patches, each
explained at its top:

- `patches/ios_system-14db4f1-command-lookup.patch`: a bare command name never runs a file
  of the working directory (CWE-427), and a command listed in `commandDictionary.plist` is
  never looked up in `PATH`; only a name with a `/` is a file.
- `patches/dash-9da628f-command-lookup.patch`: the same in dash, which searched `PATH`
  before asking ios_system (`ios_executable()`), so `~/Documents/bin/ls` ran for `ls`.
- `patches/ios_system-14db4f1-sh-is-dash.patch`: every `sh` is dash, `sh -c` too
  (ios_system ran `sh -c` with its own smaller `sh_main`).
- `patches/ios_system-14db4f1-universal-binary.patch`: a path to a universal Mach-O binary
  (the simulator's `/bin/sh`) runs the command of its base name, as one to a thin binary did.
- `patches/ios_system-14db4f1-tr-status.patch`: `tr` exits through `exit()`; it ended with
  `pthread_exit()`, which ios_system reports as status 130 (cancelled).
- `patches/dash-9da628f-fresh-run.patch`: each run of dash starts without the aliases,
  functions, hashed commands and traps of the previous one (they are process globals, and
  dash stays loaded).
- `patches/ios_system-14db4f1-without-webassembly.patch`: no WebAssembly runtime and no
  launch of `.wasm` files (see Commands).
- `patches/dash-9da628f-private-descriptors.patch`: the shell's descriptors 3-9 are private
  descriptors of the shell's thread, not the app's (Descriptors, below).
- `patches/dash-9da628f-script-only-builtins.patch`: `ulimit` shows limits and sets none,
  and a `trap` stays the script's: it never installs a signal handler of the app.
- `patches/dash-9da628f-unstarted-command-streams.patch`: a command that never starts (not
  found) closes the streams its redirections opened; `missing 2>&1` twice in a line kept the
  output open and the line never ended.
- `patches/ios_system-14db4f1-pid-context.patch`: each pid remembers the session of the line
  that took it (`ios_pidContext`), so stopping one line cancels only its own commands, not
  those of a background job or a line started after it (see Lines side by side).
- `patches/ios_system-14db4f1-dash-slots.patch`: 24 dash scripts may run at once instead of
  6, and a script past them fails without an alert (see Lines side by side).
- `patches/ios_system-14db4f1-line-environment.patch`: each line keeps its own environment
  and folder. Every lookup used the last pid forked, which may be another line's; now a
  thread's variables are its own command's, and a command starts in, goes back to and takes a
  relative `chdir()` from its line's folder (see Lines side by side).
- `patches/ios_system-14db4f1-fts-nochdir.patch`: `rm`, `chmod` and `chown` walk a tree
  without changing directory, so a line beside them cannot make them remove or change
  entries of the same names in its folder.
- `patches/dash-9da628f-line-folder.patch`: dash starts in the folder its `PWD` names, without
  comparing it with the process' working directory, which another line may have moved; after
  a command it follows its line's folder (the session's), not the process'; and `cd` builds the new folder with `strtok_r`, since two lines changing folder at once mixed
  their paths in `strtok`'s one place for the whole process.

dash is configured without libedit (the app's terminal edits the line) and with
`ac_cv_func_strchrnul=no`: `strchrnul` is new in iOS 18.4, and the app runs on iOS 17.

Build choices that differ from the ios_system 3.0.6 binaries:

- curl verifies TLS against the iOS trust store (`USE_APPLE_SECTRUST`) instead of a CA bundle
  file at `/etc/ssl/cert.pem`, and does not load an OpenSSL config file.
- curl's `scp://` and `sftp://` keep working through libssh2. The fork's `SSH_HOME` and
  `CURL_HOME` patches are not carried over, and the app clears what ios_system's
  `initializeEnvironment()` sets for a-Shell's layout: `SSL_CERT_FILE` (which would make
  curl trust only `Documents/cacert.pem`, a file any command or the Files app can write),
  `SSL_CERT_DIR`, `CURL_CA_BUNDLE`, `CURL_HOME`, `XDG_CONFIG_HOME`, `SSH_HOME`,
  `CURLOPT_SSH_KNOWNHOSTS` and `PATH_LOCALE` (libc would parse locale data from
  `Documents`). They are not in the environment every request starts from (see Isolation
  between requests), so an `export` cannot carry one over either. curl then verifies against
  the iOS trust store, reads no config file it is not given, and reads `.ssh/known_hosts`
  from `HOME`, the app container. libssh2 does not read `SSH_HOME`
  at all. `--cacert` and `--capath` still work for a single command.
- libarchive is built without process spawning (`HAVE_FORK`, `HAVE_VFORK`,
  `HAVE_POSIX_SPAWNP` off; external filter programs cannot run in the sandbox), without
  `statfs`/`statvfs` (a disk space required-reason API used only for I/O size tuning), and
  without LZMA, Zstandard and LZ4 (the iOS SDK has no headers for them). zlib, bzip2, libxml2 and iconv come
  from the SDK.
- OpenSSL is built with `no-engine no-dso no-module no-autoload-config` and
  `--openssldir=/var/empty`: nothing is loaded from the file system at run time.
- bsdtar installs process-wide signal handlers (SIGINFO, SIGUSR1) and ignores SIGPIPE while
  it runs, as it did before.

## Commands

`App/Resources/commandDictionary.plist` decides which commands ios_system runs: a command
that is not listed there does not exist for the app, even when its code is in a framework.

| Framework | Commands |
|---|---|
| ios_system (built in) | `cd`, `true`, `type` |
| `dash` | `dash`, `sh` (every `sh` is dash, see The shell) |
| `files` | `base64`, `chflags`, `chmod`, `cksum`, `compress`, `cp`, `du`, `gunzip`, `gzip`, `link`, `ln`, `ls`, `mkdir`, `mv`, `readlink`, `rm`, `rmdir`, `stat`, `sum`, `touch`, `uncompress`, `unlink` |
| `shell` | `basename`, `date`, `dirname`, `echo`, `env`, `export`, `find`, `printenv`, `pwd`, `realpath`, `setenv`, `sleep`, `tee`, `uname`, `unsetenv`, `whoami`, `xargs` |
| `text` | `cat`, `diff`, `ed`, `egrep`, `fgrep`, `grep`, `head`, `md5`, `say`, `sed`, `sort`, `tail`, `tr`, `uniq`, `wc` |
| `files` (as in a-Shell) | `less`, `more` |
| `network_ios` | `dig`, `host`, `ifconfig`, `nc`, `nslookup`, `ping`, `ping6`, `telnet`, `whois` |
| `bc_ios`, `jq`, `lg2`, `make`, `unrar` | `bc`, `dc`, `jq`, `lg2`, `make`, `unrar` |
| `mandoc` | `man`, `mandoc`, `apropos`, `whatis`, `mandocdb` |
| `perl` | `perl`, `perl5` |
| scripts in `DuskCode.app/bin` | `pkg`, `ssh-copy-id`, `sshpass` (the app's own), `json_pp`, `shasum`, `prove`, `perldoc`, `corelist`, `piconv`, `ptar`, `ptargrep`, `zipdetails`, `encguess`, `splain` |
| `awk`, `curl_ios`, `tar` | `awk`, `curl`, `tar` |
| `ssh`, `scp`, `sftp`, `ssh_keygen` | `ssh`, `scp`, `sftp`, `ssh-keygen` |
| `lua`, `luac` | `lua`, `luac` |
| `vim`, `xxd` | `vim`, `vi`, `view`, `xxd` |

`sh` runs dash: `sh FILE args`, `sh -c TEXT`, `sh` in a pipeline and the `sh -c` that
`make`, `xargs` or `find -exec` start all get a real POSIX shell with positional parameters
(`patches/ios_system-14db4f1-sh-is-dash.patch`). The app used to point `sh` at a function
of its own that started dash through a nested `ios_system()` call; its cleanup closed the
caller's output, so the second `sh -c` of `xargs -n 1` wrote nowhere.

The app runs no WebAssembly: the `shell` framework is built without wasm3 and without the
JavaScriptCore `wasm` command, and ios_system does not run `.wasm` files or files with the
WebAssembly signature (`patches/ios_system-14db4f1-without-webassembly.patch`).

`ssh`, `scp` and `sftp` are listed with the library `MAIN`: their entry points are
`dusk_ssh_main`, `dusk_scp_main` and `dusk_sftp_main` in the app
(`App/Shell/SSH/SSHClients.swift`), which call the client in its framework. A run without a
terminal (a command of the model: its tty is `/dev/null`) gets `-o ConnectTimeout=15` unless
the command sets its own, and ssh `-T`, which `-t` overrides: it gives up on an unreachable
host after 15 s and requests no remote terminal. scp and sftp pass these options on to the
ssh they start. Everything else is the user's: the command line and `~/.ssh/config` decide
as in any OpenSSH. The patched clients default to `StrictHostKeyChecking accept-new`
(`readconf.c`): a host seen for the first time is recorded in `~/.ssh/known_hosts`, a host
whose key changed is refused; `-o StrictHostKeyChecking=no` or a config line changes it.

Passwords and passphrases. iOS has no `/dev/tty` and the app no ssh-askpass, so the patched
`read_passphrase()` (`patches/openssh-*-ios.patch`), which every password, key passphrase,
keyboard-interactive answer and yes/no of ssh, scp, sftp and ssh-keygen goes through, answers
in this order:

1. `SSHPASS` from the command's environment: the answer to a password or passphrase, and
   "yes" to ssh's own yes/no. `sshpass -p PASSWORD cmd`, `sshpass -e`, `sshpass -f FILE`
   (`scripts/ashell/bin/sshpass`, installed into `DuskCode.app/bin`) or `SSHPASS=... cmd`
   set it. This is how the model passes a password the user gave it in the chat.
2. A line from the session's tty (`ios_opentty()`): the terminal's keyboard for a line the
   user typed, with no echo for a password. scp and sftp read it there too, though their ssh
   has the protocol pipe as its stdin.
3. Nothing to read (the model's commands, whose tty is `/dev/null`): the run ends with "no
   answer: nothing to read it from. Set SSHPASS or use sshpass -p PASSWORD", never with an
   empty password and never waiting until the time limit.

A Release build strips the executable's exports; `STRIPFLAGS` keeps the ones ios_system and
OpenSSH look up (`scripts/native/app-exports.txt`; check an archive with `nm -gU`).

Commands the app no longer lists:

| Command | Why |
|---|---|
| `open`, `openurl`, `pbcopy`, `pbpaste` | They launch other apps or URLs, or read and write the system pasteboard: they leave the app sandbox. |
| `df` | Prints free and total disk space (`statfs`), a required-reason API whose reasons all forbid sending the data off-device; command output goes to the model endpoint. ios_system also keeps it for side-loading (`extraCommandsDictionary.plist`). |
| `uptime` | Prints how long the device has been up, from the boot time (`sysctl` `kern.boottime`): the data the SystemBootTime category protects, whose reasons forbid sending it off-device. |
| `alias`, `unalias` | ios_system keeps aliases in one table for the whole process, not per session, so `alias curl='curl -k'` would change every later curl run. |
| `chown`, `id` | ios_system keeps them for side-loading only (`ios_system.m`: "chgrp, chown, df, id, w"; `extraCommandsDictionary.plist`). |

## The shell

Every line, typed at the terminal or sent by the model, runs as `dash -c LINE` through
ios_system (`IOSSystemShell.runLine`), as a-Shell's dash: pipes, `$(...)`, `$((...))`,
`if`/`for`/`case`, functions, `sh script.sh a b` with `$1`, exit statuses. The app no longer
parses or rewrites a line. Around the line it adds only:

- `trap 'printf %s "$PWD" > RECORD' EXIT`: where the line ended. ios_system gives every
  "process" its own working directory and puts the previous one back when it ends, so a
  `cd` would not outlive dash; the app reads the record and starts the next line there.

`HOME` is the app container (`NSHomeDirectory()`), as in a-Shell: `~/Documents` is the
Files folder, `~/Library` is hidden. `TMPDIR` is the container's `tmp`. The model and the
terminal start in `~/Documents/workspace`. SSH keys, `known_hosts` and `.vimrc` therefore
live in `~/.ssh` and `~/.vimrc`, not in the workspace. Earlier versions had `HOME` in
`Documents/workspace`: at the first launch after the update, `SSHHomeMigration` moves what
`Documents/workspace/.ssh` holds into `~/.ssh`, once (a later file there is the workspace's,
not a key of the user's). It replaces nothing `~/.ssh` already has, leaves what it does not
move where it was, and sets 0700 on folders and 0600 on files.

`PATH` is, in this order: `DuskCode.app/bin`, `~/Library/bin`, `~/Documents/bin`. It never
holds `.`, the working directory or a relative entry. `DuskCode.app/bin` has a-Shell's
scripts and an empty file per command of `commandDictionary.plist`, so dash finds the
listed commands first. `PERL5LIB` is `DuskCode.app/Perl` then `~/Documents/perl5/lib/perl5`;
`MANPATH` is `DuskCode.app/man` then `~/Library/man`.

a-Shell's dash reads `/etc/profile` and `~/Documents/.profile` when it is a login shell,
which it is unless `_DASH_LOGIN_SHELL` is set. The app sets it, unlike a-Shell: every line
starts a new dash, and a profile would run before each of the model's commands and carry
whatever was written to it into all later ones. `. ~/Documents/.profile` runs it on request.

Command lookup (CWE-427): a command of the app (a dash builtin, or a name in
`commandDictionary.plist`) always wins over a file of the same name in `PATH`, so a file
planted in `~/Documents/bin` or `~/Library/bin` never stands in for `ls`; a command that is
not the app's, such as one `pkg` installed there, runs by name. A file in the working
directory runs only by a path with a `/` (`./tool`), never by its bare name. Both lookups,
dash's and ios_system's, are patched (see How the source builds match ios_system);
`IOSSystemShellTests` checks them.

dash passes its variables to the commands it runs (`ios_execve()` with `listvars()`):
`export X=1; printenv X` prints 1, and `X=1 cmd` sets `X` for `cmd` alone.

dash stays loaded between lines (see Frameworks). Its variables are per thread, and every
run starts without the previous run's aliases, functions, hashed commands and traps
(`patches/dash-9da628f-fresh-run.patch`; `aliasesAndFunctionsEndWithTheirLine`).

`make` is bmake with a-Shell's system makefiles in `DuskCode.app/share/mk` (`MAKESYSPATH`);
without them it stops with "no system rules (sys.mk)".

`pkg` records a package in `~/Documents/.pkg`, and the package's own script puts its
commands in `~/Documents/bin` or `~/Library/bin`. Most of a-Shell's packages are WebAssembly
and do not run here; shell and Perl packages do (`checkbashisms`, `pkgInstallsAScriptPackage`).

Descriptors: a-Shell's release dash saved a standard descriptor before each redirection and
never closed the copy, so every `>` leaked one descriptor of the app. dash_iOS closes them,
and the app no longer closes anything after a line (`redirectionsLeakNoDescriptors`).
Commands are threads of the app and share its descriptor table, so a real `dup2()` or
`close()` on 3-9 reached the app's own descriptors (SQLite, logs, sockets): `exec 5>&-`
closed one for good. The shell's 3-9 are virtual instead: each names a private close-on-exec
descriptor (10 or more) that only the shell's redirections use, closed with the shell's
thread, also when it is cancelled. `cmd 3>&1 1>&2 2>&3`, `exec 4>file` and `exec 6<file`
work as usual; a command cannot write to 3-9 by number (`DashContainmentTests`).

Stop and the time limit: `ios_kill()` reaches only a command ios_system started for the
app, not those dash starts. `IOSSystemShell.stopLine()` cancels the thread of the line's
dash and of every "process" started after it, as `ios_kill()` cancels a root command. dash
is made for it: it checks for cancellation before each command, so a loop of builtins ends
too, and its cleanup waits for the command it started. What cannot be stopped taints the
shell (Isolation, below). The watchdog stays armed until the line's streams are closed: a
cancelled thread can still hold a stream's lock, and a close that never returns then taints
the shell and answers the request instead of hanging it.

Output: a command's output is never cut short. The shell keeps the first and last 512 KiB
of each stream (`OutputWindow`), the terminal shows it, and the model gets the head and
the tail of the merged output within its limit, with "[… N characters omitted …]" between.
A command line may be up to 256 KiB (`Limits.command`).

### What checks the model's commands

`CommandGate` decides, by the chat's mode (`CommandPolicy`), whether the model's command
runs, waits for the user or is refused (a run nobody watches outside Full access). No path
is refused for its name. `InteractiveCommand` refuses a full-screen program (vim, less,
top...), which would wait for a screen until the time limit, and names the form that works.
Every command can read and write every file of the app container, its database included.

### App Review 2.5.2

`sideLoading` is off, so ios_system merges no `extraCommandsDictionary.plist`, and
`commandDictionary.plist` lists only frameworks in the signed bundle. Native code cannot be
added: iOS loads no library that is not signed with the app. What the user or the model
puts in `~/Documents/bin`, `~/Library/bin` or `~/Documents/.pkg` is interpreted (dash, Perl,
Python, Lua scripts), as in a-Shell, which is on the App Store with the same `pkg`. Nothing
downloads or runs code on its own; `pkg` runs only when a user or the model types it.

## Programs that expect a process of their own

The OpenSSH clients, `luac` and `vim` keep their state in globals and call `exit()`, `fork()`
and `signal()` like any Unix program. They run through `scripts/native/ios_program.c` and
the force-included `ios_program.h`:

- Fresh data for every run: the entry point copies the framework's `__data`, `__bss` and
  `__common` back from a snapshot taken before the first run, and allows one run of a
  framework at a time (a second fails at once with a message). The build fails when such a
  framework has static initializers. Memory a run leaks stays allocated.
- `exit()`, `_exit()` and `abort()` end the run, never the thread or the app.
- No child processes: `fork`, `vfork`, `daemon`, the `exec` family, `posix_spawn`, `system`
  and `popen` fail with `ENOSYS`. ProxyCommand, LocalCommand, `Match exec`,
  KnownHostsCommand, ssh-askpass, `scp` local copies, `sftp !cmd`, `scp -S`/`sftp -S`/`-D`,
  and vim's `:!`, `system()`, filters and `:make` all fail closed.
- scp and sftp carry their protocol over an in-process ssh (`dusk_spawn`,
  `scripts/native/openssh/spawn_ssh.c`); only `ssh` can be started that way.
- No process-wide signal handlers or signals: `signal()`/`sigaction()` install nothing,
  `kill()`/`raise()` reach only in-process children; `setitimer()` is unavailable (vim's
  timers are off; vim's own `setitimer()` succeeds without arming anything, so its regexp
  timeout never fires and Ctrl-C stops a slow pattern instead).
- `closefrom()` does nothing; `fclose()` on the run's standard streams only flushes them.
- The OpenSSH clients are built with `DUSK_TRACK_FDS`: the descriptors a run makes with
  `dup`, `socket`, `socketpair`, `pipe` and `accept` and has not closed are closed when it
  ends, if they still refer to the same file (device and inode). ssh's `fatal()` (a failed
  subsystem or tty request, a broken connection) ends the run without closing its connection
  or its copies of the command's pipes; scp, sftp or the shell reading those pipes waited
  until the time limit, and the shell was tainted (`scpAndSftpEndWhenTheServerHasNoSFTP`).
- `getpwuid()` reports `HOME` (the app container) as the home directory: keys, `known_hosts`
  and `config` are in `HOME/.ssh`, vim reads `HOME/.vimrc`.
- OpenSSH reads no system configuration (`--sysconfdir=/var/empty/ssh`) and is built
  without PAM, Kerberos, PKCS#11, security keys and `ldns`. `log.c` and `misc.c` use the
  run's streams instead of descriptors 0 to 2 (`patches/openssh-10.6p2-ios.patch`). The
  private `___progname` symbol, a past App Store rejection, is not referenced.
- vim (`scripts/native/vim/vim_ios.h`, `patches/vim-9.2.1523-ios.patch`) maps descriptors
  0 to 2 to the command's streams for `read`, `isatty`, `ioctl`, `tcgetattr`/`tcsetattr`
  and `fstat`, never closes or `dup`s the app's descriptors, and skips `task_policy_set`.
  `isatty()` is ios_system's `ios_isatty()` (a stream is a terminal when it is the
  session's own, not a pipe or a redirection), so vim started at the terminal no longer
  warns "Output is not to a terminal" and waits; `ttyname()` answers `/dev/tty` for it.
  It is configured without Perl, Python, Ruby, Lua, Tcl, MzScheme, GUI, X11, channels,
  the terminal window, NLS, sound, libsodium, cscope, `dlopen` and `pkg-config` probing. `:version` and the
  intro say the build is modified, as section II.3 of the Vim license asks; every change is
  bundled as `App/Resources/Licenses/license-vim-changes.txt` (section II.2.c), which the
  build rewrites whenever the patch, the headers or `build_vim` change.
- xxd keeps its state in thread-local variables (the patch makes them `__thread`) and is
  built with `DUSK_THREAD_DATA`: no snapshot, no lock, so `xxd f | xxd -r` runs two at once.
  Duskcode uses xxd under its MIT option, not GPL-2.0.

Lua does not go through `ios_program.c`: each run creates its own `lua_State`, so any
number of runs can overlap (`scripts/native/lua`). `os.execute()` reports that there is no
shell, `io.popen()` fails, `require` loads no C modules (`dlopen` is off) and `os.tmpname()`
creates files in `TMPDIR`. `ios_kill()` reaches a run through the SIGINT handler that
ios_system calls, which sets an "interrupted!" hook on every running state. Thread
cancellation is disabled during a run except for a moment every million VM instructions:
a cancel inside `NSLog` or a stdio write leaves their locks taken and aborts the app
(`_os_unfair_lock_corruption_abort` was reproduced).

ios_system keeps the current session in a thread-local variable, so `IOSSystemShell` calls
`ios_kill()` on the thread that entered the session (`SessionThread`); a command that runs
too long is stopped (`luaStopsAtTheTimeout`). Interactive vim runs full-screen in the
SwiftTerm terminal, which gives it the keyboard as its tty and the window size.

## Lines side by side

A line typed at the terminal runs on the shell's queue in the app's session. Any other line
runs on a thread of its own in an ios_system session of its own (`ShellLine`): the model's
foreground command, whose request waits on the queue until it ends or the user sends it to
the background, and background jobs, which start beside the queue. ios_system keeps the
session in a thread-local that the line's commands inherit, so each line has its own streams,
and Stop cancels the commands that took their pid in the line's session (the pid-context
patch).

- Each line has its own environment. ios_system keeps one per command, copied from the
  command that started it; the line-environment patch makes every lookup use the calling
  thread's command instead of the last one forked; a thread a command starts for itself
  (scp's ssh, `dusk_spawn` in ios_program.c) shares that command's
  (`ios_shareCommandEnvironment`), and any other thread (the app's) has the process
  environment. A thread that a prebuilt framework starts for itself (Python's `threading`)
  has the process environment too: Python copies its line's environment when it starts. The app adds a line's own variables (`PWD`, colours,
  terminal size: `LineVariables`) to its dash alone. An `export`, `VAR=x cmd` or `setenv` in
  one line never reaches another, and the baseline restored around foreground requests is
  the process environment, which no line reads after it started.
- Each line has its own folder: its session's (`ios_getLogicalPWD`), which `cd`, `chdir()`
  and the app set. `pwd`, `$PWD`, relative `cd` and the folder a line ends in are the line's.
- The working directory under them is the process', as between a-Shell's windows: there is
  no public per-thread working directory (`__pthread_fchdir` is private, and the threads a
  command starts would not inherit it). Every command starts in its line's folder and goes
  back to its parent's when it ends, and after a foreground request the process goes back to
  the folder of the newest background line still running. A relative path that a command
  opens while a line in another folder starts a command or changes folder can still resolve
  in that folder; lines in the same folder (the workspace root, usually) never meet. `rm`,
  `chmod` and `chown` do not change directory as they walk (fts-nochdir patch); a command
  that changes directory to delete by relative name (Perl's `rmtree`) should not run beside
  a line in another folder.
- At most 24 dash scripts run at once (dash and dashA to dashW, the dash-slots patch): the
  8 jobs of a chat, the model's line and the typed line fit even when each runs a nested
  `sh -c`. One more waits a second for a free copy, then fails with "Too many instances of
  this command are already running" on its stderr, with no alert.
- An interrupt for Python reaches every running Python command (`python3_ios_interrupt`), so
  stopping one line raises KeyboardInterrupt in a Python command of another. The check for a
  Python command left running after its line runs only while no other line runs.

## Isolation between requests

ios_system runs every command as a thread of the app, so whatever a command changes in the
process, the next command sees. The model writes the commands and may be prompt-injected,
so `IOSSystemShell` (with `ProcessBaseline`) starts and ends each request in the same state:

| State | Per request? | How |
|---|---|---|
| Environment | yes | Each line's is its own (Lines side by side) and ends with it: `export`, `setenv` and `env VAR=value cmd` work until the request ends. The process environment every line starts from is captured once after setup (with the overrides above removed) and restored before and after every request, for a command that writes it directly (the app reads it too: `NSTemporaryDirectory()` follows `TMPDIR`): added variables are unset, changed or removed ones reset. |
| `PATH` | yes | Restored with the environment; its value and order are in The shell. A planted file of a listed command's name is run (known issue, The shell). |
| Aliases | n/a | `alias` and `unalias` are not listed (see Commands). |
| `umask` | yes | Restored with the environment (dash's `umask` builtin sets it). |
| C locale (`setlocale`) | yes | Restored with the environment (curl and the BSD commands call `setlocale(LC_ALL, "")`). |
| Working directory | yes | Each line's folder is its own (its session's); the process' working directory is set before every command and reset after the request to the workspace, or to the folder of a background line still running (Lines side by side). |
| ios_system session | no | One for typed lines, and a pool lent to the other lines, one each while it runs (Lines side by side). A session holds the working directory (set before every command), the `cd -` history, window size, streams and thread ids; no command can turn them into a setting. Sessions are never closed: `ios_closeSession()` drops a session without freeing it. |
| Command dictionary | n/a | Read once from the app bundle, immutable; `sideLoading` is off, so `extraCommandsDictionary.plist` is never merged. Only the app can call `replaceCommand`/`addCommandList`. |
| Signal handlers | no | Commands from the bundled frameworks install handlers (bsdtar `SIGINFO` and `SIGUSR1`, others through `signal`/`sigaction`); ios_system sets `SIGSEGV`, `SIGBUS` and `SIGPIPE` again for every command. The handlers are code in the app's own frameworks and iOS sends the app no terminal signals; restoring them could race with a command of the previous request that is still being stopped. |
| Resource limits | no | No listed command calls `setrlimit`; ios_system itself raises `RLIMIT_NOFILE` when descriptors run low. |
| Open descriptors | no | A command that is stopped before it closes a file leaks the descriptor until the app exits. It gives no access a command does not already have: every command can open any file of the app container. |
| Files | no | The workspace, `Documents`, `Library` and `tmp` persist by design. `~/Documents/.profile` is not read (The shell). Of the files that change behaviour, curl's `.curlrc` is no longer read (see above); `HOME/.ssh/known_hosts` still decides which SSH host keys `scp://`/`sftp://` and the OpenSSH clients accept, and a command can add a key there. `HOME/.ssh/config` and `HOME/.vimrc` are read by every later `ssh`/`scp`/`sftp` and `vim` run; whatever in them would start a program fails closed, and host-key checking is pinned on the command line (Commands, above), but a planted `config` can still change hosts, users and keys. Vim reads modelines (`modelineexpr` stays off). |

All of this assumes the request's commands have ended. A thread cannot be killed, so a
command that outlives its request would change the process under later ones. The shell
therefore taints itself (`ShellTaint`, `App/Shell/Containment/`) when part of a request could
not be stopped: a Python command abandoned after its interrupt (below), or output pipes still
open 2 s after Stop or the time limit (a descriptor copied with `os.dup(1)`, a thread that kept
running; the readers give up, the result ends with "[Output abandoned…]", and the descriptor
stays leaked). From then on `IOSSystemShell` refuses every request, from the model and the
terminal alike, until the app restarts: the output is a red line that says so (plain text for
the model), the chat column shows a notice (`IncidentBanner`), and the log has the cause.
The output pipes' write ends are `F_SETNOSIGPIPE`, so a late write fails with `EPIPE`.

Within one request nothing is isolated: a line that changes `PATH` changes where its later
commands come from, and
`unsetenv PATH` followed by any command makes ios_system raise an Objective-C exception
that ends the app (it reads `getenv("PATH")` without a nil check).

## Privacy manifests

Apple requires a privacy manifest in the bundle of every executable or dynamic library that
uses a required-reason API. The script writes one per framework, and fails when a binary
uses an API of a category its manifest does not declare, or when it cannot scan a binary
(`check_privacy`). The scan reads the binary's undefined symbols (C functions such as `stat`
and `statfs`, Foundation constants such as `NSFileModificationDate`,
`NSURLVolumeAvailableCapacityKey`, `NSFileSystemFreeSize`, the `NSUserDefaults` class) and
its strings (selectors such as `systemUptime`, `fileModificationDate`,
`attributesOfItemAtPath:error:`, `activeInputModes`).

The agent's command output is sent to the user's model endpoint, so a reason is declared only
when it allows that: DDA9.1 (file timestamps for display only) is not declared, and the
commands that print disk space or boot time are removed (see Commands).

| Framework | Category: reasons |
|---|---|
| `ios_system` | UserDefaults: CA92.1; FileTimestamp: C617.1 |
| `files`, `shell`, `text` | FileTimestamp: C617.1; DiskSpace: 85F4.1 (see below) |
| `awk`, `libssh2` | none |
| `openssl`, `curl_ios`, `tar` | FileTimestamp: C617.1 |
| `ssh`, `scp`, `sftp`, `ssh_keygen`, `vim` | FileTimestamp: C617.1 |
| `lua`, `luac`, `xxd` | none |
| `dash`..`dashW`, `network_ios`, `bc_ios`, `jq`, `make`, `mandoc` | FileTimestamp: C617.1 |
| `lg2`, `perl` | FileTimestamp: C617.1; SystemBootTime: 35F9.1 |
| `unrar` | FileTimestamp: C617.1; DiskSpace: 85F4.1 |

C617.1 covers timestamps, sizes and other metadata of files in the app container, which is
where the workspace is. A command can also list readable system paths such as `/usr/lib`,
which C617.1 does not cover.

DiskSpace stays declared because the `files`, `shell` and `text` binaries import
`statfs`, `fstatfs` and `getattrlist`, which Apple lists under DiskSpace. With `df` gone, no
listed command reads disk space: `cp`, `mv`, `rm`, `du`, `find`, `wc` and `tail` read the
file system type, mount point, flags or I/O block size, and `du` and `gzip` read a link
count and Finder info through `getattrlist`. None of Apple's DiskSpace reasons describes
that use; 85F4.1 is kept from the original release, and nothing the app sends off-device
contains disk space. Building these frameworks without those calls, as for libarchive,
or asking Apple for a reason would remove the mismatch.

None of them tracks the user or collects data, so `NSPrivacyTracking` is false and the
tracking-domain and collected-data lists are empty.

## Signing

OpenSSL is on Apple's list of commonly used third-party SDKs. For an app that uses a listed
SDK as a binary dependency, App Store Connect requires the SDK's privacy manifest and a
signature on it. curl, libssh2, libarchive, OpenSSH, Lua, Vim and ios_system are not on
the list.

The xcframeworks this script produces are unsigned. To sign them with your own identity,
which is what Apple expects when you build an SDK yourself:

```sh
DUSK_NATIVE_SIGN="Apple Distribution: <Team name> (<TEAM ID>)" scripts/build-native.sh --force
```

This runs `codesign --timestamp --sign` on each xcframework. Xcode re-signs the embedded
frameworks with the app's identity when it builds the app, as it does with any embedded
framework.

## Updating a component

1. Change the version, URL and SHA-256 at the top of `scripts/build-native.sh`. Take the hash
   from a download whose signature you checked, never from the same page as the file.
2. If the signing key changed, add the new public key to `scripts/native/keys/` and check its
   fingerprint against a second source.
3. Refresh the patches if they no longer apply, run `scripts/build-native.sh --force`, then
   update the tables above.
4. Update the version in `App/About/OpenSourceComponent.swift` and, if the license text
   changed, its file in `App/Resources/Licenses/`. A Vim update rewrites
   `license-vim-changes.txt`: commit it with the new pin. For Vim also update
   `VIM_SOURCE_DATE_EPOCH` to the tag's commit time.

## Python

`scripts/build-python.sh` puts Python 3 into `Packages/IOSSystem/Python/<sdk>/` (git-ignored),
and the `Install Python` build phase of the app (`scripts/python/install-python.sh`, declared in
`project.yml`) copies it into the app: the standard library as `python/lib/python3.14/` and
every framework into `Frameworks/`, signed with the app's identity. SwiftPM is not involved: it
cannot embed one framework per extension module. The script needs `build-native.sh` to have run
(the shim links ios_system) and a Python 3.14 on the Mac to precompile the standard library.

| Component | Source archive | SHA-256 | Signature |
|---|---|---|---|
| Python 3.14.11, BeeWare Python-Apple-support `3.14-b15` | `https://github.com/beeware/Python-Apple-support/releases/download/3.14-b15/Python-3.14-iOS-support.b15.tar.gz` | `543c275cf92687e6a89d11e30ffe864ce2cddfd66329103d692dc7aec2fb1a47` | none upstream; the hash matches the digest GitHub lists for the release asset |

The package is CPython's official iOS build (PEP 730) with bzip2 1.0.8, mpdecimal 4.0.0,
XZ 5.6.4, Zstandard 1.5.7 and OpenSSL 3.5.10 linked into the extension modules. a-Shell's
Python is not used: it patches CPython itself and its builds exist only as expiring CI
artifacts, which cannot be pinned.

| Framework | Contents |
|---|---|
| `Python` | libpython 3.14.11 |
| `python3_ios` | the shim `scripts/python/python3_ios.c`: `python3_main` (the command), `python3_ios_interrupt`, `python3_ios_abandoned` (how many commands were abandoned), `python3_ios_abandoned_alive` (how many of them still run) and `python3_ios_running` (how many are still waited for) |
| `pythonA` … `pythonE` | empty libraries that re-export `python3_ios`: ios_system runs the second Python command that is running at the same time from `pythonA.framework`, the third from `pythonB`, and so on (a-Shell's layout, `numPythonInterpreters`) |
| one per extension module (`_ssl`, `_json`, `zlib`, …, 50 in all) | the module's binary, as App Store review requires; its `.fwork` file in `lib-dynload` points at it, as CPython's `AppleFrameworkLoader` expects |

Not shipped: the standard library's tests (37 MB), `idlelib`, `tkinter`, `turtle`,
`ensurepip` (see pip below), the test extension modules, and the modules that would reach
past a command: `_ctypes` with the `ctypes` package (calls any C function of the app process,
the Keychain API included), `resource` (`setrlimit` would leave the app without file
descriptors), `_remote_debugging` (reads the memory of a process), and `_interpreters`,
`_interpchannels` and `_interpqueues` with `concurrent.interpreters` and
`concurrent.futures.interpreter` (PEP 734: `_interpreters.run_string()` runs code in any
interpreter of the process, the main one and other commands' included, and
`create('legacy')` makes interpreters that may keep daemon threads and load any extension
module). `build-python.sh` fails when any of them is left in the tree. The shim also installs
an audit hook (`PySys_AddAuditHook`, before initialisation, so it covers every interpreter)
that refuses an `import` of these modules whatever file would provide them (an import by its
full name, so a package's own `pkg.resource` still imports; an extension module by the last
part of its name, which its init function carries), loading an extension module whose file is
not in the bundle's `Frameworks/` (the `import` event of `_imp.create_dynamic()`),
`ctypes.dlopen`, `sys.remote_exec`, `sys._current_frames()` and `sys._current_exceptions()`
(they return the frames of every interpreter of the process: one command could read and change
another's variables, and touching a frame of another interpreter crashes the app), and
`os.kill()`, `os.killpg()` and `signal.pthread_kill()` (the app is the only process: any target
is the app, its process group or one of its threads); and it initialises Python with
`remote_debug = 0`. `build-python.sh` also checks that none of the dropped modules is built
into `Python.framework` (`nm`, no `PyInit_<name>`). The hook is defence in depth, not a
boundary (see below).

Standard modules this build lacks (`pwd`, `grp`, `readline`, `_multiprocessing`, the Windows
modules and the dropped ones) are listed at build time in `_duskcode_absent.py`
(`sys.stdlib_module_names` minus every file, package, extension module and built-in module the
tree has). Before the runner puts anything else on `sys.path` it sets `sys.modules[name] =
None` for each, so they import as missing: `pathlib`, `tarfile`, `shutil` and `code` import
some of them optionally, and a `pwd.py` in the user site or the working folder would otherwise
run in their place.

The standard library is compiled to unchecked-hash `.pyc` files at build time: the bundle is
read-only and signed, so nothing is cached at run time (`sys.dont_write_bytecode` is true) and
no writable bytecode cache can change what a later import runs. The compiler is the Mac's
Python 3.14 (`python3.14` on `PATH`; the build checks the minor version, and every 3.14.x
writes the same bytecode magic number). The current build used Homebrew's Python 3.14.6; its
full version is part of the build stamp, so another host Python rebuilds the tree.

`python3` and `python` are listed in `commandDictionary.plist`.

### How a command runs

ios_system runs commands as threads of the app, and CPython can be initialised once per
process. The shim therefore:

- initialises the main interpreter on first use with a configuration that ignores the
  environment (`PYTHONHOME`, `PYTHONPATH`, …): the standard library always comes from the
  bundle. It installs no signal handlers: ios_kill() calls a process-wide SIGINT handler from
  another thread. After initialisation the shim runs nothing in the main interpreter, and no
  shipped module can name it or another command's interpreter (`_interpreters` is gone and
  refused, above): user code runs only in its own command's sub-interpreter;
- runs every command in a new sub-interpreter with its own GIL (PEP 684; no fork, no exec, no
  daemon threads, only extension modules that support sub-interpreters) and ends it with the
  command: modules, `sys.path`, `sys.argv`, `__main__` and monkey-patches of one command never
  reach the next, and the two ends of `python3 … | python3 …` run side by side;
- gives Python the command's streams: `thread_stdin`, `thread_stdout` and `thread_stderr` are
  duplicated, and `_duskcode_runner.py` (installed into the standard library) makes
  `sys.stdin`, `sys.stdout` and `sys.stderr` from the copies. CPython itself would use the
  process descriptors 0, 1 and 2;
- gives Python the command's environment: ios_system keeps `VAR=x cmd`, `env` and `export`
  per command, apart from the process environment, so `os.environ` is filled from
  `environmentVariables(ios_currentPid())` without calling `putenv`;
- parses CPython's command line in the runner (`-c`, `-m`, a file, `-` or stdin, `-E`, `-I`,
  `-P`, `-s`, `-u`, `-W`, `-X`, `-x`, `-i`, `-V`, `-h`; interpreter-wide flags such as `-O` and
  `-B` are accepted without effect) and applies `PYTHONPATH`, `PYTHONSAFEPATH`,
  `PYTHONUNBUFFERED`, `PYTHONWARNINGS`, `PYTHONIOENCODING`, `PYTHONNOUSERSITE` and
  `PYTHONUSERBASE` unless `-E` or `-I` is given. `sys.path[0]` is the script's folder, or the
  working directory for `-c` and `-m`, as in CPython; `-P`, `-I` and `PYTHONSAFEPATH` leave it
  out. Isolated mode is not the default: scripts that import their sibling modules would break;
- turns `SystemExit` into the command's status (`None` 0, an int its low byte, anything else
  printed and 1), prints an uncaught exception through `sys.excepthook` without the runner's
  frames and returns 1, and returns 130 for KeyboardInterrupt. `os._exit()` and `os.abort()`
  raise `SystemExit` instead of ending the app;
- runs Python on its own thread (16 MB stack) with cancellation disabled. ios_kill() stops a
  command with `pthread_cancel()`, which would unwind C frames that hold the interpreter's
  locks; Python commands ignore it, and `IOSSystemShell` calls `python3_ios_interrupt()` with
  every ios_kill(), which raises KeyboardInterrupt in each running command. Python checks it
  between bytecodes, so the runner makes `time.sleep()` sleep in slices of 50 ms and reads
  stdin through `select.poll` in slices of 50 ms (`input()`, `sys.stdin.read*()` and the
  interactive prompt end on Ctrl-C). A command that does not end within 3 seconds of the first
  interrupt (blocked in a system call such as a socket read, on a lock such as
  `threading.Event().wait()` or `Thread.join()`, in C code that keeps its GIL, or catching
  KeyboardInterrupt) is abandoned: its descriptors are pointed at `/dev/null`, so the pipes it
  holds close, the command returns 130, and its thread and sub-interpreter finish in the
  background, or never. The 3 seconds start once the command runs: an interrupt while Python
  is still starting keeps the command from running at all. When the line is over the shell
  waits the 2 s grace for every command abandoned in it; one whose thread still runs then
  (`python3_ios_abandoned_alive()`) makes it refuse every later command until the app restarts
  (Isolation between requests, above). The interactive prompt ends that way after Ctrl-C:
  KeyboardInterrupt brings it back to `>>>`, then the shim abandons it, its stdin becomes
  `/dev/null`, and it ends within the grace, so the shell stays usable. Should a line end
  with a Python command still waited for (`python3_ios_running()`; ios_system waits for every
  stage of a pipeline, the middle one included, so this is a guard, not a known path), the
  shell interrupts it and gives it the same 3 seconds and grace;
- closes the command's stdin when it is a pipe or a redirected file. ios_system leaves that to
  commands named `python*`, and an open pipe would block the command writing into it.

The first command in a process takes about 0.3 s (initialisation), later ones about 20 ms on
the simulator.

### What Python can reach

Python runs with the app's rights inside its sandbox, like every command, but unlike the fixed
BSD commands it runs any code the model writes. It can read and write every file of the app
container, the app's database and settings included, as `cat` and `cp` already can. Its
network access goes through its own sockets and `ssl`, not through the app's pinned web client:
the same accepted boundary as `curl` and `ssh`. `ssl` is Python's copy of OpenSSL 3.5.10 and
does not use the iOS trust store: it verifies certificates against OpenSSL's default file
`/etc/ssl/cert.pem`, a system file the app cannot write (`SSL_CERT_FILE` and `SSL_CERT_DIR` are
removed from the environment, above). HTTPS from Python works on the simulator, which has that
file; whether a device has it is not yet checked. Where it is missing, verification fails
(`CERTIFICATE_VERIFY_FAILED`) rather than connecting unverified. Without
`ctypes` it has no way to call the Keychain API or other native code of the app.

Shared between commands and not undone:

| State | Why |
|---|---|
| Process environment written by `os.environ[...] = …`, working directory set by `os.chdir()`, umask | process-wide; restored at the end of the request with the rest of the environment, and the working directory before every command |
| Files, including `PYTHONUSERBASE` (`Library/Python`): packages placed there are imported by later commands | by design, as on any Python installation. Its `.pth` files are not processed: the folder is hidden from Files, and their `import` lines would run at every start unseen. The runner puts the user site on `sys.path` itself, after its own restrictions |
| Threads and sub-interpreters of abandoned commands | they may still run until they end; the shell refuses every command after one (`ShellTaint`) |
| Descriptors: `os.close()` or `os.dup2()` on a descriptor the app itself uses (its database), or an `os.dup()` of a pipe that keeps it open | Python can name any descriptor of the process; nothing short of a separate process would prevent it. A copied output pipe taints the shell (above). The shim notes the device and inode of the three descriptors it gives a command and closes them (or points them at `/dev/null`) only while they are still those files, so a number the command closed and reused, or the app reopened meanwhile, is left alone |

What cannot be contained in-process: a crash in C code (ios_system's SIGSEGV/SIGBUS handler
ends the thread; the shim then refuses further Python commands until the app restarts, since
the interpreter may hold locks), `os.kill(os.getpid(), …)` or `signal.raise_signal()` with a
fatal signal, exhausting memory (iOS ends the app), and a memory-safety bug in CPython or an
extension module exploited from Python code. Interval timers are refused: in a
sub-interpreter `signal.setitimer()` and `signal.alarm()` still arm the process-wide timer, and
on the simulator a SIGALRM 0.3 s later ended the app (no interpreter has a handler for it), so
the runner replaces both, in `signal` and `_signal`, with a function that raises
`PermissionError`.

The runner's patches are not security boundaries: they keep ordinary code (a library that
calls `os._exit()` or arms a timer) from ending the app, not a determined script.
`_imp.create_builtin()` makes fresh `posix` and `_signal` modules with the real `_exit`,
`abort` and `setitimer` (it raises no audit event), and `_thread.start_new_thread()` starts a
thread that `allow_daemon_threads = 0` does not stop: such a thread keeps running until
`Py_EndInterpreter()`, which waits for it (the command then does not end, and is abandoned
after an interrupt) or freezes it. Code running in-process can end the app in other ways
anyway (above). The
same holds for the loader patch below: what keeps foreign native code out is iOS code signing,
backed by the shim's audit hook.

### pip and App Review 2.5.2

pip is not shipped (`ensurepip` and its wheels are left out), and nothing downloads code on
its own. Code runs only when the user or the model runs it, as with any script. Native code
cannot be added: iOS refuses to load a library that is not signed with the app (library
validation), the shim's audit hook refuses `_imp.create_dynamic()` of any file outside the
bundle's `Frameworks/`, and there is no `ctypes`. The runner also removes CPython's loader for a
bare `.so`, so imports go only through `.fwork` files that point into the signed bundle; that
patch is a convenience, not a boundary. On the simulator code signing is not enforced, so the
test (`auditHookRefusesDeniedModulesAndForeignExtensions`) proves the hook only; that an
unsigned `.so` copied into Documents fails to load on a device follows from iOS library
validation and has not been tried on a device. A pure-Python package copied into
`PYTHONUSERBASE` or `PYTHONPATH` works. If pip is offered later: bundle a pinned pip wheel,
run it with `--only-binary=:all:` (no source builds, which need subprocesses anyway), keep only
`py3-none-any` tags, turn off its version check, and install with `--user` into
`PYTHONUSERBASE`.

### Privacy manifests

The manifest of each Python framework declares exactly the categories the scan finds in its
binary (the scan of `build-native.sh`; `build-python.sh` fails on a category it has no reason
for):

| Framework | Category: reason |
|---|---|
| `Python` | FileTimestamp: C617.1; DiskSpace: 85F4.1 (`os.statvfs`, `shutil.disk_usage`); SystemBootTime: 35F9.1 (`time.monotonic`, `time.perf_counter`) |
| `_ssl`, `_hashlib` | FileTimestamp: C617.1 |
| the shim, the stubs, other extension modules | none |

Python can print disk space and the monotonic clock, which counts from boot, and command
output goes to the model endpoint; the reasons for DiskSpace and SystemBootTime forbid sending
that data off-device. This is the mismatch described above for `df` and `uptime`, here inside
a general-purpose interpreter that cannot drop those calls. App Review may ask about it.

### Known vulnerabilities and size

As of 2026-12-15, NVD (`cpeName` `python:python:3.14.11`) lists 4 matches, all for other
products whose configurations name Python (CVE-2009-2940, CVE-2009-3720, CVE-2020-29396,
CVE-2021-32052); none is in CPython 3.14.11. The OpenSSL copies inside `_ssl` and `_hashlib`
are 3.5.10, the version of the `openssl` framework (see above): the app carries OpenSSL three
times. Linking `_ssl` and `_hashlib` against the `openssl` framework would need CPython built
from source.

Python adds about 48 MB to the device app (24 MB standard library with its `.pyc` files, 24 MB
frameworks, of which `_ssl` and `_hashlib` with their OpenSSL copies are 8 MB) and about 15 MB
compressed.

To update Python: change the version, URL and SHA-256 at the top of `scripts/build-python.sh`
(take the hash from the release's asset digest), run `scripts/build-python.sh --force`, check
that the shim still builds against the new headers and that the tests in
`DuskCodeTests/Shell/PythonCommandTests.swift` pass, then update this section.
