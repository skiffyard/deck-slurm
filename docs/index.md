# @skiffyard/slurm

The Slurm™ workload manager through its commands, for a Jennifer program on
a login node or on a machine that reaches one over `ssh`. Job specs as
structs, `submit`, `status`, `wait`, `cancel`, workspaces on the shared
filesystem, and one call for the whole round trip.

| Guide | Covers |
|---|---|
| [Clusters](clusters.md) | `local`, `remote`, `detect`, `run`, `output`, one-time-password logins |
| [Jobs](jobs.md) | `Spec`, `render`, `submit`, `cancel` |
| [Status](status.md) | `status`, `final`, `wait`, states and exit codes, the formats |
| [Files](files.md) | `workspace`, `upload`, `fetch`, `cleanup`, `roundTrip` |
| [Errors](errors.md) | `SlurmError`, the generic kinds, what passes through from ssh |
| [Cheatsheet](cheatsheet.md) | every export |
| [Design](design.md) | decisions, limits, testing |

## Conventions

Snippets assume these imports:

```jennifer
use io;
use os;

import "@deckyard/ssh/" as ssh;
import "@skiffyard/slurm/" as slurm;
```

The trailing slash resolves to a deck's entry module. `ssh` is needed only
for a remote cluster.

```jennifer
def c as slurm.Cluster init slurm.detect(slurm.Cluster{
    backend: "ssh",
    host: ssh.Host{destination: "ada@login.example.org"}
});
def s as slurm.Spec init slurm.Spec{script: "srun hostname\n", partition: "short", time: "00:05:00"};
def j as slurm.Job init slurm.submit($c, $s);
def st as slurm.Status init slurm.wait($c, $j, 600000);
io.printf("job %d: %s, exit %d:%d\n", $j.id, $st.stateName, $st.exitCode, $st.signal);
```

## Requirements

| Needs | Where |
|---|---|
| Jennifer 0.31.0 or newer, default binary (capability `exec`) | here |
| `sh`, `mktemp`, `tar` | here and on the login node |
| `sbatch`, `squeue`, `sacct` (with accounting), `scontrol`, `scancel` | on the login node |
| OpenSSH `ssh`, keys or a ControlMaster socket, the host key in `known_hosts` | here, for an `"ssh"` cluster |

Tested against Slurm 22.05 and 24.11. JSON output is read from 23.02 on;
older versions, and any cluster with `format = "parsable"`, are read in
fixed `|`-separated fields.

## Trademarks

Slurm™ is a trademark of SchedMD LLC. Linux™ is the registered trademark of
Linus Torvalds. Docker™ is a trademark of Docker, Inc. Other product and
company names may be trademarks of their respective owners. They are used
only to identify the products this deck works with. This deck is an
independent project, not affiliated with, sponsored or endorsed by them.
