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
