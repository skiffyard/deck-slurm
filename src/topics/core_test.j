# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - white-box tests for the core topic, and the helpers every topic's
# tests share. Spliced into slurm_test.j via include.

include "fixtures/fake_test.j";
include "fixtures/records_test.j";

/**
 * Mark a call that should have thrown. The error reaches the test's own
 * `catch`, whose assertions on kind and reason then fail.
 *
 * @param what {string} what got through
 * @throws {Error} always, with `kind` `"missed"`
 */
func missed(what as string) {
    throw Error{kind: "missed", message: $what};
}

/**
 * A fresh directory for the fakes, made the one they use: the Slurm fakes
 * and the fake `ssh` in its `bin/`, which goes first on PATH.
 *
 * @return {string} the directory; remove it with `fs.removeAll`
 */
func fakeDir() {
    if (not os.hasEnv("FAKE_SLURM_PATH0")) {
        os.setEnv("FAKE_SLURM_PATH0", os.getEnv("PATH"));
    }
    def d as string init fs.realpath(fs.makeTempDir("", "slurm-test-"));
    os.setEnv("FAKE_SLURM_DIR", $d);
    fs.mkdir($d + "/bin");
    for (def name in FAKE_COMMANDS) {
        fs.writeString($d + "/bin/" + $name, FAKE_SLURM);
        fs.chmod($d + "/bin/" + $name, 0o755);
    }
    fs.writeString($d + "/bin/ssh", FAKE_SSH);
    fs.chmod($d + "/bin/ssh", 0o755);
    os.setEnv("PATH", $d + "/bin:" + os.getEnv("FAKE_SLURM_PATH0"));
    return $d;
}

/**
 * Give a fake its answer for every call.
 *
 * @param d {string} the fakes' directory
 * @param cmd {string} the command, such as `squeue`
 * @param out {string} its standard output
 * @param err {string} its error output
 * @param code {int} its exit code
 */
func answer(d as string, cmd as string, out as string, err as string, code as int) {
    fs.writeString($d + "/" + $cmd + ".out", $out);
    fs.writeString($d + "/" + $cmd + ".err", $err);
    fs.writeString($d + "/" + $cmd + ".exit", convert.toString($code));
}

/**
 * Give a fake its answer for one call.
 *
 * @param d {string} the fakes' directory
 * @param cmd {string} the command
 * @param n {int} the call, from 1
 * @param out {string} its standard output
 * @param code {int} its exit code
 */
func answerCall(d as string, cmd as string, n as int, out as string, code as int) {
    def key as string init $d + "/" + $cmd + "." + convert.toString($n);
    fs.writeString($key + ".out", $out);
    fs.writeString($key + ".exit", convert.toString($code));
}

/**
 * Every argument list a log holds, in order.
 *
 * @param d {string} the fakes' directory
 * @param log {string} `argv.log` (the Slurm fakes, the command first) or `ssh.log`
 * @return {list of list of string} each call's arguments
 */
func callsIn(d as string, log as string) {
    def out as list of list of string init [];
    if (not fs.exists($d + "/" + $log)) {
        return $out;
    }
    def current as list of string init [];
    def lines as list of string init strings.split(fs.readString($d + "/" + $log), "\n");
    for (def i in 0..len($lines) - 1) {
        if ($lines[$i] == "----") {
            $out[] = $current;
            $current = [];
        } else {
            $current[] = $lines[$i];
        }
    }
    return $out;
}

/**
 * Every Slurm command the fakes ran, in order.
 *
 * @param d {string} the fakes' directory
 * @return {list of list of string} each command and its arguments
 */
func calls(d as string) {
    return callsIn($d, "argv.log");
}

/**
 * The names of the Slurm commands the fakes ran, in order.
 *
 * @param d {string} the fakes' directory
 * @return {list of string} the commands
 */
func commandsRun(d as string) {
    def out as list of string init [];
    for (def c in calls($d)) {
        $out[] = $c[0];
    }
    return $out;
}

/**
 * Milliseconds since a start time.
 *
 * @param start {time.Time} the start
 * @return {int} the milliseconds
 */
func since(start as time.Time) {
    return time.milliseconds(time.sub(time.now(), $start));
}

/**
 * Assert that a call threw a slurm error with a reason.
 *
 * @param e {SlurmError} the caught error
 * @param reason {string} the reason expected
 */
func assertSlurm(e as SlurmError, reason as string) {
    testing.assertEqual($e.kind, "slurm");
    testing.assertEqual($e.reason, $reason);
    testing.assertTrue(strings.startsWith($e.message, "slurm: "));
}

/**
 * A local cluster with format and accounting set, so no call runs `detect`.
 *
 * @param format {string} `"json"` or `"parsable"`
 * @param accounting {string} `"yes"` or `"no"`
 * @return {Cluster} the cluster
 */
func fakeLocal(format as string, accounting as string) {
    def c as Cluster init Cluster{};
    $c.format = $format;
    $c.accounting = $accounting;
    $c.version = "24.11.5";
    return $c;
}

/**
 * A cluster over the fake `ssh`, format and accounting set.
 *
 * @return {Cluster} the cluster
 */
func fakeRemote() {
    def c as Cluster init Cluster{
        backend: "ssh",
        host: ssh.Host{destination: "ada@login.example.org"}
    };
    $c.format = "json";
    $c.accounting = "yes";
    return $c;
}

# --- the cluster -----------------------------------------------------------

func testLocalDefaults() {
    def c as Cluster init Cluster{};
    testing.assertEqual($c.backend, "local");
    testing.assertEqual($c.format, "");
    testing.assertEqual($c.accounting, "");
    testing.assertEqual($c.version, "");
    testing.assertEqual($c.timeoutMs, 0);
    testing.assertEqual($c.maxOutput, 0);
    testing.assertEqual($c.maxFetch, 0);
    testing.assertEqual($c.pollMs, 0);
    testing.assertEqual($c.maxPollMs, 0);
    testing.assertEqual($c.host.destination, "");
}

func testRemoteKeepsTheHost() {
    def h as ssh.Host init ssh.Host{destination: "ada@login.example.org", port: 2222};
    def c as Cluster init Cluster{backend: "ssh", host: $h};
    testing.assertEqual($c.backend, "ssh");
    testing.assertEqual($c.host.destination, "ada@login.example.org");
    testing.assertEqual($c.host.port, 2222);
}

func testRemoteRefusesAnUnusableHost() {
    def h as ssh.Host init ssh.Host{destination: "ada@login.example.org"};
    $h.destination = "-oProxyCommand=touch /tmp/x";
    try {
        run(Cluster{backend: "ssh", host: $h}, ["true"]);
        missed("a cluster took a destination that is an option");
    } catch (e) {
        testing.assertEqual($e.kind, "ssh");
    }
}

func testClusterFieldsAreChecked() {
    def bad as list of Cluster init [];
    def c as Cluster init Cluster{};
    $c.backend = "slurmrestd";
    $bad[] = $c;
    $c = Cluster{};
    $c.format = "yaml";
    $bad[] = $c;
    $c = Cluster{};
    $c.accounting = "maybe";
    $bad[] = $c;
    $c = Cluster{};
    $c.version = "new";
    $bad[] = $c;
    $c = Cluster{};
    $c.timeoutMs = -1;
    $bad[] = $c;
    $c = Cluster{};
    $c.pollMs = -1;
    $bad[] = $c;
    $c = Cluster{};
    $c.maxPollMs = -5;
    $bad[] = $c;
    $c = Cluster{};
    $c.maxOutput = MAX_READ + 1;
    $bad[] = $c;
    $c = Cluster{};
    $c.maxFetch = -1;
    $bad[] = $c;
    $c = Cluster{};
    $c.maxFetch = MAX_READ + 1;
    $bad[] = $c;
    $c = Cluster{};
    $c.backend = "";
    $bad[] = $c;
    for (def b in $bad) {
        try {
            run($b, ["true"]);
            missed("a cluster with a bad field ran");
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testHostOfAppliesTheClusterDeadlineAndCap() {
    def c as Cluster init Cluster{
        backend: "ssh",
        host: ssh.Host{destination: "ada@login.example.org"}
    };
    testing.assertEqual(hostOf($c).timeoutMs, 0);
    testing.assertEqual(hostOf($c).maxOutput, 0);
    $c.timeoutMs = 1234;
    $c.maxOutput = 4096;
    testing.assertEqual(hostOf($c).timeoutMs, 1234);
    testing.assertEqual(hostOf($c).maxOutput, 4096);
}

# --- running a command -----------------------------------------------------

func testRunLocalReturnsBothStreamsAndTheExitCode() {
    def r as os.Result init run(Cluster{}, ["sh", "-c", "echo out; echo err >&2; exit 3"]);
    testing.assertEqual($r.exitCode, 3);
    testing.assertEqual($r.stdout, "out\n");
    testing.assertEqual($r.stderr, "err\n");
}

func testRunLocalPassesWordsUnchanged() {
    def r as os.Result init run(
        Cluster{},
        ["sh", "-c", 'printf "%s|" "$@"', "sh", "a b", "$HOME", "it's", ""]);
    testing.assertEqual($r.stdout, "a b|$HOME|it's||");
}

func testOutputThrowsTheExitWithTheCommand() {
    try {
        output(Cluster{}, ["sh", "-c", "echo first >&2; echo the cause >&2; exit 2"]);
        missed("output took exit 2");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "sh");
        testing.assertEqual($e.exitCode, 2);
        testing.assertEqual($e.stderr, "first\nthe cause\n");
        testing.assertTrue(strings.endsWith($e.message, ": the cause"));
    }
}

func testRunRefusesControlCharactersAndAnEmptyCommand() {
    for (def argv in [[], [""], ["echo", "a\nb"], ["echo", "\u009b"]]) {
        try {
            run(Cluster{}, $argv);
            missed("run took " + convert.toString(len($argv)) + " words");
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testLocalRefusalsBecomeSlurmErrors() {
    try {
        def none as bytes;
        localRun(["sh", "-c", "true", "a\0b"], $none, 1000, 1000);
        missed("a NUL passed ssh.runLocal");
    } catch (e) {
        assertSlurm($e, "input");
        testing.assertEqual($e.command, "sh");
    }
}

func testRunLocalWithoutTheProgramIsStart() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    try {
        run(Cluster{}, ["no-such-slurm-command"]);
        missed("a missing program ran");
    } catch (e) {
        assertSlurm($e, "start");
        testing.assertEqual($e.command, "no-such-slurm-command");
    }
}

func testRunLocalStopsAtTheDeadline() {
    def c as Cluster init Cluster{};
    $c.timeoutMs = 200;
    def start as time.Time init time.now();
    try {
        run($c, ["sleep", "5"]);
        missed("sleep 5 finished within 200 ms");
    } catch (e) {
        # ssh.runLocal's deadline, in the deck's words
        testing.assertEqual($e.kind, "timeout");
        testing.assertEqual($e.message, "slurm: sleep: no answer after 200 ms, stopped");
    }
    testing.assertTrue(since($start) < 4000);
}

func testRunLocalStopsAtTheCap() {
    def c as Cluster init Cluster{};
    $c.maxOutput = 1000;
    try {
        run($c, ["sh", "-c", "head -c 100000 /dev/zero | tr '\\0' x; sleep 5"]);
        missed("100000 bytes passed a 1000-byte cap");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        testing.assertEqual($e.message, "slurm: sh: output passed the 1000-byte cap, stopped");
    }
}

func testRunLocalRefusesOutputThatIsNotUtf8() {
    try {
        run(Cluster{}, ["printf", '\377\376']);
        missed("bytes that are not UTF-8 came back as text");
    } catch (e) {
        assertSlurm($e, "data");
    }
}

func testRunRemoteGoesThroughSsh() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def r as os.Result init run(
        fakeRemote(),
        ["sh", "-c", 'printf "%s|" "$@"', "sh", "a b", "$HOME", "it's"]);
    testing.assertEqual($r.exitCode, 0);
    testing.assertEqual($r.stdout, "a b|$HOME|it's|");
    def sent as list of list of string init callsIn($d, "ssh.log");
    testing.assertEqual(len($sent), 1);
    def argv as list of string init $sent[0];
    testing.assertEqual($argv[len($argv) - 2], "ada@login.example.org");
    testing.assertEqual(
        $argv[len($argv) - 1],
        ssh.commandLine(["sh", "-c", 'printf "%s|" "$@"', "sh", "a b", "$HOME", "it's"]));
}

func testSshFailurePassesThroughUnchanged() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.writeString($d + "/ssh.exit", "255");
    fs.writeString($d + "/ssh.err", "ssh: connect to host login port 22: Connection refused\n");
    try {
        run(fakeRemote(), ["squeue"]);
        missed("exit 255 from ssh came back");
    } catch (e) {
        testing.assertEqual($e.kind, "ssh");
        testing.assertTrue(strings.startsWith($e.message, "ssh: "));
    }
}

func testSshDeadlinePassesThroughUnchanged() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    fs.writeString($d + "/ssh.sleep", "5");
    def c as Cluster init fakeRemote();
    $c.timeoutMs = 300;
    try {
        run($c, ["squeue"]);
        missed("a 5 s ssh finished within 300 ms");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertTrue(strings.startsWith($e.message, "ssh: "));
    }
}

# --- detect ----------------------------------------------------------------

func testDetectReadsVersionFormatAndAccounting() {
    def cases as list of list of string init [
        [CONFIG_V22, "22.05.8", "parsable", "yes"],
        [CONFIG_V24, "24.11.5", "json", "yes"],
        [CONFIG_V24_NO_ACCOUNTING, "24.11.5", "json", "no"],
        [
            "SLURM_VERSION = 23.02.0\nAccountingStorageType = accounting_storage/none\n",
            "23.02.0",
            "json",
            "no"
        ],
        ["SLURM_VERSION = 23.01.9\n", "23.01.9", "parsable", "no"],
        [
            "SLURM_VERSION = 21.08.8-2\nAccountingStorageType = accounting_storage/slurmdbd\n",
            "21.08.8-2",
            "parsable",
            "yes"
        ]
    ];
    for (def k in $cases) {
        def d as string init fakeDir();
        answer($d, "scontrol", $k[0], "", 0);
        def c as Cluster init detect(Cluster{});
        testing.assertEqual($c.version, $k[1]);
        testing.assertEqual($c.format, $k[2]);
        testing.assertEqual($c.accounting, $k[3]);
        testing.assertEqual(calls($d), [["scontrol", "show", "config"]]);
        fs.removeAll($d);
    }
}

func testDetectKeepsWhatIsSet() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scontrol", CONFIG_V24, "", 0);
    def c as Cluster init Cluster{};
    $c.format = "parsable";
    $c.accounting = "no";
    def got as Cluster init detect($c);
    testing.assertEqual($got.version, "24.11.5");
    testing.assertEqual($got.format, "parsable");
    testing.assertEqual($got.accounting, "no");
}

func testDetectRefusesAConfigurationWithoutAVersion() {
    for (def out in ["", "ClusterName = x\n", "SLURM_VERSION = (null)\n", "SLURM_VERSION = 24\n"]) {
        def d as string init fakeDir();
        answer($d, "scontrol", $out, "", 0);
        try {
            detect(Cluster{});
            missed("detect took " + $out);
        } catch (e) {
            assertSlurm($e, "data");
            testing.assertEqual($e.command, "scontrol");
        }
        fs.removeAll($d);
    }
}

func testDetectPassesScontrolFailureOn() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scontrol", "", "scontrol: error: Unable to contact slurm controller\n", 1);
    try {
        detect(Cluster{});
        missed("detect ignored exit 1");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "scontrol");
        testing.assertEqual($e.exitCode, 1);
    }
}

func testResolvedDetectsOnlyWhenSomethingIsOpen() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scontrol", CONFIG_V22, "", 0);
    resolved(fakeLocal("json", "no"));
    testing.assertEqual(len(calls($d)), 0);
    def c as Cluster init fakeLocal("json", "");
    testing.assertEqual(resolved($c).accounting, "yes");
    testing.assertEqual(resolved($c).format, "json");
    testing.assertEqual(len(calls($d)), 2);
}

func testConfigOfReadsNameValueLines() {
    def m as map of string to string init configOf(CONFIG_V22);
    testing.assertEqual($m["SLURM_VERSION"], "22.05.8");
    testing.assertEqual($m["AccountingStorageType"], "accounting_storage/slurmdbd");
    testing.assertEqual($m["ClusterName"], "jtest");
    testing.assertFalse(maps.has($m, "Configuration"));
}

func testDetectRefusesAVersionTooLongToConvert() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scontrol", "SLURM_VERSION = 99999999999999999999.1\n", "", 0);
    try {
        detect(Cluster{});
        missed("a version past int");
    } catch (e) {
        assertSlurm($e, "data");
    }
}

func testCapsTakeMaxInt() {
    def c as Cluster init Cluster{maxOutput: math.MAX_INT, maxFetch: math.MAX_INT};
    def r as os.Result init run($c, ["head", "-c", "100000", "/dev/zero"]);
    testing.assertEqual(len($r.stdout), 100000);
}
