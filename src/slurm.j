# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: exec

/**
 * The Slurm workload manager through its commands (`sbatch`, `squeue`,
 * `sacct`, `scontrol`, `scancel`), run on this machine (a login node) or on
 * a login node over `ssh` through `@deckyard/ssh`: its quoting, deadlines,
 * caps, ControlMaster sessions and workspaces.
 *
 * A job spec is a struct rendered into the `#SBATCH` header, every value
 * checked against a narrow character set. `submit` uses `sbatch
 * --parsable`, `status` asks `squeue`, the final state comes from `sacct`,
 * or `scontrol show job` on a cluster without accounting; JSON from Slurm
 * 23.02, fixed `|`-separated fields before. `wait` polls with backoff.
 * `roundTrip` makes a workspace, uploads, submits, waits, fetches by
 * pattern and removes the workspace, cancelling the job and removing the
 * workspace on any error.
 *
 * | topic | covers |
 * | --- | --- |
 * | `core` | `Cluster`, `run`, `output`, `detect`, `SlurmError` |
 * | `job` | `Spec`, `render`, `Job`, `job`, `submit`, `cancel` |
 * | `status` | `JobState`, `Status`, `status`, `final`, `wait`, `isFinal`, `succeeded` |
 * | `files` | `Workspace`, `workspace`, `upload`, `fetch`, `cleanup`, `Trip`, `roundTrip` |
 *
 * @module slurm
 * @see https://slurm.schedmd.com/sbatch.html
 * @example
 *   def c as slurm.Cluster init slurm.detect(slurm.Cluster{
 *       backend: "ssh",
 *       host: ssh.Host{destination: "ada@hpc.example.org"}
 *   });
 *   def s as slurm.Spec init slurm.Spec{script: "srun hostname\n", partition: "short"};
 *   def job as slurm.Job init slurm.submit($c, $s);
 *   def st as slurm.Status init slurm.wait($c, $job, 3600000);
 */
use archive;
use convert;
use encoding;
use fs;
use json;
use lists;
use maps;
use math;
use os;
use path;
use regex;
use strings;
use task;
use time;

import "@deckyard/ssh/" as ssh;

include "topics/core.j";
include "topics/job.j";
include "topics/status.j";
include "topics/files.j";
