#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: exec

/**
 * Submit a small job, wait for it and print how it ended:
 *
 *   jennifer run examples/submit.j                       # on a login node
 *   jennifer run examples/submit.j ada@login.example.org # over ssh
 *
 * Needs a Slurm cluster; CI only parses it.
 */
use io;
use os;

import "@deckyard/ssh/" as ssh;
import "../src/slurm.j" as slurm;

def c as slurm.Cluster init slurm.Cluster{};
if (len(os.ARGS) > 1) {
    $c = slurm.Cluster{backend: "ssh", host: ssh.Host{destination: os.ARGS[1]}};
}
$c = slurm.detect($c);
io.printf("Slurm %s, %s output, accounting %s\n", $c.version, $c.format, $c.accounting);

def s as slurm.Spec init slurm.Spec{script: "hostname\nsleep 5\n"};
$s.name = "jennifer-example";
$s.time = "00:02:00";
def j as slurm.Job init slurm.submit($c, $s);
io.printf("submitted %d\n", $j.id);
def st as slurm.Status init slurm.wait($c, $j, 600000);
io.printf("%s, exit %d, signal %d, from %s\n", $st.stateName, $st.exitCode, $st.signal, $st.source);
