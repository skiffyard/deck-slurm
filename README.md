# @skiffyard/slurm

[![test](https://github.com/skiffyard/deck-slurm/actions/workflows/test.yml/badge.svg)](https://github.com/skiffyard/deck-slurm/actions/workflows/test.yml)
[![Documentation](https://img.shields.io/badge/docs-github%20pages-blue)](https://skiffyard.github.io/deck-slurm/)
[![release](https://img.shields.io/github/v/release/skiffyard/deck-slurm)](https://github.com/skiffyard/deck-slurm/releases/latest)

The Slurm™ workload manager for a [Jennifer](https://jennifer-lang.dev/)
program, through its commands: on the login node, or on a login node over
`ssh` through [`@deckyard/ssh`](https://github.com/deckyard/deck-ssh). A job
spec as a struct rendered into the `#SBATCH` header, every value checked;
`submit`, `status`, `wait` by polling with backoff, `cancel`; job states and
`exit:signal` as typed fields; workspaces on the shared filesystem, files up
and results down by pattern, and one call for the whole round trip that
cancels the job and removes the workspace on any error.

**[Documentation](https://skiffyard.github.io/deck-slurm/)**

## Install

```sh
jvc add @skiffyard/slurm
```

This vendors the deck and `@deckyard/ssh` to `vendor/`. Without `jvc`,
unpack the `src/` subtree of each release archive
(`skiffyard-slurm-<version>.tar.gz`, `deckyard-ssh-<version>.tar.gz`) into
`vendor/@skiffyard/slurm/` and `vendor/@deckyard/ssh/`.

## Usage

```jennifer
use io;

import "@deckyard/ssh/" as ssh;
import "@skiffyard/slurm/" as slurm;

def c as slurm.Cluster init slurm.detect(slurm.Cluster{
    backend: "ssh",
    host: ssh.Host{destination: "ada@login.hpc.example.org"}
});
def s as slurm.Spec init slurm.Spec{
    script: "srun ./simulate input.dat > result.txt\n",
    partition: "short",
    time: "01:00:00",
    tasks: 4
};
def t as slurm.Trip init slurm.Trip{
    spec: $s,
    base: "/scratch/ada",
    inputs: "inputs",
    results: "results",
    patterns: ["result.txt", "slurm-*.out"]
};
def out as slurm.Outcome init slurm.roundTrip($c, $t);
io.printf("job %d: %s, exit %d:%d, %d files\n", $out.job.id, $out.status.stateName,
    $out.status.exitCode, $out.status.signal, len($out.files));
```

## Requirements

Jennifer 0.31.0 or newer, the default binary (capability `exec`; not
`jennifer-tiny`). `sh`, `mktemp` and `tar` here and on the login node; the
Slurm client commands (`sbatch`, `squeue`, `sacct`, `scontrol`, `scancel`)
where the jobs are submitted; OpenSSH and a login without a prompt (or a
ControlMaster socket) for a remote cluster. Tested with Slurm 22.05 and
24.11 on Linux™.

## Development

```sh
tools/vendor-deps.sh                 # once: @deckyard/ssh into vendor/
tools/check-all.sh                   # the full gate, as CI runs it
jennifer test src/slurm_test.j       # the test overlays (fakes for Slurm and ssh)
SLURM_GATE=1 tools/check-extra.sh    # against Slurm clusters in Docker
tools/check-docs.sh                  # docs against the code
tools/pack.sh dist                   # build the release archive
```

## Licence

LGPL-3.0-only, see [LICENSE](LICENSE). Copyright (C) 2026 mplx &lt;mplx@jennifer-lang.dev&gt;.

`tools/check-headers.sh` checks every source file's SPDX header against
`deck.toml`.

## Trademarks

Slurm™ is a trademark of SchedMD LLC. Linux™ is the registered trademark of
Linus Torvalds. Docker™ is a trademark of Docker, Inc. Other product and
company names may be trademarks of their respective owners. They are used
only to identify the products this deck works with. This deck is an
independent project, not affiliated with, sponsored or endorsed by them.
