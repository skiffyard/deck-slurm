#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: exec

/**
 * One round trip: upload a directory, run a job on it in a workspace under
 * a base directory the compute nodes see, fetch the result, remove the
 * workspace:
 *
 *   jennifer run examples/roundtrip.j ada@login.example.org /scratch/ada
 *
 * Needs a Slurm cluster reachable over ssh; CI only parses it.
 */
use fs;
use io;
use os;

import "@deckyard/ssh/" as ssh;
import "../src/slurm.j" as slurm;

if (len(os.ARGS) < 3) {
    io.eprintf("usage: roundtrip.j [user@]login-node base-directory\n");
    exit 2;
}
def c as slurm.Cluster init slurm.Cluster{backend: "ssh", host: ssh.Host{destination: os.ARGS[1]}};
def inputs as string init fs.makeTempDir("", "slurm-example-");
defer fs.removeAll($inputs);
fs.writeString($inputs + "/numbers.txt", "3\n1\n2\n");

def s as slurm.Spec init slurm.Spec{script: "sort -n numbers.txt > sorted.txt\n"};
$s.name = "jennifer-roundtrip";
$s.time = "00:05:00";
def t as slurm.Trip init slurm.Trip{
    spec: $s,
    results: $inputs + "/results",
    patterns: ["sorted.txt", "slurm-*.out"]
};
$t.base = os.ARGS[2];
$t.inputs = $inputs;
$t.timeoutMs = 900000;
def out as slurm.Outcome init slurm.roundTrip($c, $t);
io.printf("job %d: %s\n", $out.job.id, $out.status.stateName);
for (def f in $out.files) {
    io.printf("fetched %s\n", $f);
}
if (slurm.succeeded($out.status)) {
    io.printf("%s", fs.readString($inputs + "/results/sorted.txt"));
}
