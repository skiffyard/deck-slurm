# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - white-box tests for the status topic: the readers of each format
# against recorded output, then status, final and wait against the fakes.
# Spliced into slurm_test.j via include.

/**
 * One line of a recorded text, with its newline.
 *
 * @param s {string} the recording, one line per job from job 1
 * @param id {int} the job id, the line number
 * @return {string} the line
 */
func lineOf(s as string, id as int) {
    return strings.split($s, "\n")[$id - 1] + "\n";
}

/**
 * The one status a reader found.
 *
 * @param found {list of Status} what the reader returned
 * @return {Status} its only element
 */
func only(found as list of Status) {
    testing.assertEqual(len($found), 1);
    return $found[0];
}

/**
 * Assert a status' state, exit code, signal and source.
 *
 * @param st {Status} the status
 * @param state {JobState} the state
 * @param word {string} the state as Slurm prints it
 * @param code {int} the exit code
 * @param sig {int} the signal
 * @param source {string} the command it came from
 */
func assertStatus(
    st as Status,
    state as JobState,
    word as string,
    code as int,
    sig as int,
    source as string) {
    testing.assertTrue($st.state == $state);
    testing.assertEqual($st.stateName, $word);
    testing.assertEqual($st.exitCode, $code);
    testing.assertEqual($st.signal, $sig);
    testing.assertEqual($st.source, $source);
}

/**
 * Assert that a reader refused output as malformed.
 *
 * @param e {SlurmError} the caught error
 * @param command {string} the command expected
 */
func assertMalformed(e as SlurmError, command as string) {
    assertSlurm($e, "data");
    testing.assertEqual($e.command, $command);
}

# --- states ------------------------------------------------------------------

func testEveryStateWordHasItsOwnState() {
    def words as list of string init [
        "PENDING",
        "RUNNING",
        "SUSPENDED",
        "COMPLETING",
        "CONFIGURING",
        "COMPLETED",
        "CANCELLED",
        "FAILED",
        "TIMEOUT",
        "OUT_OF_MEMORY",
        "NODE_FAIL",
        "PREEMPTED",
        "BOOT_FAIL",
        "DEADLINE",
        "REQUEUED",
        "REQUEUE_HOLD",
        "REQUEUE_FED",
        "RESIZING",
        "RESV_DEL_HOLD",
        "REVOKED",
        "SIGNALING",
        "SPECIAL_EXIT",
        "STAGE_OUT",
        "STOPPED"
    ];
    def seen as list of JobState init [];
    for (def w in $words) {
        def s as JobState init stateOf($w, "squeue");
        testing.assertFalse(lists.contains($seen, $s));
        $seen[] = $s;
    }
    testing.assertTrue(stateOf("OUT_OF_MEMORY", "sacct") == JobState.OutOfMemory);
    testing.assertTrue(stateOf("NODE_FAIL", "sacct") == JobState.NodeFail);
    testing.assertTrue(stateOf("PREEMPTED", "sacct") == JobState.Preempted);
    for (def w in ["EXPLODED", "completed", ""]) {
        try {
            stateOf($w, "squeue");
            missed("a state " + $w);
        } catch (e) {
            assertMalformed($e, "squeue");
        }
    }
}

func testIsFinalAndSucceeded() {
    def st as Status init only(squeueText(lineOf(SQUEUE_TEXT_V24, 1), job(1)));
    testing.assertTrue(isFinal($st));
    testing.assertTrue(succeeded($st));
    for (def w in [
        "CANCELLED",
        "FAILED",
        "TIMEOUT",
        "OUT_OF_MEMORY",
        "NODE_FAIL",
        "PREEMPTED",
        "BOOT_FAIL",
        "DEADLINE",
        "REVOKED"
    ]) {
        $st.state = stateOf($w, "sacct");
        testing.assertTrue(isFinal($st));
        testing.assertFalse(succeeded($st));
    }
    for (def w in [
        "PENDING",
        "RUNNING",
        "SUSPENDED",
        "COMPLETING",
        "CONFIGURING",
        "REQUEUED",
        "REQUEUE_HOLD",
        "RESIZING",
        "SPECIAL_EXIT",
        "STOPPED",
        "SIGNALING",
        "STAGE_OUT"
    ]) {
        $st.state = stateOf($w, "sacct");
        testing.assertFalse(isFinal($st));
        testing.assertFalse(succeeded($st));
    }
    $st.state = JobState.Completed;
    $st.flags = ["COMPLETING"];
    testing.assertFalse(isFinal($st));
    testing.assertFalse(succeeded($st));
    $st.flags = [];
    $st.exitCode = 1;
    testing.assertFalse(succeeded($st));
    $st.exitCode = 0;
    $st.signal = 9;
    testing.assertFalse(succeeded($st));
}

func testNextPauseDoublesUpToTheCeiling() {
    testing.assertEqual(nextPause(1000, 60000), 2000);
    testing.assertEqual(nextPause(16000, 60000), 32000);
    testing.assertEqual(nextPause(32000, 60000), 60000);
    testing.assertEqual(nextPause(60000, 60000), 60000);
}

# --- squeue --json -------------------------------------------------------------

func testSqueueJsonOnSlurm24() {
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V24_OK, job(1))),
        JobState.Completed,
        "COMPLETED",
        0,
        0,
        "squeue");
    def failed as Status init only(squeueJson(SQUEUE_JSON_V24_FAIL, job(2)));
    assertStatus($failed, JobState.Failed, "FAILED", 3, 0, "squeue");
    testing.assertEqual($failed.reason, "NonZeroExitCode");
    testing.assertEqual($failed.name, "fail");
    testing.assertEqual($failed.partition, "debug");
    testing.assertEqual($failed.nodes, "slurm");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V24_SIG, job(3))),
        JobState.Failed,
        "FAILED",
        0,
        9,
        "squeue");
    def held as Status init only(squeueJson(SQUEUE_JSON_V24_HOLD, job(5)));
    assertStatus($held, JobState.Pending, "PENDING", 0, 0, "squeue");
    testing.assertEqual($held.reason, "JobHeldUser");
    testing.assertEqual($held.nodes, "");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V24_TO, job(7))),
        JobState.Timeout,
        "TIMEOUT",
        0,
        15,
        "squeue");
    testing.assertEqual(len(squeueJson(SQUEUE_JSON_V24_OK, job(2))), 0);
}

func testSqueueJsonOnSlurm22PicksTheJobFromTheList() {
    def running as Status init only(squeueJson(SQUEUE_JSON_V22_RUNNING, job(4)));
    assertStatus($running, JobState.Running, "RUNNING", 0, 0, "squeue");
    testing.assertEqual($running.name, "run");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V22_RUNNING, job(2))),
        JobState.Failed,
        "FAILED",
        3,
        0,
        "squeue");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V22_RUNNING, job(3))),
        JobState.Failed,
        "FAILED",
        0,
        9,
        "squeue");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V22_RUNNING, job(5))),
        JobState.Pending,
        "PENDING",
        0,
        0,
        "squeue");
    assertStatus(
        only(squeueJson(SQUEUE_JSON_V22_ENDED, job(7))),
        JobState.Timeout,
        "TIMEOUT",
        0,
        15,
        "squeue");
    testing.assertEqual(len(squeueJson(SQUEUE_JSON_V22_RUNNING, job(99))), 0);
}

func testSqueueJsonReadsStateFlags() {
    def v as json.Value init json.decode(SQUEUE_JSON_V24_OK);
    $v = json.set($v, "/jobs/0/job_state", json.list(["COMPLETED", "COMPLETING"]));
    def st as Status init only(squeueJson(json.encode($v), job(1)));
    testing.assertTrue($st.state == JobState.Completed);
    testing.assertEqual($st.flags, ["COMPLETING"]);
    testing.assertFalse(isFinal($st));
}

func testSqueueJsonSkipsTheClusterLine() {
    assertStatus(
        only(squeueJson("CLUSTER: jtest\n" + SQUEUE_JSON_V24_OK, job(1))),
        JobState.Completed,
        "COMPLETED",
        0,
        0,
        "squeue");
}

func testSqueueJsonRefusesMalformedOutput() {
    def v as json.Value init json.decode(SQUEUE_JSON_V24_OK);
    def twice as json.Value init json.append($v, "/jobs", json.get($v, "/jobs/0"));
    def cases as list of string init [
        "",
        "not json",
        "CLUSTER: a b\n" + "\{\}",
        "[]",
        '{"jobs": {}}',
        '{"errors": [], "warnings": []}',
        '{"jobs": [{"job_id": "1", "job_state": "RUNNING"}]}',
        '{"jobs": [{"job_id": 1, "job_state": 3}]}',
        '{"jobs": [{"job_id": 1, "job_state": []}]}',
        '{"jobs": [{"job_id": 1, "job_state": ["running"]}]}',
        '{"jobs": [{"job_id": 1, "job_state": ["EXPLODED"]}]}',
        '{"jobs": [{"job_id": 1, "job_state": "RUNNING", "exit_code": "0"}]}',
        '{"jobs": [{"job_id": 1, "job_state": "RUNNING", "exit_code": {"return_code": "0"}}]}',
        '{"jobs": [{"job_id": 1, "job_state": "RUNNING", "name": 5}]}',
        '{"errors": [{"error": "Unable to contact slurm controller", "error_number": 1}], "jobs": []}',
        json.encode($twice)
    ];
    for (def out in $cases) {
        try {
            squeueJson($out, job(1));
            missed("squeue printed " + $out);
        } catch (e) {
            assertMalformed($e, "squeue");
        }
    }
}

func testJsonNumberShapes() {
    def v as json.Value init json.decode('{"a": 5, "b": {"set": true, "infinite": false, "number": 7},' +
        ' "c": {"set": false, "infinite": false, "number": 7}, "d": null}');
    testing.assertEqual(jsonNumber($v, "/a", "sacct"), 5);
    testing.assertEqual(jsonNumber($v, "/b", "sacct"), 7);
    testing.assertEqual(jsonNumber($v, "/c", "sacct"), 0);
    testing.assertEqual(jsonNumber($v, "/d", "sacct"), 0);
    testing.assertEqual(jsonNumber($v, "/missing", "sacct"), 0);
}

func testJsonExitReadsAWaitStatus() {
    def v as json.Value init json.decode('{"ok": 0, "three": 768, "kill": 9, "term": 15, "core": 139}');
    testing.assertEqual(jsonExit($v, "/ok", "squeue"), [0, 0, 1]);
    testing.assertEqual(jsonExit($v, "/three", "squeue"), [3, 0, 1]);
    testing.assertEqual(jsonExit($v, "/kill", "squeue"), [0, 9, 1]);
    testing.assertEqual(jsonExit($v, "/term", "squeue"), [0, 15, 1]);
    testing.assertEqual(jsonExit($v, "/core", "squeue"), [0, 11, 1]);
}

# --- sacct --json ----------------------------------------------------------------

func testSacctJsonOnSlurm24() {
    assertStatus(
        only(sacctJson(SACCT_JSON_V24_OK, job(1))),
        JobState.Completed,
        "COMPLETED",
        0,
        0,
        "sacct");
    def failed as Status init only(sacctJson(SACCT_JSON_V24_FAIL, job(2)));
    assertStatus($failed, JobState.Failed, "FAILED", 3, 0, "sacct");
    testing.assertEqual($failed.name, "fail");
    testing.assertEqual($failed.reason, "None");
    testing.assertEqual($failed.nodes, "slurm");
    assertStatus(
        only(sacctJson(SACCT_JSON_V24_SIG, job(3))),
        JobState.Failed,
        "FAILED",
        0,
        9,
        "sacct");
    assertStatus(
        only(sacctJson(SACCT_JSON_V24_TO, job(7))),
        JobState.Timeout,
        "TIMEOUT",
        0,
        0,
        "sacct");
    def cancelled as Status init only(sacctJson(SACCT_JSON_V24_CANC, job(6)));
    assertStatus($cancelled, JobState.Cancelled, "CANCELLED", 0, 0, "sacct");
    testing.assertEqual($cancelled.nodes, "");
    testing.assertEqual(len(sacctJson(SACCT_JSON_V24_NONE, job(999999))), 0);
}

func testSacctJsonOnSlurm22() {
    # 22.05 reports exit 3 as SUCCESS 0: the reason the deck reads
    # --parsable2 there by default
    assertStatus(
        only(sacctJson(SACCT_JSON_V22_FAIL, job(2))),
        JobState.Failed,
        "FAILED",
        0,
        0,
        "sacct");
    assertStatus(
        only(sacctJson(SACCT_JSON_V22_SIG, job(3))),
        JobState.Failed,
        "FAILED",
        0,
        9,
        "sacct");
    testing.assertEqual(len(sacctJson(SACCT_JSON_V22_NONE, job(999999))), 0);
}

func testSacctJsonTakesTheLastRecordOfARequeuedJob() {
    def v as json.Value init json.decode(SACCT_JSON_V24_FAIL);
    def ok as json.Value init json.decode(SACCT_JSON_V24_OK);
    def again as json.Value init json.set(json.get($ok, "/jobs/0"), "/job_id", json.scalar(2));
    $v = json.append($v, "/jobs", $again);
    assertStatus(
        only(sacctJson(json.encode($v), job(2))),
        JobState.Completed,
        "COMPLETED",
        0,
        0,
        "sacct");
}

func testSacctJsonRefusesOtherErrors() {
    for (def out in [
        '{"errors": [{"error": "Unable to connect to database", "error_number": 7000}], "jobs": []}',
        '{"errors": {}, "jobs": []}',
        '{"jobs": [{"job_id": 1, "state": {"current": 5}}]}',
        '{"jobs": [{"job_id": 1}]}'
    ]) {
        try {
            sacctJson($out, job(1));
            missed("sacct printed " + $out);
        } catch (e) {
            assertMalformed($e, "sacct");
        }
    }
}

# --- fixed fields ------------------------------------------------------------------

func testSqueueTextOnBothVersions() {
    for (def rec in [SQUEUE_TEXT_V22, SQUEUE_TEXT_V24]) {
        assertStatus(
            only(squeueText(lineOf($rec, 1), job(1))),
            JobState.Completed,
            "COMPLETED",
            0,
            0,
            "squeue");
        assertStatus(
            only(squeueText(lineOf($rec, 2), job(2))),
            JobState.Failed,
            "FAILED",
            0,
            0,
            "squeue");
        assertStatus(
            only(squeueText(lineOf($rec, 6), job(6))),
            JobState.Cancelled,
            "CANCELLED",
            0,
            0,
            "squeue");
        assertStatus(
            only(squeueText(lineOf($rec, 7), job(7))),
            JobState.Timeout,
            "TIMEOUT",
            0,
            0,
            "squeue");
    }
    def sig as Status init only(squeueText(lineOf(SQUEUE_TEXT_V24, 3), job(3)));
    testing.assertEqual($sig.reason, "RaisedSignal:9(Killed)");
    testing.assertEqual($sig.partition, "debug");
    testing.assertEqual($sig.nodes, "slurm");
    testing.assertEqual($sig.name, "sig");
    testing.assertEqual(only(squeueText(lineOf(SQUEUE_TEXT_V24, 5), job(5))).nodes, "");
    def running as Status init only(squeueText("4|RUNNING|None|debug|slurm|run\n", job(4)));
    testing.assertTrue($running.state == JobState.Running);
    testing.assertEqual(
        only(squeueText("4|PENDING|Priority|debug||a|b|c\n", job(4))).name,
        "a|b|c");
    testing.assertEqual(len(squeueText("", job(4))), 0);
}

func testSqueueTextRefusesMalformedLines() {
    for (def out in [
        "4|RUNNING|None|debug|slurm\n",
        "5|RUNNING|None|debug|slurm|run\n",
        "4|RUNNING|None|debug|slurm|run\n4|RUNNING|None|debug|slurm|run\n",
        "4|running|None|debug|slurm|run\n",
        "JOBID|STATE|REASON|PARTITION|NODELIST|NAME\n"
    ]) {
        try {
            squeueText($out, job(4));
            missed("squeue printed " + $out);
        } catch (e) {
            assertMalformed($e, "squeue");
        }
    }
}

func testSacctTextOnBothVersions() {
    for (def rec in [SACCT_TEXT_V22, SACCT_TEXT_V24]) {
        assertStatus(
            only(sacctText(lineOf($rec, 1), job(1))),
            JobState.Completed,
            "COMPLETED",
            0,
            0,
            "sacct");
        assertStatus(
            only(sacctText(lineOf($rec, 2), job(2))),
            JobState.Failed,
            "FAILED",
            3,
            0,
            "sacct");
        assertStatus(
            only(sacctText(lineOf($rec, 3), job(3))),
            JobState.Failed,
            "FAILED",
            0,
            9,
            "sacct");
        def cancelled as Status init only(sacctText(lineOf($rec, 6), job(6)));
        assertStatus($cancelled, JobState.Cancelled, "CANCELLED", 0, 0, "sacct");
        testing.assertEqual($cancelled.nodes, "");
        testing.assertEqual($cancelled.name, "canc");
        assertStatus(
            only(sacctText(lineOf($rec, 7), job(7))),
            JobState.Timeout,
            "TIMEOUT",
            0,
            0,
            "sacct");
    }
    testing.assertEqual(only(sacctText(lineOf(SACCT_TEXT_V22, 5), job(5))).reason, "JobHeldUser");
    testing.assertEqual(len(sacctText("", job(1))), 0);
}

func testSacctTextRefusesASecondLineANameCouldAdd() {
    # a job named "x\n2|COMPLETED|0:0|None|debug|slurm|x" would add the second line
    def twice as string init "2|FAILED|1:0|None|debug|slurm|x\n2|COMPLETED|0:0|None|debug|slurm|x\n";
    try {
        sacctText($twice, job(2));
        missed("two sacct lines for one job");
    } catch (e) {
        assertMalformed($e, "sacct");
    }
}

func testSacctTextRefusesMalformedLines() {
    for (def out in [
        "1|COMPLETED|0|None|debug|slurm|ok\n",
        "1|COMPLETED|0:x|None|debug|slurm|ok\n",
        "1|COMPLETED|0:0|None|debug|slurm\n",
        "1.batch|COMPLETED|0:0|None|debug|slurm|batch\n",
        "1|DONE|0:0|None|debug|slurm|ok\n",
        "1|COMPLETED|99999999999999999999:0|None|debug|slurm|ok\n"
    ]) {
        try {
            sacctText($out, job(1));
            missed("sacct printed " + $out);
        } catch (e) {
            assertMalformed($e, "sacct");
        }
    }
}

func testScontrolOnBothVersions() {
    def sig as Status init only(scontrolText(SCONTROL_V24_SIG, job(3)));
    assertStatus($sig, JobState.Failed, "FAILED", 0, 9, "scontrol");
    testing.assertEqual($sig.reason, "RaisedSignal:9(Killed)");
    testing.assertEqual($sig.name, "sig");
    testing.assertEqual($sig.partition, "debug");
    testing.assertEqual($sig.nodes, "slurm");
    def held as Status init only(scontrolText(SCONTROL_V24_HOLD, job(5)));
    assertStatus($held, JobState.Pending, "PENDING", 0, 0, "scontrol");
    testing.assertEqual($held.nodes, "");
    testing.assertEqual($held.reason, "JobHeldUser");
    assertStatus(
        only(scontrolText(SCONTROL_V24_TO, job(7))),
        JobState.Timeout,
        "TIMEOUT",
        0,
        15,
        "scontrol");
    assertStatus(
        only(scontrolText(SCONTROL_V22_FAIL, job(2))),
        JobState.Failed,
        "FAILED",
        3,
        0,
        "scontrol");
    testing.assertEqual(len(scontrolText("", job(9))), 0);
    testing.assertEqual(len(scontrolText("", job(9))), 0);
}

func testScontrolReadsOneRecordAboutTheJob() {
    def both as string init SCONTROL_V24_HOLD + "\n" + SCONTROL_V24_SIG;
    for (def out in [$both, SCONTROL_V22_FAIL]) {
        try {
            scontrolText($out, job(3));
            missed("a record about another job, or two");
        } catch (e) {
            assertMalformed($e, "scontrol");
        }
    }
}

func testScontrolReadsKeysOnlyFromTheirOwnLines() {
    # Slurm 24.11.5, a job that exited 1 named "x JobState=COMPLETED ExitCode=0:0":
    # the name is the rest of the first line and never read for keys
    def named as string init strings.replace(
        strings.replace(
            SCONTROL_V22_FAIL,
            "JobName=fail",
            "JobName=x JobState=COMPLETED ExitCode=0:0"),
        "ExitCode=3:0",
        "ExitCode=1:0");
    def st as Status init only(scontrolText($named, job(2)));
    assertStatus($st, JobState.Failed, "FAILED", 1, 0, "scontrol");
    testing.assertEqual($st.name, "x JobState=COMPLETED ExitCode=0:0");
    testing.assertFalse(succeeded($st));
    # a name or comment with a newline that adds a line of the layout
    for (def fake in [
        "JobName=x\n   JobState=COMPLETED Reason=None Dependency=(null)",
        "JobName=x\n   Requeue=1 Restarts=0 BatchFlag=1 Reboot=0 ExitCode=0:0",
        "JobName=x\n\nJobId=9 JobName=y",
        "JobName=x\n   JobState=COMPLETED Reason=None\n   Requeue=1 Restarts=0 ExitCode=0:0\n\nJobId=9 JobName=y"
    ]) {
        try {
            scontrolText(strings.replace(SCONTROL_V22_FAIL, "JobName=fail", $fake), job(2));
            missed("scontrol output with a fake line: " + $fake);
        } catch (e) {
            assertMalformed($e, "scontrol");
        }
    }
}

func testScontrolRefusesMalformedRecords() {
    for (def out in [
        "No job here\n",
        "JobId=3\n   JobState=FAILED ExitCode=0:9\n",
        "JobId=3 JobName=x\n   Reason=None ExitCode=0:9\n",
        "JobId=3 JobName=x\n   JobState=FAILED Reason=None\n",
        "JobId=3 JobName=x\n   JobState=FAILED DerivedExitCode=0:9\n",
        "JobId=3 JobName=x\n   JobState=FAILED ExitCode=9\n"
    ]) {
        try {
            scontrolText($out, job(3));
            missed("scontrol printed " + $out);
        } catch (e) {
            assertMalformed($e, "scontrol");
        }
    }
}

# --- asking the cluster ---------------------------------------------------------------

func testStatusOfARunningJobAsksOnlySqueue() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", SQUEUE_JSON_V22_RUNNING, "", 0);
    def st as Status init status(fakeLocal("json", "yes"), job(4));
    assertStatus($st, JobState.Running, "RUNNING", 0, 0, "squeue");
    testing.assertEqual(calls($d), [["squeue", "--json", "--states=all", "--jobs=4"]]);
}

func testStatusInTheParsableFormat() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "4|RUNNING|None|debug|slurm|run\n", "", 0);
    def st as Status init status(fakeLocal("parsable", "yes"), job(4));
    testing.assertTrue($st.state == JobState.Running);
    testing.assertEqual(
        calls($d),
        [["squeue", "--noheader", "--states=all", "--jobs=4", "--format=%A|%T|%r|%P|%N|%j"]]);
}

func testStatusOfAnEndedJobReadsAccounting() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", SQUEUE_JSON_V24_FAIL, "", 0);
    answer($d, "sacct", SACCT_JSON_V24_FAIL, "", 0);
    def st as Status init status(fakeLocal("json", "yes"), job(2));
    assertStatus($st, JobState.Failed, "FAILED", 3, 0, "sacct");
    testing.assertEqual(
        calls($d),
        [["squeue", "--json", "--states=all", "--jobs=2"], ["sacct", "--json", "--jobs=2"]]);
}

func testStatusOfAJobTheControllerForgotReadsAccounting() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "", "slurm_load_jobs error: Invalid job id specified\n", 1);
    answer($d, "sacct", lineOf(SACCT_TEXT_V24, 7), "", 0);
    def st as Status init status(fakeLocal("parsable", "yes"), job(7));
    assertStatus($st, JobState.Timeout, "TIMEOUT", 0, 0, "sacct");
    testing.assertEqual(
        calls($d)[1],
        [
            "sacct",
            "--noheader",
            "--parsable2",
            "--allocations",
            "--jobs=7",
            "--format=JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName"
        ]);
}

func testStatusWithoutAccountingReadsScontrol() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", SQUEUE_JSON_V24_SIG, "", 0);
    answer($d, "scontrol", SCONTROL_V24_SIG, "", 0);
    def st as Status init status(fakeLocal("json", "no"), job(3));
    assertStatus($st, JobState.Failed, "FAILED", 0, 9, "scontrol");
    testing.assertEqual(commandsRun($d), ["squeue", "scontrol"]);
    testing.assertEqual(calls($d)[1], ["scontrol", "show", "job", "3"]);
}

func testStatusFallsBackToScontrolBeforeAccountingHasTheJob() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", SQUEUE_JSON_V24_OK, "", 0);
    answer($d, "sacct", SACCT_JSON_V24_NONE, "", 0);
    answer($d, "scontrol", "", "slurm_load_jobs error: Invalid job id specified\n", 1);
    def st as Status init status(fakeLocal("json", "yes"), job(1));
    assertStatus($st, JobState.Completed, "COMPLETED", 0, 0, "squeue");
    testing.assertEqual(commandsRun($d), ["squeue", "sacct", "scontrol"]);
}

func testStatusOfAnUnknownJob() {
    for (def accounting in ["yes", "no"]) {
        def d as string init fakeDir();
        answer($d, "squeue", "", "slurm_load_jobs error: Invalid job id specified\n", 1);
        answer($d, "sacct", SACCT_JSON_V24_NONE, "", 0);
        answer($d, "scontrol", "", "slurm_load_jobs error: Invalid job id specified\n", 1);
        try {
            status(fakeLocal("json", $accounting), job(999999));
            missed("an unknown job had a status");
        } catch (e) {
            assertSlurm($e, "unknown");
        }
        fs.removeAll($d);
    }
}

func testStatusPassesCommandFailuresOn() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "", "squeue: error: Unable to contact slurm controller\n", 1);
    try {
        status(fakeLocal("json", "yes"), job(1));
        missed("a failed squeue");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "squeue");
    }
    answer($d, "squeue", SQUEUE_JSON_V24_OK, "", 0);
    answer($d, "sacct", "", "Slurm accounting storage is disabled\n", 1);
    try {
        status(fakeLocal("json", "yes"), job(1));
        missed("a failed sacct");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "sacct");
        testing.assertTrue(strings.endsWith($e.message, "Slurm accounting storage is disabled"));
    }
}

func testStatusPassesTheClusterOfTheJob() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "CLUSTER: jtest\n" + SQUEUE_JSON_V24_OK, "", 0);
    answer($d, "sacct", SACCT_JSON_V24_OK, "", 0);
    status(fakeLocal("json", "yes"), Job{id: 1, cluster: "jtest"});
    testing.assertEqual(
        calls($d),
        [
            ["squeue", "-M", "jtest", "--json", "--states=all", "--jobs=1"],
            ["sacct", "-M", "jtest", "--json", "--jobs=1"]
        ]);
}

func testStatusDetectsWhenTheClusterIsOpen() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scontrol", CONFIG_V22, "", 0);
    answer($d, "squeue", "4|RUNNING|None|debug|slurm|run\n", "", 0);
    status(Cluster{}, job(4));
    testing.assertEqual(commandsRun($d), ["scontrol", "squeue"]);
    testing.assertEqual(calls($d)[1][1], "--noheader");
}

func testStatusOverSsh() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", SQUEUE_JSON_V24_HOLD, "", 0);
    def st as Status init status(fakeRemote(), job(5));
    testing.assertTrue($st.state == JobState.Pending);
    testing.assertEqual(len(callsIn($d, "ssh.log")), 1);
}

func testFinalSkipsSqueue() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sacct", SACCT_JSON_V24_SIG, "", 0);
    assertStatus(final(fakeLocal("json", "yes"), job(3)), JobState.Failed, "FAILED", 0, 9, "sacct");
    testing.assertEqual(commandsRun($d), ["sacct"]);
}

# --- wait ----------------------------------------------------------------------------------

func testWaitPollsUntilTheJobEnds() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answerCall($d, "squeue", 1, "9|PENDING|Priority|debug||w\n", 0);
    answerCall($d, "squeue", 2, "9|RUNNING|None|debug|slurm|w\n", 0);
    answerCall($d, "squeue", 3, "9|COMPLETED|None|debug|slurm|w\n", 0);
    answer($d, "sacct", "9|COMPLETED|0:0|None|debug|slurm|w\n", "", 0);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 10;
    def st as Status init wait($c, job(9), 30000);
    assertStatus($st, JobState.Completed, "COMPLETED", 0, 0, "sacct");
    testing.assertEqual(commandsRun($d), ["squeue", "squeue", "squeue", "sacct"]);
}

func testWaitStopsAtItsDeadlineAndLeavesTheJob() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "9|RUNNING|None|debug|slurm|w\n", "", 0);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 50;
    $c.maxPollMs = 50;
    def start as time.Time init time.now();
    try {
        wait($c, job(9), 300);
        missed("a running job ended the wait");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertTrue(strings.contains($e.message, "RUNNING"));
    }
    testing.assertTrue(since($start) < 3000);
    testing.assertFalse(lists.contains(commandsRun($d), "scancel"));
    testing.assertTrue(len(calls($d)) >= 3);
}

func testWaitRefusesANonPositiveTimeout() {
    for (def ms in [0, -1]) {
        try {
            wait(fakeLocal("json", "yes"), job(1), $ms);
            missed("wait took a timeout of " + convert.toString($ms));
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testStatusPrefersTheControllerWhileAccountingLags() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", lineOf(SQUEUE_TEXT_V24, 2), "", 0);
    answer($d, "sacct", "2|RUNNING|0:0|None|debug|slurm|fail\n", "", 0);
    answer($d, "scontrol", SCONTROL_V22_FAIL, "", 0);
    def st as Status init status(fakeLocal("parsable", "yes"), job(2));
    assertStatus($st, JobState.Failed, "FAILED", 3, 0, "scontrol");
    testing.assertEqual(commandsRun($d), ["squeue", "sacct", "scontrol"]);
}

func testFinalJsonWithoutAnExitCodeIsMalformed() {
    for (def member in [
        "",
        ', "exit_code": null',
        ', "exit_code": {"status": "COMPLETED"}',
        ', "exit_code": {"status": "COMPLETED", "return_code": {"set": false, "infinite": false, "number": 0}}',
        ', "exit_code": {"status": "COMPLETED", "return_code": null, "signal": {"signal_id": 0}}'
    ]) {
        def out as string init '{"jobs": [{"job_id": 4, "state": {"current": "COMPLETED"}' +
            $member +
            '}]}';
        try {
            sacctJson($out, job(4));
            missed("a COMPLETED record without an exit code: " + $member);
        } catch (e) {
            assertMalformed($e, "sacct");
        }
        def queued as string init '{"jobs": [{"job_id": 4, "job_state": ["COMPLETED"]' + $member +
            '}]}';
        try {
            squeueJson($queued, job(4));
            missed("a COMPLETED squeue record without an exit code: " + $member);
        } catch (e) {
            assertMalformed($e, "squeue");
        }
    }
    # a running job has no exit code yet
    def running as Status init only(
        squeueJson('{"jobs": [{"job_id": 4, "job_state": ["RUNNING"]}]}', job(4)));
    testing.assertEqual($running.state, JobState.Running);
}

func testTextOutputWithACarriageReturnIsMalformed() {
    try {
        squeueText("9|RUNNING|None|debug|slurm|w\r\n", job(9));
        missed("CRLF squeue output");
    } catch (e) {
        assertMalformed($e, "squeue");
    }
    try {
        sacctText("9|COMPLETED|0:0|None|debug|slurm|w\r\n", job(9));
        missed("CRLF sacct output");
    } catch (e) {
        assertMalformed($e, "sacct");
    }
    try {
        scontrolText(strings.replace(SCONTROL_V22_FAIL, "\n", "\r\n"), job(2));
        missed("CRLF scontrol output");
    } catch (e) {
        assertMalformed($e, "scontrol");
    }
}

func testWaitDeadlineHoldsWhenSqueueHangs() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "9|RUNNING|None|debug|slurm|w\n", "", 0);
    fs.writeString($d + "/squeue.sleep", "3");
    def c as Cluster init fakeLocal("parsable", "yes");
    def start as time.Time init time.now();
    try {
        wait($c, job(9), 500);
        missed("a hanging squeue ended the wait");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertTrue(strings.startsWith($e.message, "slurm: job 9"));
    }
    testing.assertTrue(since($start) < 2000);
}

func testWaitSurvivesFailedPolls() {
    # locally squeue fails, over ssh its exit 255 is a lost connection
    for (def remote in [false, true]) {
        def d as string init fakeDir();
        defer fs.removeAll($d);
        # four failures in a row, a state, four more, the end
        for (def n in 1..11) {
            answerCall($d, "squeue", $n, "", 255);
        }
        answerCall($d, "squeue", 5, "9|RUNNING|None|debug|slurm|w\n", 0);
        answerCall($d, "squeue", 10, "9|COMPLETED|None|debug|slurm|w\n", 0);
        answer($d, "sacct", "9|COMPLETED|0:0|None|debug|slurm|w\n", "", 0);
        def c as Cluster init fakeLocal("parsable", "yes");
        if ($remote) {
            $c = fakeRemote();
            $c.format = "parsable";
        }
        $c.pollMs = 1;
        $c.maxPollMs = 5;
        testing.assertTrue(succeeded(wait($c, job(9), 60000)));
        testing.assertEqual(len(commandsRun($d)), 11);
    }
}

func testWaitGivesUpAfterFailuresInARow() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "", "squeue: error: Unable to contact slurm controller\n", 1);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 1;
    $c.maxPollMs = 5;
    try {
        wait($c, job(9), math.MAX_INT);
        missed("a squeue that always fails ended the wait");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "squeue");
    }
    testing.assertEqual(len(calls($d)), MAX_POLL_FAILURES);
}

func testWaitRepeatsAPollThatRanOutOfItsOwnTime() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answerCall($d, "squeue", 1, "", 0);
    fs.writeString($d + "/squeue.1.sleep", "5");
    answer($d, "squeue", "9|COMPLETED|None|debug|slurm|w\n", "", 0);
    answer($d, "sacct", "9|COMPLETED|0:0|None|debug|slurm|w\n", "", 0);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 1;
    $c.timeoutMs = 1000;
    testing.assertTrue(succeeded(wait($c, job(9), 60000)));
}

func testWaitDeadlineHoldsWhilePollsFail() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "", "squeue: error: Unable to contact slurm controller\n", 1);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 400;
    def start as time.Time init time.now();
    try {
        wait($c, job(9), 600);
        missed("failing polls ended the wait");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertTrue(strings.contains($e.message, "Unable to contact"));
    }
    testing.assertTrue(since($start) < 3000);
}

func testWaitPassesOtherErrorsAtOnce() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "squeue", "nonsense\n", "", 0);
    def c as Cluster init fakeLocal("parsable", "yes");
    $c.pollMs = 1;
    try {
        wait($c, job(9), 60000);
        missed("malformed output ended the wait");
    } catch (e) {
        assertMalformed($e, "squeue");
    }
    testing.assertEqual(len(calls($d)), 1);
    $c.maxOutput = 4;
    try {
        wait($c, job(9), 60000);
        missed("output past the cap ended the wait");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
    }
    testing.assertEqual(len(calls($d)), 2);
    def bad as Cluster init fakeRemote();
    $bad.host.port = 70000;
    try {
        wait($bad, job(9), 60000);
        missed("a refused host ended the wait");
    } catch (e) {
        testing.assertEqual($e.kind, "ssh");
    }
    testing.assertEqual(len(calls($d)), 2);
}

func testStatusWithoutAccountingIsNotFooledByTheJobName() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    # Slurm 24.11.5 without accounting: a job that exited 1, named to look done
    answer($d, "squeue", "", "slurm_load_jobs error: Invalid job id specified\n", 1);
    def record as string init strings.replace(
        strings.replace(
            SCONTROL_V22_FAIL,
            "JobName=fail",
            "JobName=x JobState=COMPLETED ExitCode=0:0"),
        "ExitCode=3:0",
        "ExitCode=1:0");
    answer($d, "scontrol", $record, "", 0);
    def st as Status init status(fakeLocal("parsable", "no"), job(2));
    testing.assertEqual($st.state, JobState.Failed);
    testing.assertEqual($st.exitCode, 1);
    testing.assertFalse(succeeded($st));
}
