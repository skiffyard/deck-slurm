# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - white-box tests for the files topic: workspaces, upload, fetch
# and the round trip, on this machine and through the fake ssh (which runs
# the remote side here). Spliced into slurm_test.j via include.

/**
 * A tree of inputs: `in.txt`, `with space.txt`, `sub/deep.txt`.
 *
 * @param d {string} the directory to make it in
 * @return {string} the tree's path
 */
func inputTree(d as string) {
    def t as string init $d + "/inputs";
    fs.mkdirAll($t + "/sub");
    fs.writeString($t + "/in.txt", "input\n");
    fs.writeString($t + "/with space.txt", "spaced\n");
    fs.writeString($t + "/sub/deep.txt", "deep\n");
    return $t;
}

/**
 * The fakes' directory as `$TMPDIR`, so workspaces go there; the old value
 * comes back with `restoreTmp`.
 *
 * @param d {string} the fakes' directory
 * @return {string} the previous `$TMPDIR`
 */
func tmpInto(d as string) {
    def old as string init os.getEnv("TMPDIR");
    fs.mkdirAll($d + "/tmp");
    os.setEnv("TMPDIR", $d + "/tmp");
    return $old;
}

/**
 * Put `$TMPDIR` back.
 *
 * @param old {string} the value `tmpInto` returned
 */
func restoreTmp(old as string) {
    if ($old == "") {
        os.unsetEnv("TMPDIR");
    } else {
        os.setEnv("TMPDIR", $old);
    }
}

/**
 * The workspaces left under a directory.
 *
 * @param dir {string} the directory
 * @return {list of string} the names that start with `jennifer-`
 */
func leftIn(dir as string) {
    def out as list of string init [];
    for (def name in fs.list($dir)) {
        if (strings.startsWith($name, "jennifer-")) {
            $out[] = $name;
        }
    }
    return $out;
}

# --- workspaces ----------------------------------------------------------------

func testLocalWorkspaceUnderTmpdir() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def old as string init tmpInto($d);
    defer restoreTmp($old);
    def ws as Workspace init workspace(Cluster{}, "");
    testing.assertTrue(strings.startsWith($ws.path, $d + "/tmp/jennifer-slurm."));
    testing.assertTrue(regex.matches(LOCAL_WORKSPACE, $ws.path));
    testing.assertTrue(fs.isDir($ws.path));
    testing.assertEqual(fs.stat($ws.path).mode & 0o777, 0o700);
    cleanup($ws);
    testing.assertFalse(fs.exists($ws.path));
    cleanup($ws);
}

func testLocalWorkspaceUnderAVariableOrAPath() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.mkdir($d + "/scratch");
    os.setEnv("SLURM_TEST_SCRATCH", $d + "/scratch");
    defer os.unsetEnv("SLURM_TEST_SCRATCH");
    def ws as Workspace init workspace(Cluster{}, "$SLURM_TEST_SCRATCH");
    testing.assertTrue(strings.startsWith($ws.path, $d + "/scratch/jennifer-slurm."));
    def other as Workspace init workspace(Cluster{}, $d);
    testing.assertTrue(strings.startsWith($other.path, $d + "/jennifer-slurm."));
}

func testLocalWorkspaceRefusesBadBases() {
    os.unsetEnv("SLURM_TEST_UNSET");
    for (def base in ["relative", "$", "$1X", "$A-B", "$SLURM_TEST_UNSET", "~/x"]) {
        try {
            workspace(Cluster{}, $base);
            missed("workspace took the base " + $base);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testLocalWorkspaceFailsWithMktemp() {
    try {
        workspace(Cluster{}, "/nonexistent-slurm-test-dir");
        missed("mktemp made a directory under a missing base");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "mktemp");
    }
}

func testCleanupRefusesPathsWorkspaceWouldNotMake() {
    for (def p in [
        "/tmp",
        "/",
        "relative/jennifer-slurm.abcdefghij",
        "/tmp/jennifer-slurm.short",
        "/tmp/jennifer-ssh.abcdefghij",
        "/tmp/../etc/jennifer-slurm.abcdefghij",
        "/tmp/x\n/jennifer-slurm.abcdefghij"
    ]) {
        try {
            cleanup(Workspace{cluster: Cluster{}, path: $p});
            missed("cleanup took " + $p);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    try {
        cleanup(Workspace{cluster: fakeRemote(), path: "/tmp/jennifer-slurm.abcdefghij"});
        missed("a remote cleanup took a local name");
    } catch (e) {
        assertSlurm($e, "input");
    }
}

func testRemoteWorkspaceGoesThroughSsh() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(fakeRemote(), $d);
    testing.assertTrue(strings.startsWith($ws.path, $d + "/jennifer-ssh."));
    testing.assertTrue(fs.isDir($ws.path));
    testing.assertEqual(remoteOf($ws).path, $ws.path);
    testing.assertEqual(remoteOf($ws).host.destination, "ada@login.example.org");
    cleanup($ws);
    testing.assertFalse(fs.exists($ws.path));
    testing.assertEqual(len(callsIn($d, "ssh.log")), 2);
}

# --- upload and fetch ------------------------------------------------------------

func testLocalUploadAndFetch() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(Cluster{}, $d);
    upload($ws, inputTree($d));
    testing.assertEqual(fs.readString($ws.path + "/with space.txt"), "spaced\n");
    testing.assertEqual(fs.readString($ws.path + "/sub/deep.txt"), "deep\n");
    fs.writeString($ws.path + "/a.out", "A\n");
    fs.writeString($ws.path + "/b.out", "B\n");
    def got as list of string init fetch($ws, $d + "/results", ["*.out", "sub/*.txt", "none*"]);
    testing.assertEqual($got, ["a.out", "b.out", "sub/deep.txt"]);
    testing.assertEqual(fs.readString($d + "/results/b.out"), "B\n");
    testing.assertEqual(fetch($ws, $d + "/results", ["nothing-*"]), []);
    def all as list of string init fetch($ws, $d + "/all", ["."]);
    testing.assertTrue(lists.contains($all, "with space.txt"));
}

func testRemoteUploadAndFetch() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(fakeRemote(), $d);
    upload($ws, inputTree($d));
    testing.assertEqual(fs.readString($ws.path + "/in.txt"), "input\n");
    fs.writeString($ws.path + "/r.csv", "1,2\n");
    testing.assertEqual(
        fetch($ws, $d + "/results", ["*.csv", "with space.txt"]),
        ["r.csv", "with space.txt"]);
    testing.assertEqual(fs.readString($d + "/results/r.csv"), "1,2\n");
}

func testFetchRefusesBadPatterns() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(Cluster{}, $d);
    for (def patterns in [[], [""], ["/etc/passwd"], ["../x"], ["a/../../b"], ["a\nb"]]) {
        try {
            fetch($ws, $d + "/results", $patterns);
            missed("fetch took a bad pattern");
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testLocalFetchRefusesLinksAndKeepsTheCap() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(Cluster{}, $d);
    fs.symlink("/etc/passwd", $ws.path + "/link.out");
    try {
        fetch($ws, $d + "/results", ["*.out"]);
        missed("a link was fetched");
    } catch (e) {
        assertSlurm($e, "data");
    }
    fs.remove($ws.path + "/link.out");
    fs.writeString($ws.path + "/big.out", strings.replicate("x", 5000));
    $ws.cluster.maxFetch = 1000;
    try {
        fetch($ws, $d + "/results", ["*.out"]);
        missed("5000 bytes passed a 1000-byte cap");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        # the stream stopped while tar wrote it, before anything was unpacked
        testing.assertEqual($e.message, "slurm: sh: output passed the 1000-byte cap, stopped");
    }
}

func testRemoteFetchKeepsTheCap() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(fakeRemote(), $d);
    fs.writeString($ws.path + "/big.out", strings.replicate("x", 5000));
    $ws.cluster.maxFetch = 1000;
    try {
        fetch($ws, $d + "/results", ["*.out"]);
        missed("5000 bytes passed a 1000-byte cap");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
    }
}

func testUploadRefusesAMissingDirectory() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def ws as Workspace init workspace(Cluster{}, $d);
    for (def dir in ["", $d + "/missing"]) {
        try {
            upload($ws, $dir);
            missed("upload took " + $dir);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

# --- the round trip ----------------------------------------------------------------

/**
 * The fakes set up for a round trip that runs: `sbatch` runs the script in
 * its working directory and answers job 42; `squeue` and `sacct` report it
 * with the state given.
 *
 * @param d {string} the fakes' directory
 * @param state {string} the state `squeue` reports
 * @param record {string} the `sacct` line
 */
func tripFakes(d as string, state as string, record as string) {
    fs.writeString($d + "/sbatch.run", "");
    answer($d, "sbatch", "42\n", "", 0);
    answer($d, "squeue", "42|" + $state + "|None|debug|slurm|t\n", "", 0);
    answer($d, "sacct", $record, "", 0);
    answer($d, "scancel", "", "", 0);
}

/**
 * A trip that copies its input into a result file.
 *
 * @param d {string} the fakes' directory
 * @return {Trip} the trip, with the workspace under `d`
 */
func copyTrip(d as string) {
    def t as Trip init Trip{
        spec: Spec{script: "cat in.txt > result.txt\n"},
        results: $d + "/results",
        patterns: ["result.txt", "slurm-*.out"]
    };
    $t.base = $d;
    $t.inputs = inputTree($d);
    $t.timeoutMs = 30000;
    return $t;
}

func testTripDefaults() {
    def t as Trip init Trip{spec: Spec{script: "true\n"}, results: "out", patterns: ["*.out"]};
    testing.assertEqual($t.base, "");
    testing.assertEqual($t.inputs, "");
    testing.assertEqual($t.results, "out");
    testing.assertEqual($t.patterns, ["*.out"]);
    testing.assertEqual($t.timeoutMs, 0);
    testing.assertFalse($t.keep);
}

func testRoundTripLocal() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "COMPLETED", "42|COMPLETED|0:0|None|debug|slurm|t\n");
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 10;
    def out as Outcome init roundTrip($c, copyTrip($d));
    testing.assertEqual($out.job.id, 42);
    testing.assertTrue(succeeded($out.status));
    testing.assertEqual($out.files, ["result.txt", "slurm-42.out"]);
    testing.assertEqual(fs.readString($d + "/results/result.txt"), "input\n");
    testing.assertEqual($out.workspace, "");
    testing.assertEqual(leftIn($d), []);
    testing.assertEqual(commandsRun($d), ["sbatch", "squeue", "sacct"]);
    def script as string init fs.readString($d + "/sbatch.1.stdin");
    testing.assertTrue(regex.matches(
        '(?m)^#SBATCH --chdir=' + regex.escape($d) +
            '/jennifer-slurm\.[A-Za-z0-9]{10}$',
        $script));
}

func testRoundTripKeepsTheWorkspaceOnRequest() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "COMPLETED", "42|COMPLETED|0:0|None|debug|slurm|t\n");
    def t as Trip init copyTrip($d);
    $t.keep = true;
    def out as Outcome init roundTrip(fakeLocal("parsable", "yes"), $t);
    testing.assertTrue(fs.isFile($out.workspace + "/result.txt"));
    testing.assertEqual(len(leftIn($d)), 1);
}

func testRoundTripReturnsAFailedJob() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "FAILED", "42|FAILED|3:0|None|debug|slurm|t\n");
    def out as Outcome init roundTrip(fakeLocal("parsable", "yes"), copyTrip($d));
    testing.assertFalse(succeeded($out.status));
    testing.assertEqual($out.status.exitCode, 3);
    testing.assertEqual($out.files, ["result.txt", "slurm-42.out"]);
    testing.assertEqual(leftIn($d), []);
}

func testRoundTripCancelsAndCleansUpOnError() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "RUNNING", "");
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 20;
    def t as Trip init copyTrip($d);
    $t.timeoutMs = 200;
    try {
        roundTrip($c, $t);
        missed("a job that never ends finished its trip");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
    }
    def last as list of string init calls($d)[len(calls($d)) - 1];
    testing.assertEqual($last, ["scancel", "42"]);
    testing.assertEqual(leftIn($d), []);
}

func testRoundTripKeepsTheJobAfterAFailedPoll() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "COMPLETED", "42|COMPLETED|0:0|None|debug|slurm|t\n");
    answerCall($d, "squeue", 1, "", 1);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 10;
    def out as Outcome init roundTrip($c, copyTrip($d));
    testing.assertTrue(succeeded($out.status));
    testing.assertEqual($out.files, ["result.txt", "slurm-42.out"]);
    testing.assertEqual(commandsRun($d), ["sbatch", "squeue", "squeue", "sacct"]);
}

func testRoundTripKeepsTheWorkspaceAfterAnErrorOnRequest() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "RUNNING", "");
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 20;
    def t as Trip init copyTrip($d);
    $t.timeoutMs = 200;
    $t.keep = true;
    try {
        roundTrip($c, $t);
        missed("a job that never ends finished its trip");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
    }
    testing.assertTrue(lists.contains(commandsRun($d), "scancel"));
    testing.assertEqual(len(leftIn($d)), 1);
}

func testRoundTripCleansUpWhenSbatchRefuses() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "", "sbatch: error: invalid partition specified: nope\n", 1);
    try {
        roundTrip(fakeLocal("parsable", "yes"), copyTrip($d));
        missed("a refused job finished its trip");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "sbatch");
    }
    testing.assertEqual(commandsRun($d), ["sbatch"]);
    testing.assertEqual(leftIn($d), []);
}

func testRoundTripChecksTheTripFirst() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def bad as list of Trip init [];
    def t as Trip init copyTrip($d);
    $t.patterns = ["../x"];
    $bad[] = $t;
    $t = copyTrip($d);
    $t.inputs = $d + "/missing";
    $bad[] = $t;
    $t = copyTrip($d);
    $t.timeoutMs = -1;
    $bad[] = $t;
    $t = copyTrip($d);
    $t.spec.partition = "a b";
    $bad[] = $t;
    $t = copyTrip($d);
    $t.results = "";
    $bad[] = $t;
    for (def b in $bad) {
        try {
            roundTrip(fakeLocal("parsable", "yes"), $b);
            missed("a bad trip ran");
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    testing.assertEqual(len(calls($d)), 0);
    testing.assertEqual(leftIn($d), []);
}

func testRoundTripOverSshOpensAndClosesAMaster() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "COMPLETED", "42|COMPLETED|0:0|None|debug|slurm|t\n");
    def c as Cluster init fakeRemote();
    $c.format = "parsable";
    $c.pollMs = 10;
    def out as Outcome init roundTrip($c, copyTrip($d));
    testing.assertTrue(succeeded($out.status));
    testing.assertEqual($out.files, ["result.txt", "slurm-42.out"]);
    testing.assertEqual(leftIn($d), []);
    def sent as list of list of string init callsIn($d, "ssh.log");
    testing.assertTrue(lists.contains($sent[0], "-N"));
    def last as list of string init $sent[len($sent) - 1];
    testing.assertTrue(lists.contains($last, "-O"));
    testing.assertTrue(lists.contains($last, "exit"));
    for (def i in 1..len($sent)) {
        testing.assertTrue(lists.contains($sent[$i], "ControlMaster=no"));
    }
}

func testRoundTripOverSshClosesTheMasterOnError() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "", "sbatch: error: nope\n", 1);
    def c as Cluster init fakeRemote();
    $c.format = "parsable";
    try {
        roundTrip($c, copyTrip($d));
        missed("a refused job finished its trip");
    } catch (e) {
        assertSlurm($e, "exit");
    }
    def sent as list of list of string init callsIn($d, "ssh.log");
    def last as list of string init $sent[len($sent) - 1];
    testing.assertTrue(lists.contains($last, "-O"));
    testing.assertTrue(lists.contains($last, "exit"));
    testing.assertEqual(leftIn($d), []);
}

func testRoundTripOverSshUsesTheCallersMaster() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    tripFakes($d, "COMPLETED", "42|COMPLETED|0:0|None|debug|slurm|t\n");
    def m as ssh.Master init ssh.openMaster(ssh.Host{destination: "ada@login.example.org"}, false);
    def c as Cluster init Cluster{backend: "ssh", host: $m.host};
    $c.format = "parsable";
    $c.accounting = "yes";
    $c.pollMs = 10;
    def before as int init len(callsIn($d, "ssh.log"));
    roundTrip($c, copyTrip($d));
    for (def call in callsIn($d, "ssh.log")[$before..]) {
        testing.assertFalse(lists.contains($call, "-N"));
        testing.assertFalse(lists.contains($call, "-O"));
    }
    testing.assertTrue(ssh.checkMaster($m.host));
    ssh.closeMaster($m);
}

# --- staying inside the workspace, the cancelled round trip ------------------

func testTheLatchWaitsWholeSeconds() {
    testing.assertEqual(latchSeconds(Cluster{timeoutMs: 60000}), 65);
    testing.assertEqual(latchSeconds(Cluster{timeoutMs: 60001}), 66);
    testing.assertEqual(latchSeconds(Cluster{timeoutMs: 1}), 6);
    testing.assertEqual(latchSeconds(Cluster{timeoutMs: 900000}), 300);
}

func testFetchRefusesGlobsThatMatchDots() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    for (def c in [Cluster{}, fakeRemote()]) {
        def ws as Workspace init workspace($c, $d);
        for (def p in [".?", ".*", ".?/.?/etc/hostname", "sub/.?", ".[.]", "[.][.]"]) {
            try {
                fetch($ws, $d + "/results", [$p]);
                missed("fetch took " + $p);
            } catch (e) {
                assertSlurm($e, "input");
            }
        }
        cleanup($ws);
    }
    testing.assertFalse(fs.exists($d + "/results"));
}

func testLocalPackScriptSkipsNamesOutsideTheWorkspace() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.mkdirAll($d + "/ws/run");
    fs.mkdirAll($d + "/ws/other");
    fs.mkdirAll($d + "/outside");
    fs.writeString($d + "/ws/run/ok.txt", "ok\n");
    fs.writeString($d + "/ws/other/x.txt", "another workspace\n");
    fs.writeString($d + "/outside/key", "key\n");
    fs.symlink($d + "/outside", $d + "/ws/run/link");
    # what a shell that expands `.?` to `..` (dash) hands the script
    def r as os.BytesResult init os.runBytes([
        "sh",
        "-c",
        PACK_SCRIPT,
        "sh",
        $d + "/ws/run",
        "../other",
        "./../other/x.txt",
        "link/key",
        "ok.txt"
    ]);
    testing.assertEqual($r.exitCode, 0);
    def names as list of string init [];
    for (def e in archive.unpack("tar", $r.stdout)) {
        $names[] = $e.name;
    }
    testing.assertEqual($names, ["ok.txt"]);
}

func testFetchTakesMaxIntAsTheLargestCap() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    for (def c in [Cluster{}, fakeRemote()]) {
        def ws as Workspace init workspace($c, $d);
        fs.writeString($ws.path + "/a.out", "A\n");
        $ws.cluster.maxFetch = math.MAX_INT;
        $ws.cluster.maxOutput = math.MAX_INT;
        testing.assertEqual(fetch($ws, $d + "/r-" + $c.backend, ["*.out"]), ["a.out"]);
        cleanup($ws);
    }
}

func testCancellingARoundTripCancelsTheJob() {
    for (def c in [fakeLocal("parsable", "yes"), fakeRemote()]) {
        def d as string init fakeDir();
        # submitted, then running until the task is cancelled
        answer($d, "sbatch", "42\n", "", 0);
        answer($d, "squeue", "42|RUNNING|None|debug|slurm|t\n", "", 0);
        answer($d, "scancel", "", "", 0);
        def t as Trip init copyTrip($d);
        $t.patterns = [];
        def rc as Cluster init $c;
        $rc.format = "parsable";
        $rc.pollMs = 50;
        $rc.maxPollMs = 50;
        def trip as task of Outcome init spawn {
            return roundTrip($rc, $t);
        };
        time.sleep(time.fromMilliseconds(800));
        task.cancel($trip);
        try {
            task.wait($trip);
            missed("a cancelled round trip finished");
        } catch (e) {
            testing.assertEqual($e.kind, "cancelled");
        }
        testing.assertTrue(lists.contains(commandsRun($d), "scancel"));
        testing.assertEqual(calls($d)[len(calls($d)) - 1], ["scancel", "42"]);
        testing.assertEqual(leftIn($d), []);
        fs.removeAll($d);
    }
}

func testLocalUploadFailsWhenAFileCannotBeRead() {
    # root reads a file of any mode
    if (os.run(["id", "-u"]).stdout == "0\n") {
        return;
    }
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.mkdir($d + "/in");
    fs.writeString($d + "/in/a", "a\n");
    fs.writeString($d + "/in/secret", "s\n");
    fs.chmod($d + "/in/secret", 0);
    def ws as Workspace init workspace(Cluster{}, $d);
    try {
        upload($ws, $d + "/in");
        missed("an incomplete upload");
    } catch (e) {
        testing.assertEqual($e.kind, "slurm");
        testing.assertEqual($e.reason, "exit");
        testing.assertEqual($e.command, "tar");
    }
}

func testFetchTakesAFileOfSeveralPatternsOnce() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    for (def c in [Cluster{}, fakeRemote()]) {
        def ws as Workspace init workspace($c, $d);
        fs.mkdir($ws.path + "/sub");
        fs.writeString($ws.path + "/a.out", "A\n");
        fs.writeString($ws.path + "/sub/b", "B\n");
        def to2 as string init $d + "/r-" + $c.backend;
        testing.assertEqual(fetch($ws, $to2, ["*.out", "a*", "./a.out"]), ["a.out"]);
        testing.assertEqual(fetch($ws, $to2, ["sub/b", "sub", "*/"]), ["sub/b"]);
        testing.assertEqual(fetch($ws, $to2, ["a.out", ".", "sub/b"]), ["a.out", "sub/b"]);
        cleanup($ws);
    }
}

func testACancelledFetchRemovesWhatItWrote() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def entries as list of archive.Entry init [];
    for (def i in 0..5000) {
        $entries[] = archive.Entry{
            name: "f" + convert.toString($i),
            data: encoding.encode("utf-8", "x")
        };
    }
    def stream as bytes init archive.pack("tar", $entries);
    def back as string init $d + "/back";
    def t as task of list of string init spawn {
        return unpackInto($stream, $back, MAX_READ);
    };
    while (not fs.exists($back + "/f0")) {
        time.sleep(time.fromMilliseconds(1));
    }
    task.cancel($t);
    try {
        task.wait($t);
        missed("cancelled");
    } catch (e) {
        testing.assertEqual($e.kind, "cancelled");
    }
    testing.assertEqual(fs.list($back), []);
}

func testACancelledPatternCheckStaysCancelled() {
    def t as task of string init spawn {
        try {
            time.sleep(time.fromSeconds(30));
        } catch (e) {
            checkPattern("*.out");
        }
        return "checked";
    };
    time.sleep(time.fromMilliseconds(50));
    task.cancel($t);
    try {
        task.wait($t);
        missed("cancelled");
    } catch (e) {
        testing.assertEqual($e.kind, "cancelled");
    }
}
