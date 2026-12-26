# Status

## status, final, wait

| Function | Asks |
|---|---|
| `slurm.status(c, j)` | `squeue --states=all`; once the job is final or gone from the controller, `final` |
| `slurm.final(c, j)` | `sacct` with accounting; else, or while `sacct` has no record yet, `scontrol show job` |
| `slurm.wait(c, j, timeoutMs)` | `status` until `isFinal`, pausing `pollMs` (2 s), doubling up to `maxPollMs` (60 s) |

```jennifer
def st as slurm.Status init slurm.wait($c, $j, 6 * 3600 * 1000);
if (slurm.succeeded($st)) {
    io.printf("done on %s\n", $st.nodes);
} else {
    io.printf("%s (%s), exit %d, signal %d\n", $st.stateName, $st.reason, $st.exitCode, $st.signal);
}
```

`wait` never uses `sbatch --wait`, which holds the session for the job's
lifetime. At its deadline it throws kind `"timeout"` and the job keeps
running; `cancel` it if it should not. Each poll's commands get at most the
time left, so a hanging `squeue` cannot hold `wait` past its deadline.
Without accounting the controller keeps an ended job only for `MinJobAge`
(300 s by default): wait within that, or the job becomes reason
`"unknown"`.

A failed poll is repeated after the pause: a status command that exits
non-zero (reason `"exit"`) or runs out of its own time, or a failed ssh
connection (`SshError` reason `"ssh"`). The fifth failure in a row
(`MAX_POLL_FAILURES`) passes on unchanged; a poll that answers resets the
count. Every other error passes on at once: a refused value, unreadable
output, an unknown job, a cap, a cancelled task.

## States

`state` is a `JobState`, `stateName` the word Slurm printed. `isFinal` is
true for these, unless the JSON formats list a `COMPLETING` flag:

| Final state | Slurm | Typical cause |
|---|---|---|
| `Completed` | `COMPLETED` | exit 0 (check `exitCode` and `signal` anyway: `succeeded`) |
| `Failed` | `FAILED` | non-zero exit or a signal |
| `Cancelled` | `CANCELLED` | `scancel`, an administrator; `sacct` prints `CANCELLED by <uid>` |
| `Timeout` | `TIMEOUT` | the time limit |
| `OutOfMemory` | `OUT_OF_MEMORY` | the memory limit |
| `NodeFail` | `NODE_FAIL` | a node failed |
| `Preempted` | `PREEMPTED` | preemption without requeue |
| `BootFail` | `BOOT_FAIL` | a node did not boot |
| `Deadline` | `DEADLINE` | `--deadline` passed |
| `Revoked` | `REVOKED` | a federation sibling ran it |

Pending, Running, Suspended and the flag states the text formats print in
their place (Completing, Configuring, Requeued, RequeueHold, RequeueFed,
Resizing, ResvDelHold, Signaling, SpecialExit, StageOut, Stopped) are not
final. A state word outside this list is reason `"data"`.

## Exit code and signal

`exitCode` and `signal` are the batch script's, the `exit:signal` pair
`sacct` and `scontrol` print (`3:0` is exit 3, `0:9` killed by SIGKILL).
A timed-out job shows signal 15 in `squeue` and `scontrol` but `0:0` in
`sacct`, which records the allocation. Recorded on Slurm 24.11:

| Job | `squeue` | `sacct` | `scontrol` |
|---|---|---|---|
| `exit 3` | Failed, 3, 0 | Failed, 3, 0 | Failed, 3, 0 |
| `kill -9 $$` | Failed, 0, 9 | Failed, 0, 9 | Failed, 0, 9 |
| over `--time=1` | Timeout, 0, 15 | Timeout, 0, 0 | Timeout, 0, 15 |

## Formats

| `format` | `squeue` | `sacct` |
|---|---|---|
| `"json"` | `--json --states=all --jobs=ID` | `--json --jobs=ID` |
| `"parsable"` | `--noheader --states=all --jobs=ID --format=%A\|%T\|%r\|%P\|%N\|%j` | `--noheader --parsable2 --allocations --jobs=ID --format=JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName` |

`scontrol show job ID` is read as text in both. `detect` picks `"json"`
from Slurm 23.02, because the JSON of 21.08 and 22.05 is not usable as is:
22.05 `squeue --json` lists every job whatever `--jobs` says (the deck
picks the job by id), and its `sacct --json` reports a job that exited 3
as `SUCCESS` with code 0. Both shapes are read when `format` is set to
`"json"` there: states as a word or a list, numbers plain or
`{set, infinite, number}`, the exit code as a wait status or a struct. A
final record without an exit code (none, null, or a `return_code` not set
and no signal) is malformed (reason `"data"`), never exit 0.

The job name is the last field of the text formats, so a name with `|`
survives; one line per job is expected, so a name with a newline that
would add a line is malformed, as is output with a carriage return.
`scontrol show job` is read by its layout: the name is the rest of the
first line (`JobId=ID JobName=...`) and is never searched for keys;
`JobState` and `Reason` come from the line that starts with `JobState=`,
`ExitCode` from the one that starts with `Requeue=`, `Partition` and
`NodeList` from their own lines, and the output must be one record about
the job with each of those lines once. A job named
`x JobState=COMPLETED ExitCode=0:0` that exits 1 reads as Failed 1. A job id `squeue` and `scontrol` do not know (Slurm's
`Invalid job id specified`) counts as gone; any other failure is reason
`"exit"`.
