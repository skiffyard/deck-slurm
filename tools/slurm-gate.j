#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: exec

/**
 * The deck against a real Slurm cluster, run by tools/check-extra.sh:
 *
 *   jennifer run tools/slurm-gate.j local VERSION ACCOUNTING SLOW
 *   jennifer run tools/slurm-gate.j ssh VERSION ACCOUNTING SLOW PORT CONFIG
 *
 * `local` runs inside the container as `ada`, on the login node; `ssh`
 * runs here and reaches `ada@127.0.0.1:PORT` with the OpenSSH config
 * CONFIG. VERSION is the expected Slurm `major.minor`, ACCOUNTING `yes` or
 * `no`, SLOW `yes` adds the job that runs into its time limit (about 90 s).
 * The base for workspaces is `/home/ada`, which the single node shares with
 * itself. Each check prints `ok` and its name; the first failure throws
 * and ends the run with exit 1.
 */
use convert;
use fs;
use io;
use os;
use strings;
use task;
use time;

import "@deckyard/ssh/" as ssh;
import "../src/slurm.j" as slurm;

def mode as string init os.ARGS[1];
def version as string init os.ARGS[2];
def accounting as string init os.ARGS[3];
def slow as bool init os.ARGS[4] == "yes";

/**
 * Print a passed check, or throw for a failed one.
 *
 * @param name {string} what was checked
 * @param good {bool} whether it held
 */
func check(name as string, good as bool) {
    if (not $good) {
        throw Error{kind: "gate", message: "FAILED: " + $name};
    }
    io.printf("ok %s\n", $name);
}

/**
 * The workspaces in ada's home directory.
 *
 * @param c {slurm.Cluster} the cluster
 * @return {list of string} the names that start with `jennifer-`
 */
func workspaces(c as slurm.Cluster) {
    def out as list of string init [];
    for (def name in strings.split(slurm.output($c, ["ls", "/home/ada"]), "\n")) {
        if (strings.startsWith($name, "jennifer-")) {
            $out[] = $name;
        }
    }
    return $out;
}

/**
 * Submit a script with a name and wait for it.
 *
 * @param c {slurm.Cluster} the cluster
 * @param name {string} the job name
 * @param script {string} the script
 * @return {slurm.Status} its final state
 */
func runJob(c as slurm.Cluster, name as string, script as string) {
    def s as slurm.Spec init slurm.Spec{script: $script};
    $s.name = $name;
    $s.chdir = "/home/ada";
    def j as slurm.Job init slurm.submit($c, $s);
    return slurm.wait($c, $j, 120000);
}

def cluster as slurm.Cluster init slurm.Cluster{};
if ($mode == "ssh") {
    def h as ssh.Host init ssh.Host{
        destination: "ada@127.0.0.1",
        port: convert.toInt(os.ARGS[5]),
        config: os.ARGS[6]
    };
    $cluster = slurm.Cluster{backend: "ssh", host: $h};
}
$cluster = slurm.detect($cluster);
$cluster.pollMs = 500;
$cluster.maxPollMs = 2000;
check(
    "detect " + $mode + ": Slurm " + $cluster.version + ", " + $cluster.format + ", accounting " +
        $cluster.accounting,
    strings.startsWith($cluster.version, $version + ".") and $cluster.accounting == $accounting);
def finalSource as string init "scontrol";
if ($accounting == "yes") {
    $finalSource = "sacct";
}

# the slow job first, so it runs while the others do
def toJob as slurm.Job;
if ($slow) {
    def ts as slurm.Spec init slurm.Spec{script: "sleep 300\n"};
    $ts.name = "gate-timeout";
    $ts.time = "1";
    $ts.chdir = "/home/ada";
    $toJob = slurm.submit($cluster, $ts);
}

def ok as slurm.Status init runJob($cluster, "gate-ok", "echo hi\n");
# right after the end slurmdbd may still have the job running; status then
# takes the controller's record, so scontrol is a valid source too
def fromFinal as bool init $ok.source == $finalSource or $ok.source == "scontrol";
check(
    "a job that exits 0 is Completed 0:0 from " + $ok.source,
    slurm.succeeded($ok) and $fromFinal and $ok.name == "gate-ok");
def recorded as slurm.Status init slurm.final($cluster, $ok.job);
for (def i in 0..20) {
    if (slurm.isFinal($recorded)) {
        break;
    }
    time.sleep(time.fromMilliseconds(500));
    $recorded = slurm.final($cluster, $ok.job);
}
check(
    "final reads it from " + $finalSource,
    slurm.succeeded($recorded) and $recorded.source == $finalSource);

def three as slurm.Status init runJob($cluster, "gate-fail", "exit 3\n");
check(
    "exit 3 is Failed 3:0",
    $three.state == slurm.JobState.Failed and $three.exitCode == 3 and
        $three.signal == 0);

def killed as slurm.Status init runJob($cluster, "gate-sig", "kill -9 $$\n");
check(
    "kill -9 is Failed with signal 9",
    $killed.state == slurm.JobState.Failed and
        $killed.signal == 9);

def other as slurm.Cluster init $cluster;
$other.format = "parsable";
if ($cluster.format == "parsable") {
    $other.format = "json";
}
# Slurm 22.05's sacct --json reports a non-zero exit as SUCCESS 0 (the reason
# detect reads the parsable format there), so its exit codes are not compared
def defective as bool init $version == "22.05" and $other.format == "json";
for (def st in [$ok, $three, $killed]) {
    def again as slurm.Status init slurm.status($other, $st.job);
    def same as bool init $again.state == $st.state and $again.signal == $st.signal;
    if (not $defective) {
        $same = $same and $again.exitCode == $st.exitCode;
    }
    check("job " + convert.toString($st.job.id) + " reads the same in " + $other.format, $same);
}
if ($defective) {
    def three22 as slurm.Status init slurm.status($other, $three.job);
    check("22.05 sacct --json still reports exit 3 as 0", $three22.exitCode == 0);
}

def hs as slurm.Spec init slurm.Spec{script: "true\n"};
$hs.name = "gate-held";
$hs.options = ["--hold"];
def held as slurm.Job init slurm.submit($cluster, $hs);
def pending as slurm.Status init slurm.status($cluster, $held);
def isHeld as bool init $pending.state == slurm.JobState.Pending;
check(
    "a held job is Pending, JobHeldUser, from squeue",
    $isHeld and $pending.reason == "JobHeldUser" and $pending.source == "squeue");
slurm.cancel($cluster, $held);
def gone as slurm.Status init slurm.wait($cluster, $held, 60000);
check("a cancelled job is Cancelled", $gone.state == slurm.JobState.Cancelled);
slurm.cancel($cluster, $held);
check("cancelling it again is no error", true);

def env as slurm.Spec init slurm.Spec{script: "printf '%s|%s' \"$A\" \"$B\" > env.txt\n"};
$env.env = {"A": "it's $HOME", "B": "a  b;c"};
def t as slurm.Trip init slurm.Trip{
    spec: $env,
    results: fs.makeTempDir("", "slurm-gate-") + "/out",
    patterns: ["env.txt", "slurm-*.out"]
};
$t.base = "/home/ada";
$t.timeoutMs = 120000;
def fetched as slurm.Outcome init slurm.roundTrip($cluster, $t);
check(
    "a round trip fetches env.txt and the job output",
    slurm.succeeded($fetched.status) and
        len($fetched.files) == 2);
check(
    "the environment reaches the job unchanged",
    fs.readString($t.results + "/env.txt") ==
        "it's $HOME|a  b;c");

def inputs as string init fs.makeTempDir("", "slurm-gate-");
fs.writeString($inputs + "/numbers.txt", "3\n1\n2\n");
def sorter as slurm.Spec init slurm.Spec{script: "sort -n numbers.txt > sorted.txt\n"};
def t2 as slurm.Trip init slurm.Trip{
    spec: $sorter,
    results: $inputs + "/out",
    patterns: ["sorted.txt"]
};
$t2.base = "/home/ada";
$t2.inputs = $inputs;
$t2.keep = true;
$t2.timeoutMs = 120000;
def kept as slurm.Outcome init slurm.roundTrip($cluster, $t2);
check(
    "uploaded inputs are seen by the job",
    fs.readString($inputs + "/out/sorted.txt") ==
        "1\n2\n3\n");
check(
    "a kept workspace is still there",
    slurm.output($cluster, ["ls", $kept.workspace]) ==
        "numbers.txt\nslurm-" + convert.toString($kept.job.id) + ".out\nsorted.txt\n");
slurm.cleanup(slurm.Workspace{cluster: $cluster, path: $kept.workspace});

def t3 as slurm.Trip init slurm.Trip{
    spec: slurm.Spec{script: "sleep 120\n"},
    results: $inputs + "/never",
    patterns: ["*"]
};
$t3.base = "/home/ada";
$t3.timeoutMs = 3000;
def before as list of string init workspaces($cluster);
try {
    slurm.roundTrip($cluster, $t3);
    check("a round trip past its deadline throws", false);
} catch (e) {
    check("a round trip past its deadline throws timeout", $e.kind == "timeout");
}
check("its workspace is removed", workspaces($cluster) == $before);
def last as list of string init strings.split(
    strings.trim(slurm.output(
        $cluster,
        ["squeue", "--noheader", "--states=all", "--format=%A", "--sort=-i"])),
    "\n");
def cancelledTrip as slurm.Status init slurm.wait(
    $cluster,
    slurm.job(convert.toInt($last[0])),
    60000);
check("its job is cancelled", $cancelledTrip.state == slurm.JobState.Cancelled);

# a task cancelled during a round trip still cancels its job
def t4 as slurm.Trip init slurm.Trip{
    spec: slurm.Spec{script: "sleep 120\n"},
    results: $inputs + "/never4",
    patterns: ["*"]
};
$t4.base = "/home/ada";
$t4.timeoutMs = 120000;
def before4 as list of string init workspaces($cluster);
def runner as slurm.Cluster init $cluster;
def tripTask as task of slurm.Outcome init spawn {
    return slurm.roundTrip($runner, $t4);
};
time.sleep(time.fromMilliseconds(4000));
task.cancel($tripTask);
def tripKind as string init "";
try {
    task.wait($tripTask);
} catch (e) {
    $tripKind = $e.kind;
}
check("a cancelled round trip throws cancelled (" + $tripKind + ")", $tripKind == "cancelled");
check("its workspace is removed too", workspaces($cluster) == $before4);
def last4 as list of string init strings.split(
    strings.trim(slurm.output(
        $cluster,
        ["squeue", "--noheader", "--states=all", "--format=%A", "--sort=-i"])),
    "\n");
def cancelled4 as slurm.Status init slurm.wait(
    $cluster,
    slurm.job(convert.toInt($last4[0])),
    60000);
check("its job is cancelled", $cancelled4.state == slurm.JobState.Cancelled);

# a name that holds key=value words, submitted outside the deck, cannot fake
# the final state
def spoofId as string init strings.trim(slurm.output(
    $cluster,
    [
        "sbatch",
        "--parsable",
        "--chdir=/home/ada",
        "--job-name=x JobState=COMPLETED ExitCode=0:0",
        "--wrap=exit 1"
    ]));
def spoofed as slurm.Status init slurm.wait($cluster, slurm.job(convert.toInt($spoofId)), 120000);
check(
    "a job named \"x JobState=COMPLETED ExitCode=0:0\" that exits 1 is Failed 1 from " +
        $spoofed.source,
    $spoofed.state == slurm.JobState.Failed and $spoofed.exitCode == 1 and
        not slurm.succeeded($spoofed));
def spoofFinal as slurm.Status init slurm.final($cluster, slurm.job(convert.toInt($spoofId)));
check(
    "final reads it as Failed 1 too",
    $spoofFinal.state == slurm.JobState.Failed and $spoofFinal.exitCode == 1);

# what sbatch would read as an array job never reaches it
for (def refused in [["--arr=1-3"], ["--a=1-3"], ["--depend=afterok:1"], ["--wra=hostname"]]) {
    def prefixed as slurm.Spec init slurm.Spec{script: "true\n", options: $refused};
    def kind as string init "";
    try {
        slurm.submit($cluster, $prefixed);
    } catch (e) {
        $kind = $e.kind;
        if ($e.kind == "slurm") {
            $kind = $kind + ":" + $e.reason;
        }
    }
    check("the option " + $refused[0] + " is refused (" + $kind + ")", $kind == "slurm:input");
}
for (def directive in ["#PBS -t 1-3\ntrue\n", "#PBS -J 1-3\ntrue\n", "#BSUB -J x[1-3]\ntrue\n"]) {
    def kind as string init "";
    try {
        slurm.submit($cluster, slurm.Spec{script: $directive});
    } catch (e) {
        $kind = $e.kind;
        if ($e.kind == "slurm") {
            $kind = $kind + ":" + $e.reason;
        }
    }
    check(
        "a script with " + strings.split($directive, "\n")[0] + " is refused",
        $kind == "slurm:input");
}

# fetch stays in its workspace
def wsDots as slurm.Workspace init slurm.workspace($cluster, "/home/ada");
for (def p in [".?", ".?/.?/.?/etc/hostname", ".*"]) {
    def kind as string init "";
    try {
        slurm.fetch($wsDots, $inputs + "/dots", [$p]);
    } catch (e) {
        $kind = $e.kind;
        if ($e.kind == "slurm") {
            $kind = $kind + ":" + $e.reason;
        }
    }
    check(
        "fetch refuses " + $p + " and writes nothing",
        $kind == "slurm:input" and not fs.exists($inputs + "/dots"));
}
slurm.cleanup($wsDots);

def bad as slurm.Spec init slurm.Spec{script: "true\n"};
$bad.partition = "nosuchpartition";
try {
    slurm.submit($cluster, $bad);
    check("sbatch refuses an unknown partition", false);
} catch (e) {
    check(
        "sbatch refuses an unknown partition with its message",
        $e.kind == "slurm" and
            $e.reason == "exit" and strings.contains($e.stderr, "partition"));
}

try {
    slurm.status($cluster, slurm.job(999999));
    check("an unknown job has no status", false);
} catch (e) {
    check("an unknown job is reason unknown", $e.kind == "slurm" and $e.reason == "unknown");
}

if ($slow) {
    def timedOut as slurm.Status init slurm.wait($cluster, $toJob, 240000);
    check("a job past its time limit is Timeout", $timedOut.state == slurm.JobState.Timeout);
}
io.printf("slurm gate %s: all checks passed\n", $mode);
