# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - the test fakes, kept in src/ because jvc runs the overlays from a
# copy of src/ alone: one stand-in for the Slurm commands and one for `ssh`
# (POSIX sh, written out by `fakeDir`).

/**
 * The stand-in for `sbatch`, `squeue`, `sacct`, `scontrol` and `scancel`,
 * installed under each name. It appends its name and arguments, one per
 * line and then a `----` line, to `$FAKE_SLURM_DIR/argv.log` and counts its
 * calls in `<name>.count`. For call N it replays `<name>.N.out`, `.err` and
 * `.exit` when `<name>.N.exit` exists, else `<name>.out`, `.err` and
 * `.exit`; without either it fails with exit 99. `sbatch` saves its stdin
 * to `sbatch.N.stdin`; with `sbatch.run` it also runs the script in its
 * `--chdir` directory (not at all without one), output to `slurm-<id>.out`
 * there, before answering (the id is the first line of the answer).
 */
def const FAKE_SLURM as string init '#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# A stand-in for the Slurm commands in the tests of @skiffyard/slurm.
dir="${FAKE_SLURM_DIR:?FAKE_SLURM_DIR is not set}"
cmd="${0##*/}"
n=$(cat "$dir/$cmd.count" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$dir/$cmd.count"
{ printf "%s\n" "$cmd"; for a in "$@"; do printf "%s\n" "$a"; done; printf -- "----\n"; } >>"$dir/argv.log"
key="$cmd.$n"
if [ ! -e "$dir/$key.exit" ]; then key="$cmd"; fi
if [ "$cmd" = sbatch ]; then
    cat >"$dir/sbatch.$n.stdin"
    if [ -e "$dir/sbatch.run" ]; then
        id=$(head -n 1 "$dir/$key.out")
        wd=$(sed -n "s/^#SBATCH --chdir=//p" "$dir/sbatch.$n.stdin")
        if [ -n "$wd" ]; then (cd "$wd" && sh "$dir/sbatch.$n.stdin" >"slurm-$id.out" 2>&1); fi
    fi
fi
if [ -e "$dir/$key.sleep" ]; then sleep "$(cat "$dir/$key.sleep")"; fi
if [ ! -e "$dir/$key.exit" ]; then
    echo "fake $cmd: no answer for call $n" >&2
    exit 99
fi
if [ -e "$dir/$key.out" ]; then cat "$dir/$key.out"; fi
if [ -e "$dir/$key.err" ]; then cat "$dir/$key.err" >&2; fi
exit "$(cat "$dir/$key.exit")"
';

/**
 * The stand-in for `ssh`. It logs its arguments as the Slurm fake does, to
 * `ssh.log`. `-N` (a master) creates the `ControlPath` file, `-O check`
 * answers whether it exists, `-O exit` removes it; anything else hands the
 * command line after the destination to `sh -c` on this machine, stdin
 * and all. With `ssh.exit` it replays `ssh.err` and that exit code instead;
 * `ssh.sleep` waits first.
 */
def const FAKE_SSH as string init '#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# A stand-in for ssh in the tests of @skiffyard/slurm.
dir="${FAKE_SLURM_DIR:?FAKE_SLURM_DIR is not set}"
{ for a in "$@"; do printf "%s\n" "$a"; done; printf -- "----\n"; } >>"$dir/ssh.log"
key=run
control=""
cmd=""
while [ $# -gt 0 ]; do
    case "$1" in
        -O) key="$2"; shift 2 ;;
        -N) key=master; shift ;;
        -F|-p|-i|-J) shift 2 ;;
        -o)
            case "$2" in ControlPath=*) control="${2#ControlPath=}" ;; esac
            shift 2 ;;
        --) cmd="$3"; break ;;
        *) shift ;;
    esac
done
control=$(printf "%s" "$control" | sed "s/%%/%/g")
if [ -e "$dir/ssh.sleep" ]; then sleep "$(cat "$dir/ssh.sleep")"; fi
if [ -e "$dir/ssh.exit" ]; then
    if [ -e "$dir/ssh.err" ]; then cat "$dir/ssh.err" >&2; fi
    exit "$(cat "$dir/ssh.exit")"
fi
case "$key" in
    master) : >"$control"; exit 0 ;;
    check)
        if [ -e "$control" ]; then exit 0; fi
        echo "Control socket connect($control): No such file or directory" >&2
        exit 255 ;;
    exit) rm -f "$control"; echo "Exit request sent." >&2; exit 0 ;;
esac
exec sh -c "$cmd"
';

/** The Slurm commands the fake stands in for. */
def const FAKE_COMMANDS as list of string init ["sbatch", "squeue", "sacct", "scontrol", "scancel"];
