# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - files: a workspace on the filesystem the compute nodes share,
# files sent and results fetched by pattern, and the round trip. Over ssh
# through @deckyard/ssh; on this machine with the local `sh`, `mktemp` and
# `tar`. Spliced into slurm.j via include.

/** The most `fetch` takes by default on this machine: 64 MiB. */
export def const DEFAULT_MAX_FETCH as int init 67108864;

/** The most files one local `fetch` writes. */
export def const MAX_FILES as int init 100000;

/** How long `roundTrip` waits for the job by default, in milliseconds: one day. */
export def const DEFAULT_TRIP_TIMEOUT_MS as int init 86400000;

# a workspace `workspace` made on this machine
def const LOCAL_WORKSPACE as string init '^/(.*/)?jennifer-slurm\.[A-Za-z0-9]{10}$';

# a workspace `ssh.workspace` made on a login node
def const REMOTE_WORKSPACE as string init '^/(.*/)?jennifer-ssh\.[A-Za-z0-9]{10}$';

# an environment variable name for a workspace base
def const VARIABLE as string init '^[A-Za-z_][A-Za-z0-9_]*$';

# copy a directory's contents into another (local `upload`); a pipeline
# exits with its last command's code, so the packing `tar` reports its own
# on descriptor 3
def const COPY_SCRIPT as string init 'cd -- "$1" && s=$( { ' +
    '{ tar -cf - . 3>&-; echo "$?" >&3; } | ' +
    '(cd -- "$2" && exec tar -xof - >&2 3>&-); } 3>&1 ) && exit "$s"';

# in a directory, expand each pattern (no field splitting: IFS is empty)
# and pack the names that exist, skipping a name with a `..` component, a
# `.` component the glob made (dash expands `.?` to `..`) or a parent that
# is a symbolic link; nothing to pack writes nothing. With several patterns
# a second pass drops a name that another pattern gave too, or whose
# directory (`.` for all) one did, so no file is in the stream twice: `all`
# and `seen` hold names between `//`, which no name has inside
# (`cleanPattern`). Local `fetch`, the script @deckyard/ssh's download runs
# remotely
def const PACK_SCRIPT as string init 'cd -- "$1" || exit 1; shift; n=$#; all=//; IFS=; ' +
    'for p in "$@"; do for f in $p; do ' +
    'case "/$f/" in */../*) continue ;; esac; ' +
    'case "$f" in "$p") ;; *) case "/$f/" in */./*) continue ;; esac ;; esac; ' +
    'd=$f; while :; do case "$d" in */*) d=${d%/*}; ' +
    'if [ -h "$d" ]; then continue 2; fi ;; *) break ;; esac; done; ' +
    'if [ -e "$f" ] || [ -h "$f" ]; then set -- "$@" "$f"; all="$all${f%/}//"; fi; done; done; ' +
    'shift "$n"; if [ "$n" -gt 1 ]; then n=$#; seen=//; for f in "$@"; do k=${f%/}; ' +
    'case "$seen" in *"//$k//"*) continue ;; esac; ' +
    'case "$all" in *//.//*) [ "$k" = . ] || continue ;; esac; ' +
    'd=$k; while :; do case "$d" in */*) d=${d%/*}; ' +
    'case "$all" in *"//$d//"*) continue 2 ;; esac ;; *) break ;; esac; done; ' +
    'seen="$seen$k//"; set -- "$@" "$f"; done; shift "$n"; fi; ' +
    'if [ "$#" -eq 0 ]; then exit 0; fi; exec tar -cf - -- "$@"';

# how long an undo step in a cancelled task may take at most, in
# milliseconds: five minutes
def const UNDO_WAIT_MS as int init 300000;

/**
 * A directory for one job's files on the filesystem the compute nodes see,
 * made by `workspace` and removed by `cleanup`.
 *
 * @field cluster {Cluster} the cluster it is on
 * @field path {string} its absolute path, ending in `jennifer-slurm.` (this machine) or
 *   `jennifer-ssh.` (over ssh) and ten random characters
 */
export def struct Workspace {
    cluster as Cluster,
    path as string
};

/**
 * What `roundTrip` does. Only `spec` must be named, every other field has
 * a default: `slurm.Trip{spec: $s, results: "results", patterns: ["*.out"]}`
 * puts the workspace under `$TMPDIR`, uploads nothing, waits a day and
 * removes the workspace.
 *
 * @field spec {Spec} the job; its `chdir` defaults to the workspace
 * @field base {string} where the workspace goes: `""` (`$TMPDIR`), `"$NAME"` (a variable such as
 *   `"$SCRATCH"`) or an absolute path
 * @field inputs {string} a local directory whose contents are uploaded, `""` for none
 * @field results {string} the local directory results are fetched into
 * @field patterns {list of string} what to fetch, relative to the workspace (`"*.out"`); empty
 *   for nothing
 * @field timeoutMs {int} how long to wait for the job, 0 for `DEFAULT_TRIP_TIMEOUT_MS`,
 *   `math.MAX_INT` for no limit
 * @field keep {bool} keep the workspace, also after an error, for debugging
 */
export def struct Trip {
    spec as Spec,
    base as string init "",
    inputs as string init "",
    results as string init "",
    patterns as list of string init [],
    timeoutMs as int init 0,
    keep as bool init false
};

/**
 * What a round trip left.
 *
 * @field job {Job} the job
 * @field status {Status} its final state
 * @field files {list of string} the files fetched, relative to the results directory, sorted
 * @field workspace {string} the workspace path when it was kept, else `""`
 */
export def struct Outcome {
    job as Job,
    status as Status,
    files as list of string,
    workspace as string
};

/**
 * Refuse a fetch pattern that is empty, absolute, holds a control
 * character, a `..` segment or a glob that can match `.` or `..`
 * (`ssh.checkPattern`, the check `ssh.download` makes).
 *
 * @param p {string} the pattern
 * @throws {SlurmError} kind "slurm" (reason "input") if it is unusable
 */
func checkPattern(p as string) {
    if ($p == "" or regex.matches(CONTROL, $p)) {
        fail("input", "a fetch pattern is empty or holds a control character: " + shown($p));
    }
    try {
        ssh.checkPattern($p);
    } catch (e) {
        if ($e.kind != "ssh") {
            throw $e;
        }
        def err as ssh.SshError init $e;
        fail("input", "fetch: " + strings.trimPrefix($err.message, "ssh: "));
    }
}

/**
 * A checked pattern without its empty and `.` segments (`./a//b` is `a/b`),
 * so a file has one name whichever pattern gave it. A final `/`, which
 * keeps a glob to directories, stays.
 *
 * @param p {string} the pattern, checked
 * @return {string} the pattern to pack; `"."` for the whole workspace
 */
func cleanPattern(p as string) {
    def out as string init path.clean($p);
    if ($out != "." and strings.endsWith($p, "/")) {
        return $out + "/";
    }
    return $out;
}

/**
 * A local directory path made absolute, refused when empty or holding a
 * control character.
 *
 * @param p {string} the path
 * @param what {string} what it is, for the message
 * @return {string} the absolute path
 * @throws {SlurmError} kind "slurm" (reason "input") if it is unusable
 */
func localDir(p as string, what as string) {
    if ($p == "" or regex.matches(CONTROL, $p)) {
        fail("input", $what + " is empty or holds a control character");
    }
    if (strings.startsWith($p, "/")) {
        return path.clean($p);
    }
    try {
        return path.join(os.cwd(), $p);
    } catch (e) {
        fail(
            "local",
            "no working directory to resolve " + $what + " against: " +
                cleaned($e.message, 200));
    }
}

/**
 * The ssh workspace behind a workspace on a login node.
 *
 * @param ws {Workspace} the workspace
 * @return {ssh.Workspace} the same directory for `@deckyard/ssh`
 */
func remoteOf(ws as Workspace) {
    return ssh.Workspace{host: hostOf($ws.cluster), path: $ws.path};
}

/**
 * Refuse a workspace whose path `workspace` would not have made.
 *
 * @param ws {Workspace} the workspace
 * @throws {SlurmError} kind "slurm" (reason "input") for another path
 */
func checkWorkspace(ws as Workspace) {
    checkCluster($ws.cluster);
    def shape as string init LOCAL_WORKSPACE;
    if ($ws.cluster.backend == "ssh") {
        $shape = REMOTE_WORKSPACE;
    }
    if (not regex.matches($shape, $ws.path) or regex.matches(CONTROL, $ws.path) or
        strings.contains($ws.path, "/../") or strings.contains($ws.path, "/./")) {
        fail("input", "not a workspace path: " + shown($ws.path));
    }
}

/**
 * Make a fresh directory (`mktemp -d`, mode 0700) under a base on the
 * filesystem the compute nodes see: `""` for `$TMPDIR` (else `/tmp`),
 * `"$NAME"` for the directory a variable names (`"$SCRATCH"`), or an
 * absolute path. Over ssh this is `ssh.workspace`, which reads the variable
 * with `printenv` in a non-interactive shell: one set only in a login
 * profile is not seen there, so pass the path.
 *
 * @param c {Cluster} the cluster
 * @param base {string} `""`, `"$NAME"` or an absolute path
 * @return {Workspace} the workspace
 * @throws {SlurmError} kind "slurm": reason "input" for a refused base or an unset variable here,
 *   "exit" if `mktemp` fails, "data" if it printed something else than such a directory
 * @throws {ssh.SshError} kind "ssh", unchanged (also for an unset variable on the login node)
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def ws as slurm.Workspace init slurm.workspace($c, "$SCRATCH");
 *   defer slurm.cleanup($ws);
 */
export func workspace(c as Cluster, base as string) as Workspace {
    checkCluster($c);
    if ($c.backend == "ssh") {
        def made as ssh.Workspace init ssh.workspace(hostOf($c), $base);
        return Workspace{cluster: $c, path: $made.path};
    }
    def dir as string init $base;
    if ($base == "") {
        $dir = os.getEnv("TMPDIR");
        if ($dir == "") {
            $dir = "/tmp";
        }
    } elseif (strings.startsWith($base, "$")) {
        def name as string init $base[1..];
        if (not regex.matches(VARIABLE, $name)) {
            fail("input", "a workspace base variable is $ and a name, got " + shown($base));
        }
        $dir = os.getEnv($name);
        if ($dir == "") {
            fail("input", "the variable " + $name + " is not set");
        }
    }
    if (not strings.startsWith($dir, "/") or regex.matches(CONTROL, $dir)) {
        fail("input", "a workspace base is \"\", $NAME or an absolute path, got " + shown($dir));
    }
    def argv as list of string init ["mktemp", "-d", $dir + "/jennifer-slurm.XXXXXXXXXX"];
    def made as string init strings.trim(output($c, $argv));
    def ws as Workspace init Workspace{cluster: $c, path: $made};
    try {
        checkWorkspace($ws);
    } catch (e) {
        malformed("mktemp", "printed " + shown($made) + ", not a jennifer-slurm directory");
    }
    return $ws;
}

/**
 * Send a local directory's contents into the workspace: one tar stream
 * through one connection over ssh (`ssh.upload`), `tar` piped into `tar`
 * here.
 *
 * @param ws {Workspace} the workspace
 * @param dir {string} the local directory
 * @return {null} nothing
 * @throws {SlurmError} kind "slurm": reason "input" for a refused workspace or a missing
 *   directory, "exit" if the local `tar` fails
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" past the transfer deadline
 * @example
 *   slurm.upload($ws, "inputs");
 */
export func upload(ws as Workspace, dir as string) as null {
    checkWorkspace($ws);
    def from as string init localDir($dir, "the upload directory");
    if (not fs.isDir($from)) {
        fail("input", "the upload directory " + shown($dir) + " is not a directory");
    }
    if ($ws.cluster.backend == "ssh") {
        ssh.upload(hostOf($ws.cluster), $from, $ws.path);
        return;
    }
    def argv as list of string init ["sh", "-c", COPY_SCRIPT, "sh", $from, $ws.path];
    def none as bytes;
    def r as os.BytesResult init localRun(
        $argv,
        $none,
        orDefault($ws.cluster.timeoutMs, DEFAULT_TRANSFER_TIMEOUT_MS),
        capOf($ws.cluster.maxOutput, DEFAULT_MAX_OUTPUT));
    if ($r.exitCode != 0) {
        exited(
            ["tar"],
            os.Result{
                exitCode: $r.exitCode,
                stdout: "",
                stderr: text($r.stderr, "error output", "tar")
            });
    }
}

/**
 * Fetch the workspace's files that match patterns (shell globs relative to
 * it; `"."` for everything) into a local directory, as one tar stream:
 * `ssh.download` over ssh, the local `tar` here, unpacked by the `archive`
 * library either way, which refuses absolute names, `..` and links. A
 * pattern that matches nothing is skipped, a file several patterns match is
 * fetched once. Capped at the cluster's `maxFetch`.
 *
 * @param ws {Workspace} the workspace
 * @param dir {string} the local directory (created with its parents)
 * @param patterns {list of string} what to fetch
 * @return {list of string} the files written, relative to the directory, sorted
 * @throws {SlurmError} kind "slurm": reason "input" for a refused pattern or an empty list, "exit"
 *   if the local `tar` fails, "data" for a stream with a link or an unusable name
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" past the transfer deadline, kind "limit" past the cap
 * @example
 *   def got as list of string init slurm.fetch($ws, "results", ["*.out", "*.csv"]);
 */
export func fetch(ws as Workspace, dir as string, patterns as list of string) as list of string {
    checkWorkspace($ws);
    def target as string init localDir($dir, "the fetch directory");
    if (len($patterns) == 0) {
        fail("input", "fetch needs at least one pattern (\".\" for the whole workspace)");
    }
    def wanted as list of string init [];
    for (def p in $patterns) {
        checkPattern($p);
        $wanted[] = cleanPattern($p);
    }
    def most as int init capOf($ws.cluster.maxFetch, DEFAULT_MAX_FETCH);
    if ($ws.cluster.backend == "ssh") {
        def h as ssh.Host init hostOf($ws.cluster);
        $h.maxFetch = $most;
        return ssh.download($h, $ws.path, $target, $patterns);
    }
    def argv as list of string init lists.concat(
        ["sh", "-c", PACK_SCRIPT, "sh", $ws.path],
        $wanted);
    def none as bytes;
    def r as os.BytesResult init localRun(
        $argv,
        $none,
        orDefault($ws.cluster.timeoutMs, DEFAULT_TRANSFER_TIMEOUT_MS),
        $most);
    if ($r.exitCode != 0) {
        exited(
            ["tar"],
            os.Result{
                exitCode: $r.exitCode,
                stdout: "",
                stderr: text($r.stderr, "error output", "tar")
            });
    }
    if (len($r.stdout) == 0) {
        return [];
    }
    return unpackInto($r.stdout, $target, $most);
}

/**
 * Unpack a tar stream and write its regular files under a directory. An
 * error or a cancelled task removes the files this call wrote.
 *
 * @param stream {bytes} the tar stream
 * @param target {string} the local directory, absolute
 * @param most {int} the cap on the whole and on each member
 * @return {list of string} the files written, relative to the directory, sorted
 * @throws {SlurmError} kind "slurm" (reason "data") for a stream that is not tar, holds a link or
 *   a name with a control character
 * @throws {Error} kind "limit" past the cap or `MAX_FILES`
 */
func unpackInto(stream as bytes, target as string, most as int) {
    def entries as list of archive.Entry;
    try {
        $entries = archive.unpack(
            "tar",
            $stream,
            archive.UnpackOptions{
                maxTotalBytes: $most,
                maxEntryBytes: $most,
                maxEntries: MAX_FILES,
                skipSpecial: false
            });
    } catch (e) {
        if ($e.kind == "limit") {
            throw Error{kind: "limit", message: "slurm: fetch: " + $e.message};
        }
        malformed("tar", "unusable tar stream: " + cleaned($e.message, 300));
    }
    def names as list of string init [];
    def written as list of string init [];
    try {
        fs.mkdirAll($target);
        for (def e in $entries) {
            def name as string init $e.name;
            while (strings.startsWith($name, "./")) {
                $name = $name[2..];
            }
            if ($name == "" or strings.endsWith($name, "/")) {
                continue;
            }
            if (regex.matches(CONTROL, $name)) {
                malformed("tar", "a file name holds a control character: " + shown($name));
            }
            def dest as string init path.join($target, $name);
            fs.mkdirAll(path.dir($dest));
            # a file already there is not this call's until it is overwritten
            def fresh as bool init not fs.exists($dest);
            if ($fresh) {
                $written[] = $dest;
            }
            fs.writeBytes($dest, $e.data);
            if (not $fresh) {
                $written[] = $dest;
            }
            fs.chmod($dest, ($e.mode & 0o777) | 0o600);
            $names[] = $name;
        }
    } catch (e) {
        undoFetch($written);
        if ($e.kind == "slurm" or $e.kind == "cancelled") {
            throw $e;
        }
        fail(
            "local",
            "fetch: cannot write under " + shown($target) + ": " +
                cleaned($e.message, 200) + "; the files written were removed");
    }
    return lists.sort($names);
}

/**
 * Remove the files a failed fetch wrote. A deferred call, so that it
 * completes in a cancelled task, whose loops throw elsewhere.
 *
 * @param files {list of string} the files
 */
func undoFetch(files as list of string) {
    defer removeFiles($files);
}

/**
 * Remove local files, ignoring errors.
 *
 * @param files {list of string} the files
 */
func removeFiles(files as list of string) {
    for (def f in $files) {
        removeQuietly($f);
    }
}

/**
 * Remove a local file, ignoring errors: the cleanup of a partial fetch.
 *
 * @param p {string} the file
 */
func removeQuietly(p as string) {
    try {
        fs.remove($p);
    } catch (e) {
        return;
    }
}

/**
 * Remove a workspace and everything in it. Only a path shaped like one
 * `workspace` made is accepted; one that is gone already is no error.
 *
 * @param ws {Workspace} the workspace
 * @return {null} nothing
 * @throws {SlurmError} kind "slurm" (reason "input") for a path `workspace` would not have made
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout", as `run`
 */
export func cleanup(ws as Workspace) as null {
    checkWorkspace($ws);
    if ($ws.cluster.backend == "ssh") {
        ssh.cleanup(remoteOf($ws));
        return;
    }
    try {
        if (fs.exists($ws.path)) {
            fs.removeAll($ws.path);
        }
    } catch (e) {
        fail(
            "local",
            "cannot remove the workspace " + shown($ws.path) + ": " +
                cleaned($e.message, 200));
    }
}

/**
 * Refuse a trip with an unusable field before anything runs.
 *
 * @param t {Trip} the trip
 * @throws {SlurmError} kind "slurm" (reason "input") for a refused field
 */
func checkTrip(t as Trip) {
    render($t.spec);
    for (def p in $t.patterns) {
        checkPattern($p);
    }
    if (len($t.patterns) > 0) {
        localDir($t.results, "the results directory");
    }
    if ($t.inputs != "" and not fs.isDir(localDir($t.inputs, "the inputs directory"))) {
        fail("input", "the inputs directory " + shown($t.inputs) + " is not a directory");
    }
    if ($t.timeoutMs < 0) {
        fail("input", "a trip's timeout is negative: " + convert.toString($t.timeoutMs));
    }
}

/**
 * Cancel a job, ignoring any error: the undo step of `roundTrip`. In a
 * cancelled task it runs shielded (`shielded`), so `scancel` still runs.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 */
func stopQuietly(c as Cluster, j as Job) {
    if (task.cancelled()) {
        def latch as os.Process;
        try {
            $latch = latchFor($c);
        } catch (e) {
            return;
        }
        def t as task of null init spawn {
            return stopAndRelease($c, $j, $latch);
        };
        shielded($t, $latch);
        return;
    }
    try {
        cancel($c, $j);
    } catch (e) {
        return;
    }
}

/**
 * `stopQuietly`'s work in a task of its own: cancel, then end the latch.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @param latch {os.Process} the process the cancelled task waits on
 * @return {null} nothing
 */
func stopAndRelease(c as Cluster, j as Job, latch as os.Process) as null {
    try {
        cancel($c, $j);
    } catch (e) {
        endLatch($latch);
        return;
    }
    endLatch($latch);
}

/**
 * Remove a workspace unless it is kept, ignoring any error: the undo step of
 * `roundTrip`, shielded in a cancelled task as `stopQuietly` is.
 *
 * @param ws {Workspace} the workspace
 * @param keep {bool} whether to keep it
 */
func discardQuietly(ws as Workspace, keep as bool) {
    if ($keep) {
        return;
    }
    if (task.cancelled()) {
        def latch as os.Process;
        try {
            $latch = latchFor($ws.cluster);
        } catch (e) {
            return;
        }
        def t as task of null init spawn {
            return discardAndRelease($ws, $latch);
        };
        shielded($t, $latch);
        return;
    }
    try {
        cleanup($ws);
    } catch (e) {
        return;
    }
}

/**
 * `discardQuietly`'s work in a task of its own: clean up, then end the
 * latch.
 *
 * @param ws {Workspace} the workspace
 * @param latch {os.Process} the process the cancelled task waits on
 * @return {null} nothing
 */
func discardAndRelease(ws as Workspace, latch as os.Process) as null {
    try {
        cleanup($ws);
    } catch (e) {
        endLatch($latch);
        return;
    }
    endLatch($latch);
}

/**
 * Close a master, ignoring any error: the undo step of `roundTrip`,
 * shielded in a cancelled task as `stopQuietly` is.
 *
 * @param c {Cluster} the cluster the master is for
 * @param m {ssh.Master} the master
 */
func closeQuietly(c as Cluster, m as ssh.Master) {
    if (task.cancelled()) {
        def latch as os.Process;
        try {
            $latch = latchFor($c);
        } catch (e) {
            return;
        }
        def t as task of null init spawn {
            return closeAndRelease($m, $latch);
        };
        shielded($t, $latch);
        return;
    }
    try {
        ssh.closeMaster($m);
    } catch (e) {
        return;
    }
}

/**
 * `closeQuietly`'s work in a task of its own: close, then end the latch.
 *
 * @param m {ssh.Master} the master
 * @param latch {os.Process} the process the cancelled task waits on
 * @return {null} nothing
 */
func closeAndRelease(m as ssh.Master, latch as os.Process) as null {
    try {
        ssh.closeMaster($m);
    } catch (e) {
        endLatch($latch);
        return;
    }
    endLatch($latch);
}

/**
 * How long a shielded undo step may take: the cluster's command deadline and
 * five seconds, at most `UNDO_WAIT_MS`, rounded up to whole seconds, since a
 * POSIX `sleep` takes no fraction.
 *
 * @param c {Cluster} the cluster
 * @return {int} the seconds
 */
func latchSeconds(c as Cluster) as int {
    def ms as int init math.min(commandTimeout($c), UNDO_WAIT_MS - 5000) + 5000;
    return ($ms + 999) // 1000;
}

/**
 * The latch of a shielded undo step: a `sleep` as long as the step may
 * take (`latchSeconds`), which the step kills when it is done.
 *
 * @param c {Cluster} the cluster
 * @return {os.Process} the running `sleep`
 */
func latchFor(c as Cluster) {
    return os.spawn(["sleep", convert.toString(latchSeconds($c))]);
}

/**
 * Wait for an undo step that runs in a task of its own, from a task that is
 * cancelled: every loop, sleep and task wait there throws at once, but
 * `os.waitBytes` on the latch blocks until the step kills it or its time
 * runs out. The step's task is then let go.
 *
 * @param t {task of null} the step
 * @param latch {os.Process} its latch
 */
func shielded(t as task of null, latch as os.Process) {
    try {
        os.waitBytes($latch);
        os.release($latch);
    } catch (e) {
        task.discard($t);
        return;
    }
    task.discard($t);
}

/**
 * End a latch, ignoring errors.
 *
 * @param latch {os.Process} the latch
 */
func endLatch(latch as os.Process) {
    try {
        os.signal($latch, "kill");
    } catch (e) {
        return;
    }
}

/**
 * The round trip on a cluster that is connected.
 *
 * @param c {Cluster} the cluster
 * @param t {Trip} the trip, checked
 * @return {Outcome} what it left
 * @throws {SlurmError} kind "slurm", as `roundTrip`
 */
func journey(c as Cluster, t as Trip) {
    def rc as Cluster init resolved($c);
    def ws as Workspace init workspace($rc, $t.base);
    errdefer discardQuietly($ws, $t.keep);
    if ($t.inputs != "") {
        upload($ws, $t.inputs);
    }
    def s as Spec init $t.spec;
    if ($s.chdir == "") {
        $s.chdir = $ws.path;
    }
    def submittedJob as Job init submit($rc, $s);
    errdefer stopQuietly($rc, $submittedJob);
    def st as Status init wait(
        $rc,
        $submittedJob,
        orDefault($t.timeoutMs, DEFAULT_TRIP_TIMEOUT_MS));
    def files as list of string init [];
    if (len($t.patterns) > 0) {
        $files = fetch($ws, $t.results, $t.patterns);
    }
    def kept as string init "";
    if ($t.keep) {
        $kept = $ws.path;
    } else {
        cleanup($ws);
    }
    return Outcome{job: $submittedJob, status: $st, files: $files, workspace: $kept};
}

/**
 * One call for a whole job: connect (over ssh, a ControlMaster unless the
 * host has a socket already), detect, make a workspace, upload the inputs,
 * submit with the workspace as working directory, wait, fetch the results
 * by pattern, remove the workspace and close the master. On any error,
 * also a timeout, the job is cancelled and the workspace removed (unless
 * `keep`) before the error passes on. A job that ends Failed is no error:
 * `succeeded` tells.
 *
 * @param c {Cluster} the cluster
 * @param t {Trip} what to do
 * @return {Outcome} the job, its final state, the files fetched and the kept workspace
 * @throws {SlurmError} kind "slurm", as the steps
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" when the job has not ended in time, kind "limit" past a cap
 * @example
 *   def t as slurm.Trip init slurm.Trip{
 *       spec: $s,
 *       inputs: "inputs",
 *       results: "results",
 *       patterns: ["*.out"]
 *   };
 *   def out as slurm.Outcome init slurm.roundTrip($c, $t);
 *   io.printf("%s, %d files\n", $out.status.stateName, len($out.files));
 */
export func roundTrip(c as Cluster, t as Trip) as Outcome {
    checkCluster($c);
    checkTrip($t);
    if ($c.backend == "ssh" and $c.host.control == "") {
        def m as ssh.Master init ssh.openMaster(hostOf($c), false);
        errdefer closeQuietly($c, $m);
        def through as Cluster init $c;
        $through.host.control = $m.socket;
        def out as Outcome init journey($through, $t);
        ssh.closeMaster($m);
        return $out;
    }
    return journey($c, $t);
}
