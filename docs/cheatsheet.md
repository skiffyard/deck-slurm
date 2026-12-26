# slurm cheatsheet

Every export of `@skiffyard/slurm`. Guides are listed in
[the introduction](index.md).

```jennifer
import "@deckyard/ssh/" as ssh;
import "@skiffyard/slurm/" as slurm;
```

A `c` argument is a `Cluster`, `j` a `Job`, `s` a `Spec`, `ws` a
`Workspace`. Every failure is a `SlurmError` (kind `"slurm"`), except a
deadline (kind `"timeout"`), a cap (kind `"limit"`) and what `@deckyard/ssh`
throws, which passes through unchanged (`ssh.SshError`, kind `"ssh"`). See
[Errors](errors.md).

## Constants

| Constant | Value | Meaning |
|---|---|---|
| `DEFAULT_TIMEOUT_MS` | `60000` | deadline of one local command |
| `DEFAULT_TRANSFER_TIMEOUT_MS` | `3600000` | deadline of a local `upload` or `fetch` |
| `DEFAULT_MAX_OUTPUT` | `16777216` | cap on each output stream of a local command (16 MiB) |
| `MAX_READ` | `268435456` | largest output and fetch cap (256 MiB) |
| `DEFAULT_POLL_MS` | `2000` | first pause of `wait` |
| `DEFAULT_MAX_POLL_MS` | `60000` | longest pause of `wait` |
| `MAX_POLL_FAILURES` | `5` | failed polls in a row after which `wait` gives up |
| `MAX_SCRIPT` | `4194304` | largest batch script `render` writes (4 MiB) |
| `DEFAULT_MAX_FETCH` | `67108864` | cap on what `fetch` takes (64 MiB) |
| `MAX_FILES` | `100000` | most files one local `fetch` writes |
| `DEFAULT_TRIP_TIMEOUT_MS` | `86400000` | how long `roundTrip` waits for the job (one day) |

## Clusters and commands

`Cluster`, `Spec` and `Trip` are built as literals; every field but
`Spec.script` and `Trip.spec` has a default (see [Types](#types)).

```jennifer
def here as slurm.Cluster init slurm.Cluster{};
def there as slurm.Cluster init slurm.Cluster{backend: "ssh", host: ssh.Host{destination: "login"}};
def s as slurm.Spec init slurm.Spec{script: "srun hostname\n", time: "00:05:00"};
```

| Function | Returns | Does |
|---|---|---|
| `detect(c)` | `Cluster` | `scontrol show config`: `version`, and `format` and `accounting` where `""` |
| `run(c, argv)` | `os.Result` | run a command and wait; a non-zero exit is in the result |
| `output(c, argv)` | `string` | `run` that must exit 0; its stdout, else reason `"exit"` |

## Jobs

| Function | Returns | Does |
|---|---|---|
| `render(s)` | `string` | the batch script: `#!`, `#SBATCH` lines, `export` lines, the script |
| `submit(c, s)` | `Job` | `sbatch --parsable --ignore-pbs` with the script on stdin |
| `job(id)` | `Job` | a job by id, on the default cluster |
| `cancel(c, j)` | `null` | `scancel` |

## Status

| Function | Returns | Does |
|---|---|---|
| `status(c, j)` | `Status` | `squeue` while it runs, then `sacct` (or `scontrol show job`) |
| `final(c, j)` | `Status` | `sacct`, or `scontrol show job` without accounting |
| `wait(c, j, timeoutMs)` | `Status` | poll `status` with backoff until the job is final, repeating a failed poll |
| `isFinal(st)` | `bool` | an end state and no `COMPLETING` flag |
| `succeeded(st)` | `bool` | final, Completed, exit 0, no signal |

## Files and the round trip

| Function | Returns | Does |
|---|---|---|
| `workspace(c, base)` | `Workspace` | `mktemp -d` under `""` (`$TMPDIR`), `"$NAME"` or an absolute path |
| `upload(ws, dir)` | `null` | a local directory's contents into the workspace |
| `fetch(ws, dir, patterns)` | `list of string` | the workspace's files matching globs into a local directory |
| `cleanup(ws)` | `null` | remove the workspace |
| `roundTrip(c, t)` | `Outcome` | connect, workspace, upload, submit, wait, fetch, remove |

## Types

### `Cluster`

| Field | Default | Meaning |
|---|---|---|
| `backend as string` | `"local"` | `"local"` or `"ssh"` |
| `host as ssh.Host` | `ssh.Host{destination: ""}` | the login node for `"ssh"` |
| `format as string` | `""` | `"json"`, `"parsable"`, or `""` for `detect` |
| `accounting as string` | `""` | `"yes"`, `"no"`, or `""` for `detect` |
| `version as string` | `""` | the Slurm version `detect` read |
| `timeoutMs as int` | `0` | deadline of one command, 0 the default, `math.MAX_INT` none |
| `maxOutput as int` | `0` | cap on each output stream, 0 the default, at most `MAX_READ`, `math.MAX_INT` for `MAX_READ` |
| `maxFetch as int` | `0` | cap on `fetch`, 0 for `DEFAULT_MAX_FETCH`, at most `MAX_READ`, `math.MAX_INT` for `MAX_READ` |
| `pollMs as int` | `0` | first pause of `wait`, 0 for `DEFAULT_POLL_MS` |
| `maxPollMs as int` | `0` | longest pause of `wait`, 0 for `DEFAULT_MAX_POLL_MS` |

### `SlurmError`

| Field | Meaning |
|---|---|
| `kind as string` | always `"slurm"` |
| `message as string` | `slurm: ` and what went wrong |
| `reason as string` | `"input"`, `"start"`, `"exit"`, `"data"`, `"unknown"` or `"local"` |
| `command as string` | the Slurm command, `""` for none |
| `exitCode as int` | its exit code for `"exit"`, else 0 |
| `stderr as string` | its error output, at most 4096 characters |

### `Spec`

Every field but `script` defaults to `""`, 0, `{}` or `[]`: not written.

| Field | `#SBATCH` | Accepts |
|---|---|---|
| `script as string` | | (required) the commands; no `#!`, no `#SBATCH`, `#PBS` or `#BSUB` line, no control character but tab and newline |
| `name as string` | `--job-name` | letters, digits, `. _ + -` |
| `shell as string` | | the `#!` interpreter, absolute; `""` for `/bin/sh` |
| `partition as string` | `--partition` | names separated by `,` |
| `account as string` | `--account` | as `name` |
| `time as string` | `--time` | `M`, `M:S`, `H:M:S`, `D-H`, `D-H:M`, `D-H:M:S`, `UNLIMITED` |
| `nodes as int` | `--nodes` | 0 for not set |
| `tasks as int` | `--ntasks` | 0 for not set |
| `cpusPerTask as int` | `--cpus-per-task` | 0 for not set |
| `memory as string` | `--mem` | a number and `K`, `M`, `G` or `T` |
| `gres as string` | `--gres` | `name[:type][:count]`, separated by `,` |
| `output as string` | `--output` | a file pattern (`%j`, `%x`) |
| `error as string` | `--error` | a file pattern |
| `chdir as string` | `--chdir` | an absolute directory |
| `env as map of string to string` | | `export NAME='value'` lines |
| `options as list of string` | as given | `--name` or `--name=value`; not the fields' own, `--wrap`, `--wait`, `--parsable`, `--array`, `--dependency`, `--test-only`, `--ignore-pbs`, nor a prefix of one |

### `Job`

| Field | Meaning |
|---|---|
| `id as int` | the job id |
| `cluster as string` | the cluster from `id;cluster`, `""` for the default; passed as `-M` |

### `JobState`

| Variant | Slurm | Final |
|---|---|---|
| `Pending` | `PENDING` | |
| `Running` | `RUNNING` | |
| `Suspended` | `SUSPENDED` | |
| `Completing` | `COMPLETING` | |
| `Configuring` | `CONFIGURING` | |
| `Completed` | `COMPLETED` | yes |
| `Cancelled` | `CANCELLED` | yes |
| `Failed` | `FAILED` | yes |
| `Timeout` | `TIMEOUT` | yes |
| `OutOfMemory` | `OUT_OF_MEMORY` | yes |
| `NodeFail` | `NODE_FAIL` | yes |
| `Preempted` | `PREEMPTED` | yes |
| `BootFail` | `BOOT_FAIL` | yes |
| `Deadline` | `DEADLINE` | yes |
| `Requeued` | `REQUEUED` | |
| `RequeueHold` | `REQUEUE_HOLD` | |
| `RequeueFed` | `REQUEUE_FED` | |
| `Resizing` | `RESIZING` | |
| `ResvDelHold` | `RESV_DEL_HOLD` | |
| `Revoked` | `REVOKED` | yes |
| `Signaling` | `SIGNALING` | |
| `SpecialExit` | `SPECIAL_EXIT` | |
| `StageOut` | `STAGE_OUT` | |
| `Stopped` | `STOPPED` | |

### `Status`

| Field | Meaning |
|---|---|
| `job as Job` | the job |
| `name as string` | its name |
| `state as JobState` | its state |
| `stateName as string` | the state as Slurm prints it |
| `flags as list of string` | JSON state flags after the base state (`"COMPLETING"`) |
| `reason as string` | why it waits or ended (`"None"` for none) |
| `exitCode as int` | exit code of the batch script |
| `signal as int` | the signal that ended it, 0 for none |
| `partition as string` | its partition |
| `nodes as string` | its nodes, `""` before it has any |
| `source as string` | `"squeue"`, `"sacct"` or `"scontrol"` |

### `Workspace`

| Field | Meaning |
|---|---|
| `cluster as Cluster` | the cluster it is on |
| `path as string` | absolute, ending in `jennifer-slurm.` (local) or `jennifer-ssh.` (ssh) and ten characters |

### `Trip`

| Field | Default | Meaning |
|---|---|---|
| `spec as Spec` | (required) | the job; `chdir` defaults to the workspace |
| `base as string` | `""` | the workspace base, as `workspace` takes it |
| `inputs as string` | `""` | a local directory to upload, `""` for none |
| `results as string` | `""` | the local directory to fetch into |
| `patterns as list of string` | `[]` | what to fetch, empty for nothing |
| `timeoutMs as int` | `0` | how long to wait, 0 for `DEFAULT_TRIP_TIMEOUT_MS`, `math.MAX_INT` none |
| `keep as bool` | `false` | keep the workspace, also after an error |

### `Outcome`

| Field | Meaning |
|---|---|
| `job as Job` | the job |
| `status as Status` | its final state |
| `files as list of string` | the files fetched, sorted |
| `workspace as string` | the kept workspace, `""` when removed |
