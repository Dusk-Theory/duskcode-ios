"""Runs one `python3` command of the built-in shell inside a fresh sub-interpreter.

python3_ios.c calls main() with the command's argv and private copies of its stdin, stdout
and stderr descriptors. This module does what CPython's own main() would: parses the command
line, applies the PYTHON* environment variables, makes sys.stdin/stdout/stderr, runs the code
and turns SystemExit and uncaught exceptions into an exit status. It never lets an exception
escape. The streams and patches it makes belong to the sub-interpreter and end with it; what a
command can still leave in the process (environment, working directory, descriptors, a thread
that ignored the interrupt) is listed in Packages/IOSSystem/NATIVE.md.

Installed into the bundled standard library by scripts/build-python.sh.
"""

import io
import os
import select
import sys

USAGE = """\
usage: python3 [option] ... [-c cmd | -m mod | file | -] [arg] ...
Options:
-c cmd : program passed in as string (terminates option list)
-E     : ignore PYTHON* environment variables (such as PYTHONPATH)
-h     : print this help message and exit (also -? or --help)
-i     : inspect interactively after running script
-I     : isolate Python from the user's environment (implies -E, -P and -s)
-m mod : run library module as a script (terminates option list)
-P     : don't prepend a potentially unsafe path to sys.path
-q     : don't print version and copyright messages on interactive startup
-s     : don't add user site directory to sys.path
-u     : force the stdout and stderr streams to be unbuffered
-V     : print the Python version number and exit (also --version)
-W arg : warning control
-x     : skip first line of source
-X opt : set implementation-specific option
file   : program read from script file
-      : program read from stdin (default; interactive mode if a tty)
arg ...: arguments passed to program in sys.argv[1:]

Accepted and ignored: -b -B -d -O -OO -R -S -v. Not available on iOS: subprocesses,
threads that outlive the command, and extension modules outside the app bundle.
"""

# Options that take an argument, and options that are accepted without an effect here: the
# interpreter-wide flags (sys.flags) are fixed when the main interpreter starts.
_WITH_ARGUMENT = "cmWX"
_IGNORED = "bBdORSv"


class _UsageError(Exception):
    pass


class _Options:
    def __init__(self):
        self.mode = None  # "c", "m", "file", "stdin", "version", "help"
        self.target = None
        self.args = []
        self.ignore_environment = False
        self.isolated = False
        self.no_user_site = False
        self.safe_path = False
        self.unbuffered = False
        self.inspect = False
        self.quiet = False
        self.skip_first_line = False
        self.version_level = 0
        self.warnings = []
        self.xoptions = []


def _parse(argv):
    """Parses CPython's command line. Raises _UsageError for an unknown option."""
    options = _Options()
    index = 1
    while index < len(argv):
        word = argv[index]
        if word == "-" or not word.startswith("-"):
            break
        index += 1
        if word == "--":
            break
        if word.startswith("--"):
            if word == "--help" or word == "--help-all":
                options.mode = "help"
            elif word == "--version":
                options.version_level += 1
            elif word.startswith("--check-hash-based-pycs"):
                if word == "--check-hash-based-pycs" and index < len(argv):
                    index += 1
            else:
                raise _UsageError(f"unknown option {word}")
            continue
        position = 1
        while position < len(word):
            letter = word[position]
            position += 1
            if letter in _WITH_ARGUMENT:
                if position < len(word):
                    value = word[position:]
                elif index < len(argv):
                    value = argv[index]
                    index += 1
                else:
                    raise _UsageError(f"Argument expected for the -{letter} option")
                if letter in "cm":
                    options.mode = letter
                    options.target = value
                    options.args = argv[index:]
                    return options
                (options.warnings if letter == "W" else options.xoptions).append(value)
                break
            if letter in "h?":
                options.mode = "help"
            elif letter == "V":
                options.version_level += 1
            elif letter == "E":
                options.ignore_environment = True
            elif letter == "I":
                options.isolated = options.ignore_environment = True
                options.no_user_site = options.safe_path = True
            elif letter == "s":
                options.no_user_site = True
            elif letter == "P":
                options.safe_path = True
            elif letter == "u":
                options.unbuffered = True
            elif letter == "i":
                options.inspect = True
            elif letter == "q":
                options.quiet = True
            elif letter == "x":
                options.skip_first_line = True
            elif letter not in _IGNORED:
                raise _UsageError(f"Unknown option: -{letter}")
    if options.mode == "help":
        return options
    if options.version_level:
        options.mode = "version"
        return options
    rest = argv[index:]
    if rest and rest[0] != "-":
        options.mode, options.target, options.args = "file", rest[0], rest[1:]
    else:
        options.mode, options.args = "stdin", rest[1:]
    return options


# --- Streams -----------------------------------------------------------------------------------


_SLICE = 0.05  # seconds: how long a wait may go without seeing an interrupt


class _InterruptibleInput(io.RawIOBase):
    """stdin's raw stream: waits for input in slices of 50 ms, then reads what is there.

    The shim stops a command by raising KeyboardInterrupt in it, which Python checks between
    bytecodes only; a read() blocked on an empty pipe would wait for good, and a command still
    running 3 s after Ctrl-C is abandoned (python3_ios.c). Waiting in slices lets input(),
    sys.stdin.read*() and the interactive prompt see the interrupt. Never closes fd.
    """

    def __init__(self, fd, tty):
        super().__init__()
        self._fd = fd
        self._tty = tty
        self._poll = select.poll()
        self._poll.register(fd, select.POLLIN)
        self.name = "<stdin>"

    def readable(self):
        return True

    def fileno(self):
        return self._fd

    def isatty(self):
        return self._tty

    def readinto(self, buffer):
        while not self._poll.poll(_SLICE * 1000):
            pass
        return os.readv(self._fd, [buffer])


def _stream(fd, mode, encoding, errors, tty, unbuffered):
    """A text stream over fd, as CPython's create_stdio() makes it; never closes fd."""
    if mode == "rb":
        buffered = io.BufferedReader(_InterruptibleInput(fd, tty))
    elif unbuffered:
        buffered = io.FileIO(fd, mode, closefd=False)
    else:
        buffered = io.BufferedWriter(io.FileIO(fd, mode, closefd=False))
    writer = mode == "wb"
    stream = io.TextIOWrapper(
        buffered, encoding=encoding, errors=errors, newline="\n",
        line_buffering=writer and tty and not unbuffered, write_through=writer and unbuffered)
    stream.mode = "r" if mode == "rb" else "w"
    return stream


def _make_streams(fds, tty_in, tty_out, unbuffered, encoding_spec):
    encoding, _, errors = (encoding_spec or "").partition(":")
    encoding = encoding or "utf-8"
    sys.stdin = sys.__stdin__ = _stream(fds[0], "rb", encoding, errors or "surrogateescape",
                                        tty_in, unbuffered)
    sys.stdout = sys.__stdout__ = _stream(fds[1], "wb", encoding, errors or "surrogateescape",
                                          tty_out, unbuffered)
    # stderr is always line buffered, and never fails on an unencodable character.
    err = _stream(fds[2], "wb", encoding, "backslashreplace", True, unbuffered)
    sys.stderr = sys.__stderr__ = err


# --- Environment and sys.path ------------------------------------------------------------------


def _apply_environment(options):
    if options.ignore_environment:
        return
    env = os.environ
    if env.get("PYTHONSAFEPATH"):
        options.safe_path = True
    if env.get("PYTHONUNBUFFERED"):
        options.unbuffered = True
    if env.get("PYTHONNOUSERSITE"):
        options.no_user_site = True
    if env.get("PYTHONINSPECT"):
        options.inspect = True
    warnings = env.get("PYTHONWARNINGS")
    if warnings:
        options.warnings[:0] = [w for w in warnings.split(",") if w]
    digits = env.get("PYTHONINTMAXSTRDIGITS")
    if digits:
        options.xoptions.insert(0, f"int_max_str_digits={digits}")


def _extend_path(options):
    """sys.path as CPython builds it for this command: PYTHONPATH, the user site, path[0]."""
    import site

    if not options.ignore_environment:
        extra = [p for p in os.environ.get("PYTHONPATH", "").split(os.pathsep) if p]
        sys.path[0:0] = extra
    # The main interpreter starts with -s; the user site is added here per command. It is
    # PYTHONUSERBASE/lib/python3.X/site-packages, inside the app container but hidden from
    # Files. Only its packages are importable: its .pth files are not processed, since their
    # import lines would run at every start without the user seeing them.
    site.ENABLE_USER_SITE = False
    if not options.no_user_site and os.environ.get("PYTHONUSERBASE"):
        site.ENABLE_USER_SITE = True
        user_site = site.getusersitepackages()
        if os.path.isdir(user_site) and user_site not in sys.path:
            sys.path.append(user_site)
    if options.safe_path:
        return
    if options.mode == "file":
        sys.path.insert(0, os.path.dirname(os.path.abspath(options.target)))
    elif options.mode == "m":
        sys.path.insert(0, os.getcwd())
    else:
        sys.path.insert(0, "")


def _bundle_only_extensions():
    """Extension modules load only from frameworks in the app bundle (.fwork files).

    CPython also accepts a bare .so anywhere on sys.path. iOS refuses to load native code
    that is not signed with the app, and App Review 2.5.2 forbids downloading it: a
    downloaded .so is never offered to dlopen(). Not a boundary either: code signing is, and
    the shim's audit hook refuses _imp.create_dynamic() of a file outside the bundle.
    """
    from importlib import _bootstrap_external as external

    loaders = [entry for entry in external._get_supported_file_loaders()
               if entry[0] is not external.ExtensionFileLoader]
    hook = external.FileFinder.path_hook(*loaders)
    sys.path_hooks[:] = [h for h in sys.path_hooks
                         if "FileFinder" not in getattr(h, "__qualname__", "")] + [hook]
    sys.path_importer_cache.clear()


def _contain_process_exits():
    """os._exit() and os.abort() would end the app: they raise SystemExit instead.

    Not a boundary: _imp.create_builtin() makes a fresh posix module with the real _exit. It
    keeps ordinary code (a library that calls os._exit in a child path) from ending the app.
    """
    import posix

    def _exit(status):
        raise SystemExit(status)

    def abort():
        raise SystemExit(134)

    for module in (os, posix):
        module._exit = _exit
        module.abort = abort


def _refuse_interval_timers():
    """signal.setitimer() and signal.alarm() raise instead of arming a timer.

    The timer is process-wide, and its SIGALRM, SIGVTALRM or SIGPROF ends the app: only the
    main interpreter may install a handler, and it installs none. Like the os._exit() patch,
    this is not a boundary (_imp.create_builtin() makes a fresh _signal module).
    """
    import _signal
    import signal

    def refused(*args, **kwargs):
        raise PermissionError("interval timers are not available in this app: their signal would end it")

    for module in (signal, _signal):
        module.setitimer = refused
        module.alarm = refused


def _interruptible_sleep():
    """time.sleep() in slices of 50 ms, so that Stop ends a sleeping command.

    The shim stops a command by raising KeyboardInterrupt in it, which Python checks between
    bytecodes; CPython's sleep in a sub-interpreter waits out its whole length first, and a
    command still running 3 s after Stop is abandoned (python3_ios.c).
    """
    import time

    sleep, monotonic = time.sleep, time.monotonic

    def sliced(seconds, /):
        try:
            short = not seconds > _SLICE
        except TypeError:
            short = True
        if short:  # also negative, NaN and non-numbers: the original raises the usual error
            return sleep(seconds)
        deadline = monotonic() + seconds
        while (left := deadline - monotonic()) > 0:
            sleep(min(left, _SLICE))

    sliced.__doc__ = sleep.__doc__
    time.sleep = sliced


def _hide_absent_modules():
    """Standard modules this build lacks (pwd, grp, readline, the Windows ones, the dropped
    ones) import as missing, whatever is on sys.path.

    pathlib, tarfile, shutil and code import some of them optionally: a pwd.py in the user
    site or the working folder would run in their place. Called before _extend_path(), while
    sys.path holds only the bundled standard library. _duskcode_absent is generated by
    build-python.sh from sys.stdlib_module_names; what this interpreter has built in or has
    already loaded is never hidden.
    """
    import _imp
    from _duskcode_absent import NAMES

    for name in NAMES:
        if name not in sys.modules and name not in sys.builtin_module_names and not _imp.is_frozen(name):
            sys.modules[name] = None


# --- Running code ------------------------------------------------------------------------------


def _strip_own_frames(tb):
    while tb is not None and tb.tb_frame.f_globals.get("__name__") == __name__:
        tb = tb.tb_next
    return tb


def _report(exc):
    """Prints an uncaught exception through sys.excepthook, without this module's frames."""
    tb = _strip_own_frames(exc.__traceback__)
    exc = exc.with_traceback(tb)
    sys.last_exc = sys.last_value = exc
    sys.last_type, sys.last_traceback = type(exc), tb
    try:
        sys.excepthook(type(exc), exc, tb)
    except BaseException:  # a broken hook: fall back to the default one
        sys.__excepthook__(type(exc), exc, tb)


def _exit_status(exc):
    code = exc.code
    if code is None:
        return 0
    if isinstance(code, int):
        return code & 0xFF
    try:
        print(code, file=sys.stderr)
    except BaseException:
        pass
    return 1


def _main_namespace(filename):
    main = sys.modules["__main__"]
    namespace = main.__dict__
    namespace.update(__name__="__main__", __file__=filename, __cached__=None,
                     __loader__=None, __spec__=None, __package__=None)
    if filename is None:
        del namespace["__file__"]
    return namespace


def _read_source(path, skip_first_line):
    with open(path, "rb") as file:
        if skip_first_line:
            file.readline()
        return file.read()


def _run(options):
    if options.mode == "c":
        sys.argv = ["-c", *options.args]
        exec(compile(options.target, "<string>", "exec"), _main_namespace(None))
    elif options.mode == "m":
        import runpy

        sys.argv = [options.target, *options.args]  # runpy sets argv[0] to the module path
        runpy._run_module_as_main(options.target, alter_argv=True)
    elif options.mode == "file":
        sys.argv = [options.target, *options.args]
        path = options.target
        if os.path.isdir(path) or not path.endswith(".py") and _is_zip(path):
            import runpy

            runpy.run_path(path, run_name="__main__")
        else:
            source = _read_source(path, options.skip_first_line)
            exec(compile(source, path, "exec"), _main_namespace(path))
    elif sys.stdin.isatty():
        sys.argv = ["", *options.args]
        _interact(options.quiet)
        return
    else:
        sys.argv = ["-" if options.args or options.target == "-" else "", *options.args]
        source = sys.stdin.read()
        exec(compile(source, "<stdin>", "exec"), _main_namespace("<stdin>"))
    if options.inspect:
        _interact(True)


def _is_zip(path):
    import zipfile

    try:
        return zipfile.is_zipfile(path)
    except OSError:
        return False


def _interact(quiet):
    import code

    banner = "" if quiet else f"Python {sys.version} on {sys.platform}"
    code.interact(banner=banner, local=_main_namespace(None), exitmsg="")


def _set_xoptions(xoptions):
    import warnings

    for option in xoptions:
        name, _, value = option.partition("=")
        if name == "int_max_str_digits" and value:
            sys.set_int_max_str_digits(int(value))
        elif name == "dev":
            warnings.simplefilter("default")
        sys._xoptions[name] = value or True


def _flush():
    status = 0
    for stream in (sys.stdout, sys.stderr):
        try:
            if stream is not None and not stream.closed:
                stream.flush()
        except BaseException:
            status = 120  # as CPython when flushing stdout fails at exit
    return status


def _set_environ(entries):
    """os.environ becomes the command's environment, which ios_system keeps per command.

    The mapping is filled directly: putenv() would change the environment of the whole app.
    Assignments the command makes later still go through putenv(), as in CPython; the shell
    restores the process environment after each request.
    """
    data = os.environ._data
    data.clear()
    for entry in entries:
        name, sep, value = entry.partition(b"=")
        if sep and name:
            data[name] = value


def main(argv, env, stdin_fd, stdout_fd, stderr_fd, tty_in, tty_out):
    """Runs one command; returns its exit status."""
    _set_environ(env)
    try:
        options = _parse(argv)
    except _UsageError as error:
        options = None
        usage_error = str(error)
    unbuffered = bool(options and (options.unbuffered or
                                   not options.ignore_environment and os.environ.get("PYTHONUNBUFFERED")))
    encoding = None if options is None or options.ignore_environment else os.environ.get("PYTHONIOENCODING")
    _make_streams((stdin_fd, stdout_fd, stderr_fd), bool(tty_in), bool(tty_out), unbuffered, encoding)
    if options is None:
        print(f"{usage_error}\nusage: python3 [option] ... [-c cmd | -m mod | file | -] [arg] ...\n"
              "Try `python -h' for more information.", file=sys.stderr)
        return 2
    if options.mode == "help":
        sys.stdout.write(USAGE)
        return _flush()
    if options.mode == "version":
        print(f"Python {sys.version}" if options.version_level > 1 else
              f"Python {sys.version.split()[0]}")
        return _flush()

    status = 0
    try:
        # The restrictions first: nothing the environment or sys.path names runs before them.
        _bundle_only_extensions()
        _contain_process_exits()
        _refuse_interval_timers()
        _interruptible_sleep()
        _hide_absent_modules()
        _apply_environment(options)
        _extend_path(options)
        if options.warnings:
            import warnings

            sys.warnoptions[:] = options.warnings
            warnings._processoptions(options.warnings)
        _set_xoptions(options.xoptions)
        _run(options)
    except SystemExit as exc:
        status = _exit_status(exc)
    except KeyboardInterrupt as exc:
        _report(exc)
        status = 130
    except BaseException as exc:
        try:
            _report(exc)
        except BaseException:
            pass
        status = 1
    flushed = _flush()
    return status or flushed
