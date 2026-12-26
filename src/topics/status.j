# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - status: job states, reading `squeue`, `sacct` and `scontrol show
# job` (JSON and fixed fields), `status`, `final` and `wait`. Spliced into
# slurm.j via include.

# what `squeue` and `scontrol` print for a job the controller does not
# know (ESLURM_INVALID_JOB_ID); Slurm gives no other sign
def const INVALID_JOB as string init "Invalid job id specified";

# the error number of `sacct --json` for a query without a record
def const NOTHING_FOUND as int init 9003;

# the `squeue` fields of the parsable format, the name last as it may hold `|`
def const SQUEUE_FORMAT as string init "--format=%A|%T|%r|%P|%N|%j";

# the `sacct` fields of the parsable format, the name last
def const SACCT_FORMAT as string init "--format=JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName";

# the line `squeue -M` writes before its JSON on newer versions
def const CLUSTER_LINE as string init '^CLUSTER: [A-Za-z0-9_.-]+\n';

/** Failed polls in a row after which `wait` gives up. */
export def const MAX_POLL_FAILURES as int init 5;

# a Slurm state word
def const STATE_WORD as string init '^[A-Z_]+$';

# an `exit:signal` pair
def const EXIT_PAIR as string init '^([0-9]+):([0-9]+)$';

/**
 * A job's state as Slurm names it. The base states are Pending, Running,
 * Suspended, Completed, Cancelled, Failed, Timeout, NodeFail, Preempted,
 * BootFail, Deadline and OutOfMemory; the text formats print some flags in
 * their place: Completing, Configuring, Requeued, RequeueHold, RequeueFed,
 * Resizing, ResvDelHold, Revoked, Signaling, SpecialExit, StageOut and
 * Stopped.
 */
export def enum JobState {
    Pending,
    Running,
    Suspended,
    Completing,
    Configuring,
    Completed,
    Cancelled,
    Failed,
    Timeout,
    OutOfMemory,
    NodeFail,
    Preempted,
    BootFail,
    Deadline,
    Requeued,
    RequeueHold,
    RequeueFed,
    Resizing,
    ResvDelHold,
    Revoked,
    Signaling,
    SpecialExit,
    StageOut,
    Stopped
};

# the states a job does not leave
def const FINAL_STATES as list of JobState init [
    JobState.Completed,
    JobState.Cancelled,
    JobState.Failed,
    JobState.Timeout,
    JobState.OutOfMemory,
    JobState.NodeFail,
    JobState.Preempted,
    JobState.BootFail,
    JobState.Deadline,
    JobState.Revoked
];

/**
 * What a job is doing or how it ended.
 *
 * @field job {Job} the job
 * @field name {string} its name
 * @field state {JobState} its state
 * @field stateName {string} the state as Slurm prints it, such as `"OUT_OF_MEMORY"`
 * @field flags {list of string} the state flags the JSON formats list after the base state, such
 *   as `"COMPLETING"`; empty for the text formats
 * @field reason {string} why it waits or ended, as Slurm prints it (`"None"` for none, `""` where
 *   the source has no reason)
 * @field exitCode {int} the exit code of the batch script, 0 while it runs
 * @field signal {int} the signal that ended it, 0 for none
 * @field partition {string} its partition
 * @field nodes {string} its nodes, `""` before it has any
 * @field source {string} where it was read: `"squeue"`, `"sacct"` or `"scontrol"`
 */
export def struct Status {
    job as Job,
    name as string,
    state as JobState,
    stateName as string,
    flags as list of string,
    reason as string,
    exitCode as int,
    signal as int,
    partition as string,
    nodes as string,
    source as string
};

/**
 * The state a Slurm state word names.
 *
 * @param word {string} the word, such as `"COMPLETED"`
 * @param command {string} the command that printed it, for the message
 * @return {JobState} the state
 * @throws {SlurmError} kind "slurm" (reason "data") for a word Slurm does not use
 */
func stateOf(word as string, command as string) {
    match ($word) {
        when "PENDING" { return JobState.Pending; }
        when "RUNNING" { return JobState.Running; }
        when "SUSPENDED" { return JobState.Suspended; }
        when "COMPLETING" { return JobState.Completing; }
        when "CONFIGURING" { return JobState.Configuring; }
        when "COMPLETED" { return JobState.Completed; }
        when "CANCELLED" { return JobState.Cancelled; }
        when "FAILED" { return JobState.Failed; }
        when "TIMEOUT" { return JobState.Timeout; }
        when "OUT_OF_MEMORY" { return JobState.OutOfMemory; }
        when "NODE_FAIL" { return JobState.NodeFail; }
        when "PREEMPTED" { return JobState.Preempted; }
        when "BOOT_FAIL" { return JobState.BootFail; }
        when "DEADLINE" { return JobState.Deadline; }
        when "REQUEUED" { return JobState.Requeued; }
        when "REQUEUE_HOLD" { return JobState.RequeueHold; }
        when "REQUEUE_FED" { return JobState.RequeueFed; }
        when "RESIZING" { return JobState.Resizing; }
        when "RESV_DEL_HOLD" { return JobState.ResvDelHold; }
        when "REVOKED" { return JobState.Revoked; }
        when "SIGNALING" { return JobState.Signaling; }
        when "SPECIAL_EXIT" { return JobState.SpecialExit; }
        when "STAGE_OUT" { return JobState.StageOut; }
        when "STOPPED" { return JobState.Stopped; }
    }
    malformed($command, "unknown job state " + shown($word));
}

/**
 * Whether a job has ended for good: Completed, Cancelled, Failed, Timeout,
 * OutOfMemory, NodeFail, Preempted, BootFail, Deadline or Revoked, and no
 * `COMPLETING` flag (its epilog still runs). A requeued, held or stopped
 * job has not.
 *
 * @param st {Status} the status
 * @return {bool} whether it is final
 * @example
 *   if (slurm.isFinal($st)) {
 *       io.printf("%s\n", $st.stateName);
 *   }
 */
export func isFinal(st as Status) as bool {
    if (lists.contains($st.flags, "COMPLETING")) {
        return false;
    }
    return lists.contains(FINAL_STATES, $st.state);
}

/**
 * Whether a job ended Completed with exit code 0 and no signal.
 *
 * @param st {Status} the status
 * @return {bool} whether it succeeded
 * @example
 *   if (not slurm.succeeded($st)) {
 *       io.printf("job %d: %s, exit %d:%d\n", $st.job.id, $st.stateName, $st.exitCode, $st.signal);
 *   }
 */
export func succeeded(st as Status) as bool {
    return $st.state == JobState.Completed and $st.exitCode == 0 and $st.signal == 0 and
        isFinal($st);
}

/**
 * A status from its parts, the state checked.
 *
 * @param j {Job} the job
 * @param words {list of string} the base state, then its flags
 * @param command {string} the command, for the message and `source`
 * @return {Status} the status, without name, reason, exit, partition or nodes
 * @throws {SlurmError} kind "slurm" (reason "data") for an unknown state
 */
func statusOf(j as Job, words as list of string, command as string) {
    if (len($words) == 0) {
        malformed($command, "a job without a state");
    }
    for (def w in $words) {
        if (not regex.matches(STATE_WORD, $w)) {
            malformed($command, "a job state " + shown($w));
        }
    }
    def source as string init $command;
    return Status{
        job: $j,
        name: "",
        state: stateOf($words[0], $command),
        stateName: $words[0],
        flags: $words[1..],
        reason: "",
        exitCode: 0,
        signal: 0,
        partition: "",
        nodes: "",
        source: $source
    };
}

/**
 * A node list as the deck reports it: `""` for none.
 *
 * @param s {string} the list as Slurm prints it
 * @return {string} the list, `""` for `None assigned` and `(null)`
 */
func nodesOf(s as string) {
    if ($s == "None assigned" or $s == "(null)") {
        return "";
    }
    return $s;
}

/**
 * Exit code and signal from an `exit:signal` pair.
 *
 * @param s {string} the pair, such as `"0:9"`
 * @param command {string} the command, for the message
 * @return {list of int} the exit code, then the signal
 * @throws {SlurmError} kind "slurm" (reason "data") if it is not such a pair
 */
func exitPair(s as string, command as string) {
    def m as regex.Match init regex.find(EXIT_PAIR, $s);
    if ($m.start == -1) {
        malformed($command, "an exit code " + shown($s) + ", not exit:signal");
    }
    def out as list of int init [];
    for (def g in $m.groups) {
        try {
            $out[] = convert.toInt($g);
        } catch (e) {
            malformed($command, "an exit code " + shown($s) + " out of range");
        }
    }
    return $out;
}

# --- JSON -------------------------------------------------------------------

/**
 * Decode JSON output, without the `CLUSTER:` line `-M` writes before it.
 *
 * @param s {string} the output
 * @param command {string} the command, for the message
 * @return {json.Value} the document, a map
 * @throws {SlurmError} kind "slurm" (reason "data") if it is not a JSON object
 * @throws {Error} kind "limit" past the decoder's caps
 */
func decoded(s as string, command as string) {
    def t as string init $s;
    def m as regex.Match init regex.find(CLUSTER_LINE, $t);
    if ($m.start == 0) {
        $t = $t[$m.end..];
    }
    def v as json.Value;
    try {
        $v = json.decode($t);
    } catch (e) {
        if ($e.kind == "limit") {
            throw Error{kind: "limit", message: "slurm: " + $command + ": " + $e.message};
        }
        malformed($command, "not JSON: " + cleaned($e.message, 200));
    }
    if (json.typeOf($v) != "map") {
        malformed($command, "JSON that is not an object");
    }
    return $v;
}

/**
 * A string member, `""` when it is missing.
 *
 * @param v {json.Value} the document
 * @param ptr {string} the member's JSON pointer
 * @param command {string} the command, for the message
 * @return {string} its value
 * @throws {SlurmError} kind "slurm" (reason "data") if it is there and not a string
 */
func jsonText(v as json.Value, ptr as string, command as string) {
    def t as string init json.typeOf($v, $ptr);
    if ($t == "missing" or $t == "null") {
        return "";
    }
    if ($t != "string") {
        malformed($command, $ptr + " is " + $t + ", not a string");
    }
    return json.asString($v, $ptr);
}

/**
 * A number member: a plain integer, or `{set, infinite, number}` (Slurm
 * 23.02 on), which reads as 0 when not set; null and missing read as 0.
 *
 * @param v {json.Value} the document
 * @param ptr {string} the member's JSON pointer
 * @param command {string} the command, for the message
 * @return {int} its value
 * @throws {SlurmError} kind "slurm" (reason "data") for any other shape
 */
func jsonNumber(v as json.Value, ptr as string, command as string) {
    def t as string init json.typeOf($v, $ptr);
    if ($t == "missing" or $t == "null") {
        return 0;
    }
    if ($t == "int") {
        return json.asInt($v, $ptr);
    }
    if ($t == "map" and json.typeOf($v, $ptr + "/set") == "bool" and
        json.typeOf($v, $ptr + "/number") == "int") {
        if (not json.asBool($v, $ptr + "/set")) {
            return 0;
        }
        return json.asInt($v, $ptr + "/number");
    }
    malformed($command, $ptr + " is not an integer");
}

/**
 * A state member: one word (Slurm 21.08 and 22.05) or a list of words, the
 * base state first (23.02 on).
 *
 * @param v {json.Value} the document
 * @param ptr {string} the member's JSON pointer
 * @param command {string} the command, for the message
 * @return {list of string} the words
 * @throws {SlurmError} kind "slurm" (reason "data") for any other shape
 */
func jsonStates(v as json.Value, ptr as string, command as string) {
    def t as string init json.typeOf($v, $ptr);
    if ($t == "string") {
        return [json.asString($v, $ptr)];
    }
    if ($t == "list") {
        def out as list of string init [];
        for (def i in 0..json.length($v, $ptr)) {
            def p as string init $ptr + "/" + convert.toString($i);
            if (json.typeOf($v, $p) != "string") {
                malformed($command, $p + " is not a string");
            }
            $out[] = json.asString($v, $p);
        }
        return $out;
    }
    malformed($command, $ptr + " is " + $t + ", not a job state");
}

/**
 * Exit code and signal from an exit member: a wait status (squeue in
 * Slurm 21.08 and 22.05) or `{status, return_code, signal}`. A member that
 * is missing or null, or a map with neither a set `return_code` nor a
 * signal, gives no exit code: the third number is then 0, else 1.
 *
 * @param v {json.Value} the document
 * @param ptr {string} the member's JSON pointer
 * @param command {string} the command, for the message
 * @return {list of int} the exit code, the signal, and 1 when the code is known
 * @throws {SlurmError} kind "slurm" (reason "data") for any other shape
 */
func jsonExit(v as json.Value, ptr as string, command as string) {
    def t as string init json.typeOf($v, $ptr);
    if ($t == "missing" or $t == "null") {
        return [0, 0, 0];
    }
    if ($t == "int") {
        def w as int init json.asInt($v, $ptr);
        if (($w & 0x7f) != 0) {
            return [0, $w & 0x7f, 1];
        }
        return [($w >> 8) & 0xff, 0, 1];
    }
    if ($t != "map") {
        malformed($command, $ptr + " is " + $t + ", not an exit code");
    }
    def rc as string init $ptr + "/return_code";
    def known as int init 1;
    if (json.typeOf($v, $rc) == "missing" or json.typeOf($v, $rc) == "null" or
        (json.typeOf($v, $rc) == "map" and json.typeOf($v, $rc + "/set") == "bool" and
        not json.asBool($v, $rc + "/set"))) {
        $known = 0;
    }
    def code as int init jsonNumber($v, $rc, $command);
    def sig as int init 0;
    if (json.has($v, $ptr + "/signal/id")) {
        $sig = jsonNumber($v, $ptr + "/signal/id", $command);
    } elseif (json.has($v, $ptr + "/signal/signal_id")) {
        $sig = jsonNumber($v, $ptr + "/signal/signal_id", $command);
    }
    if ($sig != 0) {
        $known = 1;
    }
    return [$code, $sig, $known];
}

/**
 * Refuse a final record without an exit code: reading it as 0 would make a
 * failed job look successful.
 *
 * @param st {Status} the record
 * @param code {list of int} what `jsonExit` read
 * @param command {string} the command, for the message
 * @throws {SlurmError} kind "slurm" (reason "data") if the job ended and its exit code is unknown
 */
func needExit(st as Status, code as list of int, command as string) {
    if ($code[2] == 0 and isFinal($st)) {
        malformed(
            $command,
            "job " + convert.toString($st.job.id) + " is " + $st.stateName +
                " without an exit code");
    }
}

/**
 * The `errors` a JSON answer lists, other than the error numbers given.
 *
 * @param v {json.Value} the document
 * @param ignored {list of int} error numbers that are no error
 * @param command {string} the command, for the message
 * @throws {SlurmError} kind "slurm" (reason "data") naming the first other error
 */
func jsonErrors(v as json.Value, ignored as list of int, command as string) {
    def t as string init json.typeOf($v, "/errors");
    if ($t == "missing") {
        return;
    }
    if ($t != "list") {
        malformed($command, "/errors is not a list");
    }
    for (def i in 0..json.length($v, "/errors")) {
        def p as string init "/errors/" + convert.toString($i);
        if (lists.contains($ignored, jsonNumber($v, $p + "/error_number", $command))) {
            continue;
        }
        def why as string init jsonText($v, $p + "/error", $command);
        if ($why == "") {
            $why = jsonText($v, $p + "/description", $command);
        }
        failWith(
            "data",
            $command + ": the answer reports an error: " + cleaned($why, 300),
            $command,
            0,
            "");
    }
}

/**
 * The records of a job in a JSON answer's `jobs` list.
 *
 * @param v {json.Value} the document
 * @param j {Job} the job
 * @param command {string} the command, for the message
 * @return {list of string} the JSON pointers of its records, in order
 * @throws {SlurmError} kind "slurm" (reason "data") if there is no `jobs` list or a job id is no
 *   integer
 */
func jsonRecords(v as json.Value, j as Job, command as string) {
    if (json.typeOf($v, "/jobs") != "list") {
        malformed($command, "no jobs list");
    }
    def out as list of string init [];
    for (def i in 0..json.length($v, "/jobs")) {
        def p as string init "/jobs/" + convert.toString($i);
        if (json.typeOf($v, $p + "/job_id") != "int") {
            malformed($command, $p + "/job_id is not an integer");
        }
        if (json.asInt($v, $p + "/job_id") == $j.id) {
            $out[] = $p;
        }
    }
    return $out;
}

/**
 * The job's record in `squeue --json` output. Slurm 21.08 and 22.05 list
 * every job whatever `--jobs` says, so the record is picked by id.
 *
 * @param s {string} the output
 * @param j {Job} the job
 * @return {list of Status} the status, or empty if the job is not listed
 * @throws {SlurmError} kind "slurm" (reason "data") for output that is not such JSON or lists the
 *   job twice
 */
func squeueJson(s as string, j as Job) {
    def v as json.Value init decoded($s, "squeue");
    jsonErrors($v, [], "squeue");
    def found as list of string init jsonRecords($v, $j, "squeue");
    if (len($found) == 0) {
        return [];
    }
    if (len($found) > 1) {
        malformed("squeue", "job " + convert.toString($j.id) + " is listed twice");
    }
    def p as string init $found[0];
    def st as Status init statusOf($j, jsonStates($v, $p + "/job_state", "squeue"), "squeue");
    def code as list of int init jsonExit($v, $p + "/exit_code", "squeue");
    $st.name = jsonText($v, $p + "/name", "squeue");
    $st.reason = jsonText($v, $p + "/state_reason", "squeue");
    $st.partition = jsonText($v, $p + "/partition", "squeue");
    $st.nodes = nodesOf(jsonText($v, $p + "/nodes", "squeue"));
    $st.exitCode = $code[0];
    $st.signal = $code[1];
    needExit($st, $code, "squeue");
    return [$st];
}

/**
 * The job's record in `sacct --json` output: the last one when a requeued
 * job has several.
 *
 * @param s {string} the output
 * @param j {Job} the job
 * @return {list of Status} the status, or empty if accounting has no record
 * @throws {SlurmError} kind "slurm" (reason "data") for output that is not such JSON
 */
func sacctJson(s as string, j as Job) {
    def v as json.Value init decoded($s, "sacct");
    jsonErrors($v, [NOTHING_FOUND], "sacct");
    def found as list of string init jsonRecords($v, $j, "sacct");
    if (len($found) == 0) {
        return [];
    }
    def p as string init $found[len($found) - 1];
    def st as Status init statusOf($j, jsonStates($v, $p + "/state/current", "sacct"), "sacct");
    def code as list of int init jsonExit($v, $p + "/exit_code", "sacct");
    $st.name = jsonText($v, $p + "/name", "sacct");
    $st.reason = jsonText($v, $p + "/state/reason", "sacct");
    $st.partition = jsonText($v, $p + "/partition", "sacct");
    $st.nodes = nodesOf(jsonText($v, $p + "/nodes", "sacct"));
    $st.exitCode = $code[0];
    $st.signal = $code[1];
    needExit($st, $code, "sacct");
    return [$st];
}

# --- fixed fields ------------------------------------------------------------

/**
 * The non-empty lines of a command's output, which must not hold a
 * carriage return.
 *
 * @param s {string} the text
 * @param command {string} the command, for the message
 * @return {list of string} its lines without empty ones
 * @throws {SlurmError} kind "slurm" (reason "data") for a carriage return
 */
func linesOf(s as string, command as string) {
    if (strings.contains($s, "\r")) {
        malformed($command, "a carriage return in the output");
    }
    def out as list of string init [];
    for (def line in strings.split($s, "\n")) {
        if ($line != "") {
            $out[] = $line;
        }
    }
    return $out;
}

/**
 * A `|`-separated line split into a fixed number of fields, the last one
 * keeping any `|` it holds (a job name may).
 *
 * @param line {string} the line
 * @param count {int} the number of fields
 * @param j {Job} the job the line must be about
 * @param command {string} the command, for the message
 * @return {list of string} the fields
 * @throws {SlurmError} kind "slurm" (reason "data") for too few fields or another job id
 */
func fieldsOf(line as string, count as int, j as Job, command as string) {
    def parts as list of string init strings.split($line, "|");
    if (len($parts) < $count) {
        malformed(
            $command,
            "a line with " + convert.toString(len($parts)) + " fields, not " +
                convert.toString($count) + ": " + shown($line));
    }
    def out as list of string init $parts[..$count - 1];
    $out[] = strings.join($parts[$count - 1..], "|");
    if ($out[0] != convert.toString($j.id)) {
        malformed(
            $command,
            "a line about job " + shown($out[0]) + ", not " +
                convert.toString($j.id));
    }
    return $out;
}

/**
 * The job's line in `squeue` output in the parsable format
 * (`%A|%T|%r|%P|%N|%j`).
 *
 * @param s {string} the output
 * @param j {Job} the job
 * @return {list of Status} the status, or empty for no line
 * @throws {SlurmError} kind "slurm" (reason "data") for a malformed line, another job or two lines
 */
func squeueText(s as string, j as Job) {
    def lines as list of string init linesOf($s, "squeue");
    if (len($lines) == 0) {
        return [];
    }
    if (len($lines) > 1) {
        malformed("squeue", "job " + convert.toString($j.id) + " is listed twice");
    }
    def f as list of string init fieldsOf($lines[0], 6, $j, "squeue");
    def st as Status init statusOf($j, [$f[1]], "squeue");
    $st.reason = $f[2];
    $st.partition = $f[3];
    $st.nodes = nodesOf($f[4]);
    $st.name = $f[5];
    return [$st];
}

/**
 * The job's line in `sacct --parsable2` output
 * (`JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName`), one line
 * (`--allocations`, no `--duplicates`): more is malformed, as a name with a
 * newline could add a line. `CANCELLED by 1000` reads as `CANCELLED`.
 *
 * @param s {string} the output
 * @param j {Job} the job
 * @return {list of Status} the status, or empty for no line
 * @throws {SlurmError} kind "slurm" (reason "data") for a malformed line or another job
 */
func sacctText(s as string, j as Job) {
    def lines as list of string init linesOf($s, "sacct");
    if (len($lines) == 0) {
        return [];
    }
    if (len($lines) > 1) {
        malformed("sacct", "job " + convert.toString($j.id) + " is listed twice");
    }
    def f as list of string init fieldsOf($lines[0], 7, $j, "sacct");
    def state as string init $f[1];
    def at as int init strings.indexOf($state, " ");
    if ($at > 0) {
        $state = $state[..$at];
    }
    def st as Status init statusOf($j, [$state], "sacct");
    def code as list of int init exitPair($f[2], "sacct");
    $st.exitCode = $code[0];
    $st.signal = $code[1];
    $st.reason = $f[3];
    $st.partition = $f[4];
    $st.nodes = nodesOf($f[5]);
    $st.name = $f[6];
    return [$st];
}

/**
 * The `Key=value` words of the record line that starts with a key, after
 * its indentation. Only a line of the record's own layout is read: the
 * first line (`JobId=... JobName=...`, the name the rest of it) never.
 *
 * @param lines {list of string} the record's lines after the first
 * @param key {string} the key the line starts with
 * @return {map of string to string} the line's words, key to value; empty when no line starts
 *   with the key
 * @throws {SlurmError} kind "slurm" (reason "data") if two lines start with it, as a name or a
 *   comment holding a newline would make
 */
func scontrolLine(lines as list of string, key as string) {
    def out as map of string to string init {};
    def found as int init 0;
    for (def line in $lines) {
        def t as string init strings.trimLeft($line);
        if (not strings.startsWith($t, $key + "=")) {
            continue;
        }
        $found = $found + 1;
        for (def word in strings.split($t, " ")) {
            def at as int init strings.indexOf($word, "=");
            if ($at > 0 and not maps.has($out, $word[..$at])) {
                $out[$word[..$at]] = $word[$at + 1..];
            }
        }
    }
    if ($found > 1) {
        malformed("scontrol", "the record has " + convert.toString($found) + " " + $key + " lines");
    }
    return $out;
}

/**
 * The job's record in `scontrol show job` output, read by its layout: the
 * first line `JobId=ID JobName=NAME` (the name is the rest of the line),
 * then `JobState` and `Reason` from the line that starts with `JobState=`,
 * `ExitCode` from the one that starts with `Requeue=`, `Partition` and
 * `NodeList` from their own lines. A key inside a value (a job name such as
 * `x JobState=COMPLETED`) is never read. The output must hold exactly one
 * record, about this job, with each of those lines once.
 *
 * @param s {string} the output
 * @param j {Job} the job
 * @return {list of Status} the status, or empty for no output
 * @throws {SlurmError} kind "slurm" (reason "data") for a record about another job, more than
 *   one record, or a record without its `JobState` or `ExitCode` line
 */
func scontrolText(s as string, j as Job) {
    if (strings.contains($s, "\r")) {
        malformed("scontrol", "a carriage return in the output");
    }
    def t as string init strings.trim($s);
    if ($t == "") {
        return [];
    }
    def records as list of string init strings.split($t, "\n\n");
    if (len($records) > 1) {
        malformed("scontrol", "more than one record for job " + convert.toString($j.id));
    }
    def lines as list of string init strings.split(strings.trim($records[0]), "\n");
    def head as regex.Match init regex.find('^JobId=([0-9]+) JobName=(.*)$', $lines[0]);
    if ($head.start == -1) {
        malformed(
            "scontrol",
            "a record that does not start with JobId and JobName: " + shown($lines[0]));
    }
    if ($head.groups[0] != convert.toString($j.id)) {
        malformed(
            "scontrol",
            "a record about job " + shown($head.groups[0]) + ", not " +
                convert.toString($j.id));
    }
    def rest as list of string init $lines[1..];
    def state as map of string to string init scontrolLine($rest, "JobState");
    def requeue as map of string to string init scontrolLine($rest, "Requeue");
    if (not maps.has($state, "JobState") or not maps.has($requeue, "ExitCode")) {
        malformed("scontrol", "a record without its JobState or ExitCode line");
    }
    def st as Status init statusOf($j, [$state["JobState"]], "scontrol");
    def pair as list of int init exitPair($requeue["ExitCode"], "scontrol");
    $st.name = $head.groups[1];
    $st.exitCode = $pair[0];
    $st.signal = $pair[1];
    if (maps.has($state, "Reason")) {
        $st.reason = $state["Reason"];
    }
    def part as map of string to string init scontrolLine($rest, "Partition");
    if (maps.has($part, "Partition")) {
        $st.partition = $part["Partition"];
    }
    def nodes as map of string to string init scontrolLine($rest, "NodeList");
    if (maps.has($nodes, "NodeList")) {
        $st.nodes = nodesOf($nodes["NodeList"]);
    }
    return [$st];
}

# --- asking the cluster -------------------------------------------------------

/**
 * A command's arguments with the job's `-M cluster` after the program.
 *
 * @param program {string} the program
 * @param j {Job} the job
 * @param rest {list of string} the other arguments
 * @return {list of string} the command
 */
func jobCommand(program as string, j as Job, rest as list of string) {
    return lists.concat(lists.concat([$program], clusterArgs($j)), $rest);
}

/**
 * Whether a command failed because the controller does not know the job.
 *
 * @param r {os.Result} what it left
 * @return {bool} whether it exited non-zero with Slurm's invalid-job message
 */
func unknownJob(r as os.Result) {
    return $r.exitCode != 0 and strings.contains($r.stderr, INVALID_JOB);
}

/**
 * The job as the controller sees it (`squeue --states=all`).
 *
 * @param c {Cluster} the cluster, format resolved
 * @param j {Job} the job
 * @return {list of Status} the status, or empty if the controller does not know the job
 * @throws {SlurmError} kind "slurm", as `status`
 */
func fromSqueue(c as Cluster, j as Job) {
    def id as string init "--jobs=" + convert.toString($j.id);
    def argv as list of string init jobCommand("squeue", $j, ["--json", "--states=all", $id]);
    if ($c.format == "parsable") {
        $argv = jobCommand("squeue", $j, ["--noheader", "--states=all", $id, SQUEUE_FORMAT]);
    }
    def r as os.Result init command($c, $argv, "", false);
    if (unknownJob($r)) {
        return [];
    }
    if ($r.exitCode != 0) {
        exited($argv, $r);
    }
    if ($c.format == "parsable") {
        return squeueText($r.stdout, $j);
    }
    return squeueJson($r.stdout, $j);
}

/**
 * The job's accounting record (`sacct`).
 *
 * @param c {Cluster} the cluster, format resolved
 * @param j {Job} the job
 * @return {list of Status} the status, or empty if there is no record yet
 * @throws {SlurmError} kind "slurm", as `status`
 */
func fromSacct(c as Cluster, j as Job) {
    def id as string init "--jobs=" + convert.toString($j.id);
    def argv as list of string init jobCommand("sacct", $j, ["--json", $id]);
    if ($c.format == "parsable") {
        $argv = jobCommand(
            "sacct",
            $j,
            ["--noheader", "--parsable2", "--allocations", $id, SACCT_FORMAT]);
    }
    def r as os.Result init command($c, $argv, "", false);
    if ($r.exitCode != 0) {
        exited($argv, $r);
    }
    if ($c.format == "parsable") {
        return sacctText($r.stdout, $j);
    }
    return sacctJson($r.stdout, $j);
}

/**
 * The job's controller record (`scontrol show job`).
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @return {list of Status} the status, or empty if the controller does not know the job
 * @throws {SlurmError} kind "slurm", as `status`
 */
func fromScontrol(c as Cluster, j as Job) {
    def argv as list of string init jobCommand(
        "scontrol",
        $j,
        ["show", "job", convert.toString($j.id)]);
    def r as os.Result init command($c, $argv, "", false);
    if (unknownJob($r)) {
        return [];
    }
    if ($r.exitCode != 0) {
        exited($argv, $r);
    }
    return scontrolText($r.stdout, $j);
}

/**
 * The final record: accounting when the cluster has it, else the
 * controller's, else what `squeue` said. While `squeue` reports the job
 * ended but accounting still has it running (slurmdbd lags), the
 * controller's record is taken.
 *
 * @param c {Cluster} the cluster, resolved
 * @param j {Job} the job
 * @param live {list of Status} what `squeue` said, empty for nothing
 * @return {Status} the status
 * @throws {SlurmError} kind "slurm" (reason "unknown") if no source knows the job
 */
func finalOf(c as Cluster, j as Job, live as list of Status) {
    if ($c.accounting == "yes") {
        def recorded as list of Status init fromSacct($c, $j);
        if (len($recorded) > 0 and (len($live) == 0 or isFinal($recorded[0]))) {
            return $recorded[0];
        }
    }
    def held as list of Status init fromScontrol($c, $j);
    if (len($held) > 0) {
        return $held[0];
    }
    if (len($live) > 0) {
        return $live[0];
    }
    def where as string init "the controller (no accounting)";
    if ($c.accounting == "yes") {
        $where = "the controller or accounting";
    }
    failWith("unknown", "job " + convert.toString($j.id) + " is not known to " + $where, "", 0, "");
}

/**
 * A job's state: `squeue` while the job is pending or running, then the
 * final record from `sacct`, or from `scontrol show job` on a cluster
 * without accounting, where the controller keeps an ended job only for
 * minutes (`MinJobAge`). A cluster with format or accounting open runs
 * `detect` first.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @return {Status} its state
 * @throws {SlurmError} kind "slurm": reason "input" for a refused job, "exit" if a command fails,
 *   "data" for output it cannot read, "unknown" if no source knows the job
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def st as slurm.Status init slurm.status($c, $job);
 *   io.printf("%s %s\n", $st.stateName, $st.reason);
 */
export func status(c as Cluster, j as Job) as Status {
    checkJob($j);
    def rc as Cluster init resolved($c);
    def live as list of Status init fromSqueue($rc, $j);
    if (len($live) == 1 and not isFinal($live[0])) {
        return $live[0];
    }
    return finalOf($rc, $j, $live);
}

/**
 * A job's record from `sacct`, or from `scontrol show job` without
 * accounting (or before accounting has it), without asking `squeue`
 * first: the exit code, signal and state of an ended job.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @return {Status} its state
 * @throws {SlurmError} kind "slurm", as `status`
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def st as slurm.Status init slurm.final($c, $job);
 */
export func final(c as Cluster, j as Job) as Status {
    checkJob($j);
    return finalOf(resolved($c), $j, []);
}

/**
 * The pause after one: twice as long, at most a ceiling.
 *
 * @param pause {int} the pause, in milliseconds
 * @param most {int} the ceiling
 * @return {int} the next pause
 */
func nextPause(pause as int, most as int) {
    if ($pause >= $most / 2) {
        return $most;
    }
    return $pause * 2;
}

/**
 * Throw the error of a `wait` that ran out of time.
 *
 * @param j {Job} the job
 * @param timeoutMs {int} the wait's deadline
 * @param last {string} the last state seen, `""` for none
 * @param failure {string} why the last poll gave no state, `""` if it did
 * @throws {Error} kind "timeout", always
 */
func late(j as Job, timeoutMs as int, last as string, failure as string) {
    def id as string init convert.toString($j.id);
    def ms as string init convert.toString($timeoutMs) + " ms";
    def text as string init "slurm: job " + $id + " still " + $last + " after " + $ms;
    if ($last == "") {
        $text = "slurm: job " + $id + ": no state within the wait of " + $ms;
    }
    if ($failure != "") {
        $text = $text + ", " + $failure;
    }
    throw Error{kind: "timeout", message: $text};
}

/**
 * Wait for a job to end by polling `status`: the cluster's `pollMs` first
 * (2 s by default), doubling up to `maxPollMs` (one minute). Never `sbatch
 * --wait`, which holds the session for the job's lifetime. Each poll's
 * commands get at most the time left, so the deadline holds even when
 * `squeue` hangs. The job keeps running after a timeout.
 *
 * A poll whose command exits non-zero or runs out of its own time, or whose
 * ssh connection fails, is repeated after the pause; the
 * `MAX_POLL_FAILURES`th such failure in a row passes on. Every other error
 * passes on at once.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @param timeoutMs {int} how long to wait, positive; `math.MAX_INT` for no limit
 * @return {Status} its final state (`isFinal` holds)
 * @throws {SlurmError} kind "slurm", as `status`, and reason "input" for a timeout below 1
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" when the job has not ended in time, kind "limit" as `run`
 * @example
 *   def st as slurm.Status init slurm.wait($c, $job, 6 * 3600 * 1000);
 */
export func wait(c as Cluster, j as Job, timeoutMs as int) as Status {
    checkJob($j);
    if ($timeoutMs < 1) {
        fail("input", "wait needs a positive timeout, got " + convert.toString($timeoutMs));
    }
    def rc as Cluster init resolved($c);
    def most as int init orDefault($rc.maxPollMs, DEFAULT_MAX_POLL_MS);
    def pause as int init math.min(orDefault($rc.pollMs, DEFAULT_POLL_MS), $most);
    def started as time.Time init time.now();
    def full as int init commandTimeout($rc);
    def last as string init "";
    def failures as int init 0;
    def failure as string init "";
    while (true) { # nolint:L105
        def poll as Cluster init $rc;
        def left as int init math.MAX_INT;
        if ($timeoutMs != math.MAX_INT) {
            $left = $timeoutMs - time.milliseconds(time.sub(time.now(), $started));
            if ($left <= 0 and ($last != "" or $failures > 0)) {
                late($j, $timeoutMs, $last, $failure);
            }
            $left = math.max(1, $left);
            $poll.timeoutMs = math.min($full, $left);
        }
        def st as Status;
        def answered as bool init false;
        try {
            $st = status($poll, $j);
            $answered = true;
        } catch (e) {
            if ($e.kind == "timeout" and $left < $full) {
                late($j, $timeoutMs, "", "a status command was stopped");
            }
            def again as bool init $e.kind == "timeout";
            if ($e.kind == "slurm") {
                def refused as SlurmError init $e;
                $again = $refused.reason == "exit";
            } elseif ($e.kind == "ssh") {
                def lost as ssh.SshError init $e;
                $again = $lost.reason == "ssh";
            }
            if (not $again or $failures + 1 >= MAX_POLL_FAILURES) {
                throw $e;
            }
            $failures = $failures + 1;
            $failure = $e.message;
        }
        if ($answered) {
            if (isFinal($st)) {
                return $st;
            }
            $last = $st.stateName;
            $failures = 0;
            $failure = "";
        }
        def spent as int init time.milliseconds(time.sub(time.now(), $started));
        if ($timeoutMs != math.MAX_INT and $spent >= $timeoutMs) {
            late($j, $timeoutMs, $last, $failure);
        }
        def nap as int init $pause;
        if ($timeoutMs != math.MAX_INT) {
            $nap = math.min($nap, $timeoutMs - $spent);
        }
        time.sleep(time.fromMilliseconds($nap));
        $pause = nextPause($pause, $most);
    }
}
