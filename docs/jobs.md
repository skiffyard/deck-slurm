# Jobs

## The spec

A `Spec` is a struct: only `script` must be named, every other field has a
default. A string left `""` and a count left 0 is not written, so the
cluster's default applies.

```jennifer
def s as slurm.Spec init slurm.Spec{
    script: "srun ./simulate input.dat\n",
    name: "sim-42",
    partition: "gpu",
    time: "02:00:00",
    nodes: 1,
    tasks: 4,
    cpusPerTask: 8,
    memory: "64G",
    gres: "gpu:a100:1",
    output: "sim-%j.out",
    env: {"OMP_NUM_THREADS": "8"},
    options: ["--qos=normal", "--exclusive"]
};
io.printf("%s", slurm.render($s));
```

`render` writes the `#!` line, one `#SBATCH` line per value, an `export`
line per variable, then the script:

```text
#!/bin/sh
#SBATCH --job-name=sim-42
#SBATCH --partition=gpu
#SBATCH --time=02:00:00
#SBATCH --mem=64G
#SBATCH --gres=gpu:a100:1
#SBATCH --output=sim-%j.out
#SBATCH --nodes=1
#SBATCH --ntasks=4
#SBATCH --cpus-per-task=8
#SBATCH --qos=normal
#SBATCH --exclusive
export OMP_NUM_THREADS='8'
srun ./simulate input.dat
```

## What a value may hold

`sbatch` reads an `#SBATCH` line up to white space or `#`, with its own
quote rules, so the deck writes no quotes there and refuses what would
need them. Every value is checked before anything runs (reason `"input"`).

| Field | Accepts |
|---|---|
| `name`, `account` | letters, digits, `. _ + -` |
| `partition` | such names separated by `,` |
| `time` | `M`, `M:S`, `H:M:S`, `D-H`, `D-H:M`, `D-H:M:S`, `UNLIMITED`, `INFINITE` |
| `memory` | digits and an optional `K`, `M`, `G`, `T` |
| `gres` | `name[:type][:count]`, separated by `,` |
| `output`, `error` | letters, digits, `. _ / % + = @ , -` |
| `chdir`, `shell` | an absolute path of those characters |
| `nodes`, `tasks`, `cpusPerTask` | 0 or more |
| `env` | shell names; values without control characters, in single quotes |
| `options` | `--name` or `--name=value` with a plain value |
| `script` | text without control characters but tab and newline, not starting with `#!`, no `#SBATCH`, `#PBS` or `#BSUB` line (also indented) |

Refused in `options`: the options the fields write (`--partition`, `--mem`,
...), `--wrap` (it replaces the script), `--wait` (it holds the session
for the job's lifetime), `--parsable`, `--test-only`, `--ignore-pbs`, and
`--array` and `--dependency`, which the deck does not handle yet, and any
prefix of one of them: `sbatch` takes an unambiguous prefix of a long
option for the option (`--arr=1-3` is `--array=1-3`), so `--arr`, `--depend`,
`--part` and `--test` are refused too. The whole script is at
most `MAX_SCRIPT` (4 MiB), Slurm's default `max_script_size`.

## submit

`slurm.submit(c, s)` sends the rendered script on the standard input of
`sbatch --parsable --ignore-pbs`, so nothing is written to the cluster's
filesystem and `sbatch` reads no `#PBS` or `#BSUB` directive. The
job starts in `chdir`, else in the directory `sbatch` runs in: the home
directory over ssh.

```jennifer
def j as slurm.Job init slurm.submit($c, $s);
io.printf("submitted %d\n", $j.id);
```

| `sbatch` | Result |
|---|---|
| prints `123` | `Job{id: 123, cluster: ""}` |
| prints `123;cluster` (multi-cluster, federation) | `Job{id: 123, cluster: "cluster"}`; later calls pass `-M cluster` |
| exits non-zero | reason `"exit"`, `sbatch`'s message in `stderr` and at the end of `message` |
| prints anything else | reason `"data"` |

`slurm.job(id)` names a job submitted elsewhere.

## cancel

`slurm.cancel(c, j)` runs `scancel` (with `-M` for a named cluster).
`scancel` exits 0 for a job that has ended or that the controller no
longer knows, so neither is an error.
