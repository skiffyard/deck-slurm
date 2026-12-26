# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * White-box tests: jennifer test src/slurm_test.j (from the deck root)
 *
 * No test needs a cluster or a network. A fake for the Slurm commands
 * (POSIX sh, installed as `sbatch`, `squeue`, `sacct`, `scontrol` and
 * `scancel`) logs each argument list and replays output recorded on real
 * clusters (Slurm 22.05.8 and 24.11.5); a fake `ssh` runs the command line
 * it gets with the local `sh`, so the remote backend goes through
 * `@deckyard/ssh` for real, quoting, stdin and tar streams included. Both
 * fakes and the recordings live in `topics/fixtures/`, inside src/,
 * because jvc runs the overlays from a copy of src/ alone. The topic
 * overlays are fragments spliced in here, not standalone suites.
 */
use testing;

include "topics/core_test.j";
include "topics/job_test.j";
include "topics/status_test.j";
include "topics/files_test.j";
