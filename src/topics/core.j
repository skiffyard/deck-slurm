# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - core: the cluster (this machine or a host over ssh), the errors,
# one way to run a command under both backends with a deadline and caps,
# `run`, `output` and `detect`. Spliced into slurm.j via include.

/** How long one command may take on this machine, in milliseconds: one minute. */
export def const DEFAULT_TIMEOUT_MS as int init 60000;

/** How long a local `upload` or `fetch` may take, in milliseconds: one hour. */
export def const DEFAULT_TRANSFER_TIMEOUT_MS as int init 3600000;

/** The most a local command may write to each of its two streams by default: 16 MiB. */
export def const DEFAULT_MAX_OUTPUT as int init 16777216;

/** The largest output cap, the most the deck holds in memory: 256 MiB. */
export def const MAX_READ as int init 268435456;

/** The first pause between two polls of `wait`, in milliseconds. */
export def const DEFAULT_POLL_MS as int init 2000;

/** The longest pause between two polls of `wait`, in milliseconds. */
export def const DEFAULT_MAX_POLL_MS as int init 60000;

# control characters (C0, DEL, C1)
def const CONTROL as string init '[\x00-\x1f\x7f-\x9f]';

# what an error message never shows: control characters and the bidi marks,
# embeddings, overrides and isolates that reorder a terminal line
def const UNSHOWN as string init '[\x00-\x1f\x7f-\x9f\x{200e}\x{200f}' +
    '\x{202a}-\x{202e}\x{2066}-\x{2069}]';

# a Slurm version as `scontrol show config` prints it; at most six digits
# per number, so a version always converts
def const VERSION as string init '^([0-9]{1,6})\.([0-9]{1,6})(\.[0-9]{1,6})?([-.][0-9A-Za-z.-]*)?$';

# the first version whose JSON output the deck reads by default: 23.02,
# data_parser (21.08 and 22.05 ignore squeue's job filter and report a
# wrong exit code in sacct)
def const JSON_MAJOR as int init 23;
def const JSON_MINOR as int init 2;

# the most of a stream an error keeps in its `stderr` field
def const MAX_ERROR_TEXT as int init 4096;

/**
 * Where the Slurm commands run and how. Every field has a default, so
 * `slurm.Cluster{}` is this machine with format and accounting left to
 * `detect`, and `slurm.Cluster{backend: "ssh", host: ssh.Host{destination:
 * "login"}}` a login node over ssh. Every call checks the fields.
 *
 * Deadlines and caps take 0 for the default and `math.MAX_INT` for none
 * (the caps: `MAX_READ`, the most the deck holds in memory).
 *
 * @field backend {string} `"local"` (the default: this machine) or `"ssh"` (`host`, through
 *   `@deckyard/ssh`: its `BatchMode`, host-key checks, quoting, deadline, caps and ControlMaster
 *   socket when the host has one)
 * @field host {ssh.Host} the login node for `"ssh"`, unused for `"local"`
 * @field format {string} `"json"`, `"parsable"` (fixed `|`-separated fields), or `""` for `detect`
 *   to choose by version
 * @field accounting {string} `"yes"` (final states from `sacct`), `"no"` (`scontrol show job`),
 *   or `""` for `detect` to read the configuration
 * @field version {string} the Slurm version `detect` read, `""` before
 * @field timeoutMs {int} the deadline of one command, 0 for the default (`DEFAULT_TIMEOUT_MS`
 *   locally, the host's own over ssh); `math.MAX_INT` for none
 * @field maxOutput {int} the cap on each output stream, 0 for the default (`DEFAULT_MAX_OUTPUT`
 *   locally, the host's own over ssh), at most `MAX_READ`, `math.MAX_INT` for `MAX_READ`
 * @field maxFetch {int} the cap on what `fetch` takes, 0 for `DEFAULT_MAX_FETCH`, at most
 *   `MAX_READ`, `math.MAX_INT` for `MAX_READ`
 * @field pollMs {int} the first pause of `wait`, 0 for `DEFAULT_POLL_MS`
 * @field maxPollMs {int} the longest pause of `wait`, 0 for `DEFAULT_MAX_POLL_MS`
 */
export def struct Cluster {
    backend as string init "local",
    host as ssh.Host init ssh.Host{destination: ""},
    format as string init "",
    accounting as string init "",
    version as string init "",
    timeoutMs as int init 0,
    maxOutput as int init 0,
    maxFetch as int init 0,
    pollMs as int init 0,
    maxPollMs as int init 0
};

/**
 * A failed call. Every error of kind `"slurm"` is one, so its fields are
 * safe to read once the kind matches. The deck's deadlines are kind
 * `"timeout"`, its caps kind `"limit"`; an `ssh.SshError` and the generic
 * kinds from `@deckyard/ssh` pass through unchanged.
 *
 * @field kind {string} always `"slurm"`
 * @field message {string} `slurm: ` and what went wrong
 * @field reason {string} `"input"` (a value refused before anything ran), `"start"` (a local
 *   program could not start), `"exit"` (a command exited non-zero), `"data"` (its output is not
 *   what the command prints), `"unknown"` (the cluster does not know the job) or `"local"` (a
 *   local file or directory could not be made, written, read or removed)
 * @field command {string} the Slurm command (`"sbatch"`, `"squeue"`, ...), `""` for none
 * @field exitCode {int} its exit code for `"exit"`, 0 otherwise
 * @field stderr {string} its error output, cut to 4096 characters, `""` if none
 */
export def struct SlurmError {
    kind as string,
    message as string,
    reason as string,
    command as string,
    exitCode as int,
    stderr as string
};

/**
 * Throw a slurm error without a command.
 *
 * @param reason {string} `"input"`, `"start"`, `"data"` or `"unknown"`
 * @param message {string} what went wrong, without the `slurm: ` prefix
 * @throws {SlurmError} kind "slurm", always
 */
func fail(reason as string, message as string) {
    failWith($reason, $message, "", 0, "");
}

/**
 * Throw a slurm error.
 *
 * @param reason {string} the reason, as `SlurmError` lists them
 * @param message {string} what went wrong, without the `slurm: ` prefix
 * @param command {string} the command, `""` for none
 * @param exitCode {int} its exit code, 0 for none
 * @param stderr {string} its error output, `""` for none
 * @throws {SlurmError} kind "slurm", always
 */
func failWith(
    reason as string,
    message as string,
    command as string,
    exitCode as int,
    stderr as string) {
    def kept as string init $stderr;
    if (len($kept) > MAX_ERROR_TEXT) {
        $kept = $kept[..MAX_ERROR_TEXT];
    }
    throw SlurmError{
        kind: "slurm",
        message: "slurm: " + $message,
        reason: $reason,
        command: $command,
        exitCode: $exitCode,
        stderr: $kept
    };
}

/**
 * Throw the error of a command that exited non-zero. The message ends with
 * the last line of its error output, where Slurm says why.
 *
 * @param argv {list of string} the command and its arguments
 * @param r {os.Result} what it left
 * @throws {SlurmError} kind "slurm" (reason "exit"), always
 */
func exited(argv as list of string, r as os.Result) {
    def head as string init $argv[0] + ": exit " + convert.toString($r.exitCode);
    def why as string init lastLine($r.stderr);
    if ($why != "") {
        $head = $head + ": " + cleaned($why, 300);
    }
    failWith("exit", $head, $argv[0], $r.exitCode, $r.stderr);
}

/**
 * Throw the error of output that is not what a command prints.
 *
 * @param command {string} the command
 * @param why {string} what is wrong with it
 * @throws {SlurmError} kind "slurm" (reason "data"), always
 */
func malformed(command as string, why as string) {
    failWith("data", $command + ": unexpected output: " + $why, $command, 0, "");
}

/**
 * The last line of a text that holds more than white space.
 *
 * @param s {string} the text
 * @return {string} the line, trimmed; `""` if there is none
 */
func lastLine(s as string) {
    def last as string init "";
    for (def line in strings.split($s, "\n")) {
        def t as string init strings.trim($line);
        if ($t != "") {
            $last = $t;
        }
    }
    return $last;
}

/**
 * Text quoted for an error message: at most 200 characters, control and
 * bidi characters as `?`.
 *
 * @param s {string} the text
 * @return {string} the text in double quotes
 */
func shown(s as string) {
    return "\"" + cleaned($s, 200) + "\"";
}

/**
 * Text cut to a length, with control and bidi characters as `?`.
 *
 * @param s {string} the text
 * @param most {int} the longest result, before the `...`
 * @return {string} the cleaned text
 */
func cleaned(s as string, most as int) {
    def t as string init $s;
    if (len($t) > $most) {
        $t = $t[..$most] + "...";
    }
    return regex.replace(UNSHOWN, $t, "?");
}

/**
 * A setting or its default when it is 0.
 *
 * @param value {int} the setting
 * @param fallback {int} the default
 * @return {int} the value to use
 */
func orDefault(value as int, fallback as int) {
    if ($value == 0) {
        return $fallback;
    }
    return $value;
}

# --- the cluster -----------------------------------------------------------

/**
 * Refuse a cluster whose fields do not hold one of their documented values.
 *
 * @param c {Cluster} the cluster
 * @throws {SlurmError} kind "slurm" (reason "input") for a refused field
 * @throws {ssh.SshError} kind "ssh" (reason "input") for a refused host of an `"ssh"` cluster
 */
func checkCluster(c as Cluster) {
    if ($c.backend != "local" and $c.backend != "ssh") {
        fail("input", "a cluster backend is \"local\" or \"ssh\", got " + shown($c.backend));
    }
    if (not lists.contains(["", "json", "parsable"], $c.format)) {
        fail(
            "input",
            "a cluster format is \"\", \"json\" or \"parsable\", got " +
                shown($c.format));
    }
    if (not lists.contains(["", "yes", "no"], $c.accounting)) {
        fail(
            "input",
            "a cluster accounting is \"\", \"yes\" or \"no\", got " +
                shown($c.accounting));
    }
    if ($c.version != "" and not regex.matches(VERSION, $c.version)) {
        fail(
            "input",
            "a cluster version is a Slurm version such as 24.11.5, got " +
                shown($c.version));
    }
    if ($c.timeoutMs < 0 or $c.pollMs < 0 or $c.maxPollMs < 0) {
        fail("input", "a cluster deadline or poll interval is negative");
    }
    checkCap($c.maxFetch, "fetch");
    checkCap($c.maxOutput, "output");
    if ($c.backend == "ssh") {
        ssh.checkHost($c.host);
    }
}

/**
 * Refuse a cap outside 0 to `MAX_READ`, `math.MAX_INT` excepted.
 *
 * @param n {int} the cap
 * @param what {string} which, for the message
 * @throws {SlurmError} kind "slurm" (reason "input") if it is out of range
 */
func checkCap(n as int, what as string) {
    if ($n != math.MAX_INT and ($n < 0 or $n > MAX_READ)) {
        fail(
            "input",
            "a cluster " + $what + " cap is 0 (the default) to " + convert.toString(MAX_READ) +
                " or math.MAX_INT, got " + convert.toString($n));
    }
}

/**
 * A cap to apply on this machine: the default for 0, `MAX_READ` for
 * `math.MAX_INT`.
 *
 * @param n {int} the cap as set, checked
 * @param fallback {int} the default
 * @return {int} the cap in bytes
 */
func capOf(n as int, fallback as int) {
    if ($n == math.MAX_INT) {
        return MAX_READ;
    }
    return orDefault($n, $fallback);
}

/**
 * The deadline one command of the cluster gets.
 *
 * @param c {Cluster} the cluster, checked
 * @return {int} milliseconds, `math.MAX_INT` for none
 */
func commandTimeout(c as Cluster) {
    if ($c.timeoutMs != 0) {
        return $c.timeoutMs;
    }
    if ($c.backend == "ssh") {
        return orDefault($c.host.timeoutMs, ssh.DEFAULT_TIMEOUT_MS);
    }
    return DEFAULT_TIMEOUT_MS;
}

/**
 * The ssh host with the cluster's deadline and cap, when it sets them.
 *
 * @param c {Cluster} the cluster
 * @return {ssh.Host} the host to call
 */
func hostOf(c as Cluster) {
    def h as ssh.Host init $c.host;
    if ($c.timeoutMs != 0) {
        $h.timeoutMs = $c.timeoutMs;
    }
    if ($c.maxOutput != 0) {
        $h.maxOutput = $c.maxOutput;
    }
    return $h;
}

# --- running a command -----------------------------------------------------

/**
 * Run a command under either backend and wait for it.
 *
 * @param c {Cluster} the cluster
 * @param argv {list of string} the program and its arguments
 * @param stdin {string} its input
 * @param hasStdin {bool} whether to send it (otherwise stdin is empty)
 * @return {os.Result} the exit code and both streams
 * @throws {SlurmError} kind "slurm": reason "input" for a refused value, "start" if a local
 *   program cannot start, "data" for output that is not UTF-8
 * @throws {ssh.SshError} kind "ssh" from `@deckyard/ssh`, unchanged
 * @throws {Error} kind "timeout" at the deadline, kind "limit" past the cap
 */
func command(c as Cluster, argv as list of string, stdin as string, hasStdin as bool) {
    checkCluster($c);
    if (len($argv) == 0 or $argv[0] == "") {
        fail("input", "a command needs a program");
    }
    for (def word in $argv) {
        if (regex.matches(CONTROL, $word)) {
            fail("input", "a command word holds a control character: " + shown($word));
        }
    }
    if ($c.backend == "ssh") {
        if ($hasStdin) {
            return ssh.runInput(hostOf($c), $argv, $stdin);
        }
        return ssh.run(hostOf($c), $argv);
    }
    def input as bytes;
    if ($hasStdin) {
        $input = encoding.encode("utf-8", $stdin);
    }
    def r as os.BytesResult init localRun(
        $argv,
        $input,
        orDefault($c.timeoutMs, DEFAULT_TIMEOUT_MS),
        capOf($c.maxOutput, DEFAULT_MAX_OUTPUT));
    return os.Result{
        exitCode: $r.exitCode,
        stdout: text($r.stdout, "standard output", $argv[0]),
        stderr: text($r.stderr, "error output", $argv[0])
    };
}

/**
 * Output bytes as UTF-8 text.
 *
 * @param b {bytes} the bytes
 * @param which {string} the stream, for the message
 * @param what {string} the command, for the message
 * @return {string} the text
 * @throws {SlurmError} kind "slurm" (reason "data") if they are not UTF-8
 */
func text(b as bytes, which as string, what as string) {
    try {
        return encoding.decode("utf-8", $b);
    } catch (e) {
        failWith("data", $what + ": the " + $which + " is not UTF-8", $what, 0, "");
    }
}

/**
 * Run a program on this machine through `ssh.runLocal`: its deadline,
 * caps and process-group stop. No ssh is involved, so nothing it throws
 * says `ssh:`: a refusal (an unusable word, a missing program) becomes a
 * `SlurmError` with the command, a deadline or cap the same kind with the
 * deck's message; a cancelled task passes unchanged.
 *
 * @param argv {list of string} the program and its arguments
 * @param stdin {bytes} its input, empty for none
 * @param timeoutMs {int} the deadline
 * @param most {int} the cap on each stream
 * @return {os.BytesResult} the exit code and both streams
 * @throws {SlurmError} kind "slurm": reason "input", "start" or "local", as `ssh.runLocal` threw it
 * @throws {Error} kind "timeout" at the deadline, kind "limit" past the cap
 */
func localRun(argv as list of string, stdin as bytes, timeoutMs as int, most as int) {
    try {
        return ssh.runLocal(
            $argv,
            ssh.LocalOptions{input: $stdin, timeoutMs: $timeoutMs, maxOutput: $most});
    } catch (e) {
        if ($e.kind == "timeout") {
            throw Error{
                kind: "timeout",
                message: "slurm: " + $argv[0] + ": no answer after " +
                    convert.toString($timeoutMs) + " ms, stopped"
            };
        }
        if ($e.kind == "limit") {
            throw Error{
                kind: "limit",
                message: "slurm: " + $argv[0] + ": output passed the " +
                    convert.toString($most) + "-byte cap, stopped"
            };
        }
        if ($e.kind != "ssh") {
            throw $e;
        }
        def err as ssh.SshError init $e;
        failWith(
            $err.reason,
            $argv[0] + ": " + strings.trimPrefix($err.message, "ssh: "),
            $argv[0],
            0,
            "");
    }
}

/**
 * Run a command and wait for it: on this machine, or on the login node
 * through `ssh.run`. A non-zero exit comes back in the result.
 *
 * @param c {Cluster} the cluster
 * @param argv {list of string} the program and its arguments (over ssh, quoted word by word)
 * @return {os.Result} the exit code and both streams
 * @throws {SlurmError} kind "slurm": reason "input" for a refused value, "start" if a local
 *   program cannot start, "data" for output that is not UTF-8
 * @throws {ssh.SshError} kind "ssh", unchanged from `@deckyard/ssh`
 * @throws {Error} kind "timeout" at the deadline, kind "limit" past the output cap
 * @example
 *   def r as os.Result init slurm.run($c, ["sinfo", "--noheader"]);
 */
export func run(c as Cluster, argv as list of string) as os.Result {
    return command($c, $argv, "", false);
}

/**
 * Run a command that must succeed and return what it printed.
 *
 * @param c {Cluster} the cluster
 * @param argv {list of string} the program and its arguments
 * @return {string} its standard output
 * @throws {SlurmError} kind "slurm" as `run`, and reason "exit" for a non-zero exit, with the
 *   command, the exit code and the error output
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def parts as string init slurm.output($c, ["sinfo", "--noheader", "--format=%P"]);
 */
export func output(c as Cluster, argv as list of string) as string {
    def r as os.Result init command($c, $argv, "", false);
    if ($r.exitCode != 0) {
        exited($argv, $r);
    }
    return $r.stdout;
}

/**
 * Read the cluster's configuration (`scontrol show config`) and fill in
 * what is left open: `version` always, `format` (`"json"` from Slurm 23.02,
 * else `"parsable"`) and `accounting` (`"no"` when `AccountingStorageType`
 * is `accounting_storage/none`, empty or `(null)`) when they are `""`. Call
 * it once and keep the result; a call that needs a field left open runs
 * it again.
 *
 * @param c {Cluster} the cluster
 * @return {Cluster} the cluster with the fields filled in
 * @throws {SlurmError} kind "slurm": reason "exit" if `scontrol` fails, "data" if the output
 *   holds no `SLURM_VERSION` line or an unknown version
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def c as slurm.Cluster init slurm.detect(slurm.Cluster{});
 *   io.printf("Slurm %s, %s\n", $c.version, $c.format);
 */
export func detect(c as Cluster) as Cluster {
    def settings as map of string to string init configOf(
        output($c, ["scontrol", "show", "config"]));
    if (not maps.has($settings, "SLURM_VERSION")) {
        malformed("scontrol", "no SLURM_VERSION line in the configuration");
    }
    def version as string init $settings["SLURM_VERSION"];
    def m as regex.Match init regex.find(VERSION, $version);
    if ($m.start == -1) {
        malformed("scontrol", "SLURM_VERSION is " + shown($version) + ", not a version");
    }
    def out as Cluster init $c;
    $out.version = $version;
    if ($out.format == "") {
        def major as int init convert.toInt($m.groups[0]);
        def minor as int init convert.toInt($m.groups[1]);
        $out.format = "parsable";
        if ($major > JSON_MAJOR or ($major == JSON_MAJOR and $minor >= JSON_MINOR)) {
            $out.format = "json";
        }
    }
    if ($out.accounting == "") {
        def storage as string init "";
        if (maps.has($settings, "AccountingStorageType")) {
            $storage = $settings["AccountingStorageType"];
        }
        $out.accounting = "yes";
        if (lists.contains(["", "(null)", "accounting_storage/none"], $storage)) {
            $out.accounting = "no";
        }
    }
    return $out;
}

/**
 * The `NAME = value` lines of `scontrol show config`.
 *
 * @param s {string} its output
 * @return {map of string to string} name to value, trimmed; the first of a repeated name
 */
func configOf(s as string) {
    def out as map of string to string init {};
    for (def line in strings.split($s, "\n")) {
        def at as int init strings.indexOf($line, " = ");
        if ($at < 1) {
            continue;
        }
        def name as string init strings.trim($line[..$at]);
        if ($name != "" and not maps.has($out, $name)) {
            $out[$name] = strings.trim($line[$at + 3..]);
        }
    }
    return $out;
}

/**
 * The cluster with format and accounting filled in, running `detect` only
 * when one of them is open.
 *
 * @param c {Cluster} the cluster
 * @return {Cluster} the cluster to use
 * @throws {SlurmError} kind "slurm", as `detect`
 */
func resolved(c as Cluster) {
    checkCluster($c);
    if ($c.format == "" or $c.accounting == "") {
        return detect($c);
    }
    return $c;
}
