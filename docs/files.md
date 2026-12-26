# Files and the round trip

## Workspaces

A job's files go into a fresh directory on the filesystem the compute nodes
see. `slurm.workspace(c, base)` makes one with `mktemp -d` (mode 0700),
`slurm.cleanup(ws)` removes it.

| `base` | Directory under |
|---|---|
| `""` | `$TMPDIR`, else `/tmp`; on most clusters not shared with the compute nodes |
| `"$NAME"` | the directory the variable names, such as `"$SCRATCH"` |
| `"/abs/path"` | that path |

| Backend | Made by | Name |
|---|---|---|
| `"local"` | the local `mktemp` | `jennifer-slurm.` and ten characters |
| `"ssh"` | `ssh.workspace` | `jennifer-ssh.` and ten characters |

Over ssh the variable is read with `printenv` in a non-interactive shell,
which does not read `/etc/profile.d`: a `$SCRATCH` set only there is not
seen, so pass its path. `cleanup` accepts only a path of the shape its
backend makes and ignores one that is gone.

```jennifer
def ws as slurm.Workspace init slurm.workspace($c, "/scratch/ada");
defer slurm.cleanup($ws);
slurm.upload($ws, "inputs");
```

## upload and fetch

| Function | Over ssh | Locally |
|---|---|---|
| `slurm.upload(ws, dir)` | `ssh.upload`: one tar stream | `tar` piped into `tar` |
| `slurm.fetch(ws, dir, patterns)` | `ssh.download` | the local `tar`, unpacked as `ssh.download` does |

`fetch` patterns are shell globs relative to the workspace, expanded with
an empty `IFS` (a name with spaces is one name); `"."` takes everything,
a pattern that matches nothing is skipped, and a file several patterns
match is fetched once. A pattern that is absolute,
holds a `..` segment or a segment that is a glob able to match `.` or `..`
(`.?`, `.*`, `.[.]`: dash expands `.?` to `..`) is refused, the check
`ssh.download` makes (`ssh.checkPattern`); for dot files write
`.[a-zA-Z0-9_]*`. Both ends also skip a name with a `..` component, a `.`
component a glob made, or a parent that is a symbolic link, so a fetch
never reads outside the workspace. The stream is unpacked by the
`archive` library, which refuses absolute names, `..` and links, and is
capped at `maxFetch` (64 MiB by default, at most 256 MiB, `math.MAX_INT`
for that). A local write that fails is reason `"local"`; then, and in a
cancelled task, the files the call wrote are removed. The result lists the files written, sorted.

```jennifer
def got as list of string init slurm.fetch($ws, "results", ["*.out", "plots/*.png"]);
```

## roundTrip

A `Trip` is a struct: only `spec` must be named, every other field has a
default (the workspace under `$TMPDIR`, nothing uploaded or fetched, a day
to wait, the workspace removed). `slurm.roundTrip(c, t)` runs it:

| Step | Done by |
|---|---|
| connect | over ssh without a control socket: `ssh.openMaster` (no prompt) |
| detect | when `format` or `accounting` is open |
| workspace | `workspace(c, t.base)` |
| upload | `upload` of `t.inputs`, unless `""` |
| submit | the spec with `chdir` set to the workspace, unless set |
| wait | `wait` with `t.timeoutMs` (0: a day, `DEFAULT_TRIP_TIMEOUT_MS`; `math.MAX_INT`: no limit); it repeats a failed poll |
| fetch | `fetch` of `t.patterns` into `t.results`, unless empty |
| delete | `cleanup`, unless `t.keep`; then `ssh.closeMaster` |

On any error, a wait that timed out and a cancelled task too, the job is
cancelled, the workspace removed (kept with `t.keep`) and the master closed
before the error passes on; those undo steps ignore their own errors. In a
cancelled task every loop and sleep throws at once, so each undo step runs
in a task of its own while the cancelled one blocks on a `sleep` child
(the step's command deadline and five seconds, at most five minutes) that
the step ends when it is done. A job that ends
Failed or Timeout is no error: the `Outcome` carries its status and the
files fetched, which hold its output for a look.

```jennifer
def s as slurm.Spec init slurm.Spec{script: "./analyse data.csv > summary.txt\n", time: "00:30:00"};
def t as slurm.Trip init slurm.Trip{
    spec: $s,
    base: "/scratch/ada",
    inputs: "inputs",
    results: "results",
    patterns: ["summary.txt", "slurm-*.out"]
};
def out as slurm.Outcome init slurm.roundTrip($c, $t);
if (not slurm.succeeded($out.status)) {
    io.printf("job %d: %s\n", $out.job.id, $out.status.stateName);
}
```

Slurm writes the job's output to `slurm-<id>.out` in its working
directory unless `output` says otherwise, so `"slurm-*.out"` fetches it.
