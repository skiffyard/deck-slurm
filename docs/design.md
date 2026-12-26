# Design

## Scope

`@skiffyard/slurm` drives Slurm™ through its client commands (`sbatch`,
`squeue`, `sacct`, `scontrol`, `scancel`) on a login node, either this
machine or one reached over `ssh` through `@deckyard/ssh`. It submits a
job rendered from a struct, follows it to its end, and moves its files
through a workspace on the shared filesystem.

Not in scope yet:

- **Job arrays and dependencies** (`--array`, `--dependency=afterok`):
  status reads one record per job id, so both options are refused.
- **A `slurmrestd` backend** (JWT over HTTP).
- **Interactive jobs** (`srun --pty`, `salloc`).

## Decisions

- **One run layer.** `command` runs an argument list through
  `ssh.run`/`ssh.runInput`, or locally through `ssh.runLocal`, the same
  machinery (streams to files in a 0700 directory, a deadline, caps, TERM
  then KILL for the process group), so every call above it is
  backend-blind. An `"ssh"` cluster's host is checked with
  `ssh.checkHost` on every call.
- **Local errors in the deck's words, remote ones the ssh deck's.** On the
  local backend no ssh is involved, so what `ssh.runLocal` throws is
  rewrapped: a refusal (`SshError` reason `"input"`, `"start"` or
  `"local"`) becomes a
  `SlurmError` with the same reason and the command, a deadline or cap
  keeps its kind (`"timeout"`, `"limit"`) with the message `slurm:
  <command>: ...`, as the error rules allow a generic kind to get the
  request in front. Over ssh every `SshError`, deadline and cap passes
  unchanged: the caller chose OpenSSH, and the ssh deck says what failed.
- **The script on stdin.** `sbatch --parsable --ignore-pbs` reads the
  script from stdin, so a submission writes nothing to the cluster and
  needs no quoting beyond the ssh deck's. The job's working directory is `chdir`,
  else `sbatch`'s own.
- **Narrow `#SBATCH` values.** `sbatch` reads an option line up to white
  space or `#` and has its own quote rules, so the deck writes no quotes
  and accepts per field only the characters the option needs. A script
  with a control character other than tab and newline, a `#!` line, or an
  `#SBATCH`, `#PBS` or `#BSUB` line (also indented) is refused; `sbatch`
  reads `#PBS` and `#BSUB` directives too (`#PBS -J 1-3` makes an array
  job), so it also gets `--ignore-pbs`. Variables go into `export
  NAME='value'` lines, not `--export`, whose value list splits on `,`.
- **Option names by prefix.** `sbatch` takes any unambiguous prefix of a
  long option for the option (`--arr=1-3` is `--array=1-3`), so an
  `options` entry whose name is a prefix of a managed option (one a field
  writes, `--wrap`, `--wait`, `--parsable`, `--array`, `--dependency`,
  `--test-only`, `--ignore-pbs`) is refused, not only the full name.
- **Detection by configuration.** `scontrol show config` gives the version
  and `AccountingStorageType` in one call any user may make. `sbatch
  --version` would give only the version, and a parse attempt cannot tell
  a cluster without accounting from one whose `sacct` failed.
- **JSON from 23.02, not 21.08.** Recorded on 22.05.8: `squeue --json`
  lists every job whatever `--jobs` says, and `sacct --json` reports a job
  that exited 3 as `SUCCESS`, code 0. `detect` therefore picks
  `"parsable"` before 23.02; the readers still take both JSON shapes when
  `format` is set by hand. The parsable formats name their fields (`%A|%T|
  %r|%P|%N|%j`, `JobIDRaw,State,ExitCode,Reason,Partition,NodeList,
  JobName`), the name last so a `|` in it survives; one line per job, so
  a name with a newline cannot add a record, and a carriage return is
  malformed.
- **`scontrol show job` by its layout.** A job name is free text: one
  such as `x JobState=COMPLETED ExitCode=0:0` faked the final state when
  keys were searched anywhere (24.11.5 without accounting: exit 1 read as
  COMPLETED 0). The name is the rest of the first line and never read for
  keys; `JobState`, `ExitCode`, `Partition` and `NodeList` come from the
  lines that start with `JobState=`, `Requeue=`, `Partition=`,
  `NodeList=`, each present once, in one record about the job.
- **No exit code is no success.** A final JSON record whose exit code is
  missing, null, or a `return_code` not set without a signal is
  malformed, not exit 0.
- **Final state from accounting.** `status` reads `squeue` while the job
  runs, then `sacct` (the record that survives), or `scontrol show job`
  without accounting or while `sacct` has no record yet. A job neither
  knows is reason `"unknown"`; "not known" is Slurm's `Invalid job id
  specified`, the only sign `squeue` and `scontrol` give.
- **States as an enum.** The twelve base states and the flag states the
  text formats print in their place; an unknown word is malformed output,
  not a new state. `stateName` keeps Slurm's word, `flags` the JSON flags
  (a `COMPLETING` job is not final yet).
- **Polling, never `sbatch --wait`.** `--wait` holds the session (and an
  OpenSSH connection) for the job's lifetime. `wait` doubles its pause from
  `pollMs` to `maxPollMs`, gives each poll's commands at most the time
  left, and its deadline leaves the job running.
- **A failed poll is not the job's failure.** `slurmctld` restarts and
  connections drop while a job runs for hours, and `roundTrip` cancels the
  job when `wait` throws. `wait` repeats a poll that exited non-zero, timed
  out or lost its ssh connection, and gives up at the fifth in a row. Slurm
  has no exit code that tells a passing failure from a lasting one, so a
  lasting one costs four pauses more.
- **The round trip undoes on error.** `errdefer` cancels the job, removes
  the workspace (unless `keep`) and closes a master the call opened; the
  undo steps swallow their own errors so the first error passes on. A job
  that ends Failed is a result, not an error.
- **Undo in a cancelled task.** A cancelled task throws `"cancelled"` at
  every loop, sleep and task wait, so `scancel` run there would be stopped
  before it ran. Each undo step checks `task.cancelled()` and then runs in
  a task of its own, while the cancelled one blocks on a `sleep` child (no
  cancellation checkpoint) that the step ends when done; the child's time
  is the step's command deadline and five seconds, at most five minutes.
- **Workspaces as the ssh deck makes them.** Over ssh `ssh.workspace`,
  `upload`, `download` and `cleanup`; locally the same `mktemp -d`, tar
  stream and `archive` unpacking, so both refuse links and `..` the same
  way. Patterns go through `ssh.checkPattern` (no `..`, no glob that can
  match `.` or `..`), and both ends run the same pack script, which skips
  a name with a `..` component, a glob-made `.` component or a linked
  parent, so `fetch` never reads another workspace.
- **Structs with defaults, no builders.** `Cluster`, `Spec` and `Trip`
  declare a default for every field but `Spec.script` and `Trip.spec`
  (0.31.0), so a literal names only what it changes; every call checks
  them. Caps and deadlines take 0 for the default and `math.MAX_INT` for
  none (caps: `MAX_READ`, the most the deck holds in memory).

## Errors

- Every error of kind `"slurm"` is a `SlurmError` with `reason` `"input"`,
  `"start"`, `"exit"`, `"data"`, `"unknown"` or `"local"`, the command, its exit code
  and error output (4096 characters at most); the message ends with the
  last line of that output.
- The deck's deadlines (`wait`, a local command) throw `"timeout"`, its
  caps (local output and fetch, the JSON decoder) `"limit"`, all with a
  `slurm:` message. Over ssh, `SshError` and the ssh deck's `"timeout"` and
  `"limit"` pass unchanged. A local file the deck cannot make, write or
  remove is reason `"local"`; no other library kind (`"runtime"`,
  `"convert"`) leaves the deck. A cancelled task stays `"cancelled"`.

## Limits

| Limit | Value |
|---|---|
| local command deadline | 60 s (`timeoutMs`) |
| local transfer deadline | 1 h |
| each output stream | 16 MiB (`maxOutput`, at most 256 MiB; `math.MAX_INT` for that) |
| `fetch` | 64 MiB (`maxFetch`, at most 256 MiB; `math.MAX_INT` for that), 100000 files |
| batch script | 4 MiB, Slurm's default `max_script_size` |
| `wait` pause | 2 s doubling to 60 s |
| failed polls in a row | 5 (`MAX_POLL_FAILURES`) |
| `roundTrip` wait | one day (`timeoutMs`) |
| an undo step in a cancelled task | its command deadline and 5 s, at most 5 minutes |

## Testing and validation

- `src/slurm_test.j` includes the four topic overlays (130 tests). A fake
  for the five Slurm commands logs every argument list and replays answers
  per call; a fake `ssh` runs the command line with the local `sh`, so the
  remote backend goes through the real ssh deck: quoting, stdin, tar
  streams, `mktemp` and ControlMaster handling included.
- The readers are tested against output recorded on Slurm 22.05.8 and
  24.11.5 (`src/topics/fixtures/records_test.j`, made by
  `tools/record/`), the JSON cut to the fields read, and against malformed
  variants of it.
- Each guard was shown to be needed: mutations of the code (from dropping
  the `'` escape of an environment value, the `#SBATCH`, `#PBS` and
  control-character checks, the option-prefix check, the pick by job id in
  22.05's JSON, the wait-status decoding and the exit-code check, the
  layout reading of `scontrol`, to the `scancel` and workspace removal on
  error, also in a cancelled task, and the backoff) each fail at least one
  test.
- `SLURM_GATE=1 tools/check-extra.sh` runs `tools/slurm-gate.j` against
  single-node clusters in Docker™ (Debian packages): 24.11 with slurmdbd
  and MariaDB 10.11, 24.11 without accounting, and with
  `SLURM_GATE_PRIVILEGED=1` 22.05 with slurmdbd. Each through both
  backends: inside the container on the login node, and over ssh from the
  host. It skips without the variable or Docker, so CI does not run it.
  The recordings in the fixtures come from these containers. It also
  submits a job named `x JobState=COMPLETED ExitCode=0:0` that exits 1,
  cancels a round trip's task, and tries option prefixes, `#PBS` lines and
  fetch patterns that dash expands to `..`.

## Known limitations

- Job arrays, dependencies and heterogeneous jobs are not followed.
- A job's state is read by polling; a cluster that limits `squeue` calls
  per user wants a larger `pollMs`.
- Without accounting an ended job is visible only for `MinJobAge`.
- "Not known" is read from Slurm's error text, which Slurm does not
  localise but could reword.
- A deadline ends the local client only; a remote command keeps running
  until it writes to the closed connection.

## Dependencies

- Floor `jennifer >=0.31.0`, the default binary (capability `exec`), for
  struct field defaults and optional parameters (M32.12, M32.13), and
  because `@deckyard/ssh` 0.1.0 needs it (`os.spawn` input, M32.34).
  0.31.0 is not tagged yet: CI runs on the `jennifer:dev` image until it
  is, and the deck is published after Jennifer 0.31.0 is tagged and
  `@deckyard/ssh` 0.1.0 is published.
- `@deckyard/ssh` `^0.1.0`: `Host`, `LocalOptions`, `run`, `runInput`,
  `checkHost`, `checkPattern`, `runLocal`, `openMaster`, `closeMaster`,
  `workspace`, `upload`, `download`, `cleanup`.
- `os.spawn` (the `sleep` latch of a shielded undo step), `os.signal`,
  `task.cancelled`, `fs.makeTempDir`, `archive.unpack` with caps, `json`
  pointers. The deck itself starts no other process: Slurm's commands run
  through `ssh.runLocal` or `ssh.run`.
