# Native components of the built-in shell

`scripts/build-native.sh` builds every framework of this package into `Frameworks/`
(git-ignored). This file records what goes into them, where it comes from, which commands
the app exposes, and which known vulnerabilities each version has. A full build takes about
4 minutes on an Apple silicon Mac once the sources are downloaded.

## Frameworks

| Framework | Contents | Version | Built from |
|---|---|---|---|
| `openssl` | libssl + libcrypto, one dylib | OpenSSL 3.5.10 (3.5 LTS) | source |
| `libssh2` | libssh2 (OpenSSL backend, zlib) | main snapshot, commit `62acd79` (reports `1.11.2_DEV`) | source |
| `curl_ios` | curl tool as `curl_main` + static libcurl | curl 8.24.0 | source |
| `tar` | bsdtar as `tar_main` + static libarchive | libarchive 3.8.11 | source |
| `ios_system` | command runner, built-in commands | ios_system 3.0.6 | release binary |
| `files`, `shell`, `text`, `awk` | BSD file, shell, text and awk commands | ios_system 3.0.6 | release binary |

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
| ios_system 3.0.6 binaries | `https://github.com/holzschu/ios_system/releases/download/v3.0.6/<name>.xcframework.zip` | as pinned in `scripts/build-native.sh` (same as the former `Package.swift` checksums) | none upstream |
| ios_system 3.0.6 source, for reference | `https://github.com/holzschu/ios_system/archive/refs/tags/v3.0.6.tar.gz` | `f1274857b3edd5748dc15b2647e3951353fe7a5b35ac038e30d525f7c1f8be3e` | none |

The public keys are in `scripts/native/keys/`. The script verifies each signature in a
throw-away GnuPG home and accepts it only when the primary key fingerprint matches the pinned
one. Any hash or signature mismatch stops the build.

GitHub generates the libssh2 commit archive on request and does not promise that its bytes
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
| ios_system, files, shell, text, awk | 3.0.6, ports of Apple's BSD commands. OSV: 0; no NVD product. | Unchanged. |

The libssh2 snapshot reports itself as `1.11.2_DEV` (`libssh2_version()`, the SSH banner),
a version that has no release. Scanners that match by version (NVD CPE, SBOM tools reading
the version string) cannot tell which fixes it contains: check it by commit, with an OSV
query for `62acd79952013163f79871eaa83271a135468b08` in `https://github.com/libssh2/libssh2`.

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
  from `HOME`, which the app sets to `Documents/workspace`. libssh2 does not read `SSH_HOME`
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
| ios_system (built in) | `cd`, `sh`, `true`, `type` |
| `files` | `base64`, `chflags`, `chmod`, `cksum`, `compress`, `cp`, `du`, `gunzip`, `gzip`, `link`, `ln`, `ls`, `mkdir`, `mv`, `readlink`, `rm`, `rmdir`, `stat`, `sum`, `touch`, `uncompress`, `unlink` |
| `shell` | `basename`, `date`, `dirname`, `echo`, `env`, `export`, `find`, `printenv`, `pwd`, `realpath`, `setenv`, `sleep`, `tee`, `uname`, `unsetenv`, `whoami`, `xargs` |
| `text` | `cat`, `diff`, `ed`, `egrep`, `fgrep`, `grep`, `head`, `md5`, `say`, `sed`, `sort`, `tail`, `tr`, `uniq`, `wc` |
| `awk`, `curl_ios`, `tar` | `awk`, `curl`, `tar` |

Commands the app no longer lists:

| Command | Why |
|---|---|
| `open`, `openurl`, `pbcopy`, `pbpaste` | They launch other apps or URLs, or read and write the system pasteboard: they leave the app sandbox. |
| `df` | Prints free and total disk space (`statfs`), a required-reason API whose reasons all forbid sending the data off-device; command output goes to the model endpoint. ios_system also keeps it for side-loading (`extraCommandsDictionary.plist`). |
| `uptime` | Prints how long the device has been up, from the boot time (`sysctl` `kern.boottime`): the data the SystemBootTime category protects, whose reasons forbid sending it off-device. |
| `alias`, `unalias` | ios_system keeps aliases in one table for the whole process, not per session, so `alias curl='curl -k'` would change every later curl run. |
| `chown`, `id` | ios_system keeps them for side-loading only (`ios_system.m`: "chgrp, chown, df, id, w"; `extraCommandsDictionary.plist`). |

## Isolation between requests

ios_system runs every command as a thread of the app, so whatever a command changes in the
process, the next command sees. The model writes the commands and may be prompt-injected,
so `IOSSystemShell` (with `ProcessBaseline`) starts and ends each request in the same state:

| State | Per request? | How |
|---|---|---|
| Environment | yes | Captured once after setup (with the overrides above removed and `PATH` empty) and restored before and after every request (the app reads it too: `NSTemporaryDirectory()` follows `TMPDIR`): added variables are unset, changed or removed ones reset. `export` and `VAR=value cmd` work until the request ends. |
| `PATH` | yes | Empty. ios_system runs a file it finds in `PATH` in place of the listed command of that name (a `#! awk -f` script in `Documents/bin/ls` would replace `ls`), and while `PATH` names any existing folder it also runs such a file from the working directory. Listed commands are found by name in `commandDictionary.plist`, not through `PATH`, and the app bundle has no `bin` folder. A path given explicitly (`./script`) still runs, as the command asks. |
| Aliases | n/a | `alias` and `unalias` are not listed (see Commands). |
| `umask` | yes | Restored with the environment (the `umask` builtin of `ShellScript` sets it). |
| C locale (`setlocale`) | yes | Restored with the environment (curl and the BSD commands call `setlocale(LC_ALL, "")`). |
| Working directory | yes | Set before every command and reset to the workspace after the request. |
| ios_system session | no | One session for the process. It holds the working directory (set before every command), the `cd -` history, window size and thread ids; no command can turn them into a setting. A session per request would isolate nothing more and leak: `ios_closeSession()` drops a session without freeing it. |
| Command dictionary | n/a | Read once from the app bundle, immutable; `sideLoading` is off, so `extraCommandsDictionary.plist` is never merged. Only the app can call `replaceCommand`/`addCommandList`. |
| Signal handlers | no | Commands from the bundled frameworks install handlers (bsdtar `SIGINFO` and `SIGUSR1`, others through `signal`/`sigaction`); ios_system sets `SIGSEGV`, `SIGBUS` and `SIGPIPE` again for every command. The handlers are code in the app's own frameworks and iOS sends the app no terminal signals; restoring them could race with a command of the previous request that is still being stopped. |
| Resource limits | no | No listed command calls `setrlimit`; ios_system itself raises `RLIMIT_NOFILE` when descriptors run low. |
| Open descriptors | no | A command that is stopped before it closes a file leaks the descriptor until the app exits. It gives no access a command does not already have: every command can open any file of the app container. |
| Files | no | The workspace, `Documents`, `Library` and `tmp` persist by design. Of the files that change behaviour, curl's `.curlrc` is no longer read (see above); `HOME/.ssh/known_hosts` still decides which SSH host keys `scp://`/`sftp://` accept, and a command can add a key there. |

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

Within one request nothing is isolated: `export PATH=/x && ls` runs `/x/ls`, and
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

C617.1 covers timestamps, sizes and other metadata of files in the app container, which is
where the workspace is. A command can also list readable system paths such as `/usr/lib`,
which C617.1 does not cover.

DiskSpace stays declared because the prebuilt `files`, `shell` and `text` binaries import
`statfs`, `fstatfs` and `getattrlist`, which Apple lists under DiskSpace. With `df` gone, no
listed command reads disk space: `cp`, `mv`, `rm`, `du`, `find`, `wc` and `tail` read the
file system type, mount point, flags or I/O block size, and `du` and `gzip` read a link
count and Finder info through `getattrlist`. None of Apple's DiskSpace reasons describes
that use; 85F4.1 is kept from the original release, and nothing the app sends off-device
contains disk space. Building these frameworks from source without those calls, as for
libarchive, or asking Apple for a reason would remove the mismatch.

None of them tracks the user or collects data, so `NSPrivacyTracking` is false and the
tracking-domain and collected-data lists are empty.

## Signing

OpenSSL is on Apple's list of commonly used third-party SDKs. For an app that uses a listed
SDK as a binary dependency, App Store Connect requires the SDK's privacy manifest and a
signature on it. curl, libssh2, libarchive and ios_system are not on the list.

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
| `python3_ios` | the shim `scripts/python/python3_ios.c`: `python3_main` (the command), `python3_ios_interrupt` and `python3_ios_abandoned` (how many commands were abandoned) |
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
that refuses an `import` of these modules whatever file would provide them, loading an
extension module whose file is not in the bundle's `Frameworks/` (the `import` event of
`_imp.create_dynamic()`), `ctypes.dlopen` and `sys.remote_exec`; and it initialises Python with
`remote_debug = 0`. The hook is defence in depth, not a boundary (see below).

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
  between bytecodes, so the runner makes `time.sleep()` sleep in slices of 50 ms. A command that
  does not end within 3 seconds of the first interrupt (blocked in a system call such as a
  socket read, in C code that keeps its GIL, or catching KeyboardInterrupt) is abandoned: its
  descriptors are pointed at `/dev/null`, so the pipes it holds close, the command returns 130,
  and its thread and sub-interpreter finish in the background, or never. The shell sees the
  count of `python3_ios_abandoned()` rise and refuses every later command until the app
  restarts (Isolation between requests, above);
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
| Descriptors: `os.close()` or `os.dup2()` on a descriptor the app itself uses (its database), or an `os.dup()` of a pipe that keeps it open | Python can name any descriptor of the process; nothing short of a separate process would prevent it. A copied output pipe taints the shell (above) |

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
`_imp.create_builtin()` makes fresh `posix` and `_signal` modules with the real `_exit` and
`setitimer`, and code running in-process can end the app in other ways anyway (above). The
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
