#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# Record the Slurm output the test fixtures are made of. Run as `ada` inside
# a fresh tools/gate container (job ids from 1); it writes /tmp/rec (the
# JSON and scontrol recordings) and /tmp/rec2 (the parsable formats as the
# deck asks for them). Copy both out with `docker cp`, then run gen.py.
#
#   docker exec CONTAINER su ada -c "sh /deck/tools/record/record.sh"
cd /home/ada
R=/tmp/rec; rm -rf $R; mkdir -p $R
sub() { printf '#!/bin/sh\n%s\n' "$2" | sbatch --parsable $3 > $R/sbatch-$1.out 2> $R/sbatch-$1.err; echo $? > $R/sbatch-$1.exit; cat $R/sbatch-$1.out; }
ok=$(sub ok "echo hi; sleep 1" "--job-name=ok")
fail=$(sub fail "echo bad >&2; exit 3" "--job-name=fail")
sig=$(sub sig 'kill -9 $$' "--job-name=sig")
run=$(sub run "sleep 300" "--job-name=run")
hold=$(sub hold "true" "--hold --job-name=held")
canc=$(sub canc "sleep 300" "--job-name=canc")
to=$(sub to "sleep 300" "--time=1 --job-name=to")
sub cl "true" "-M jtest --job-name=cl" >/dev/null
echo "$ok $fail $sig $run $hold $canc $to" > $R/ids
sleep 6
scancel $canc; sleep 2
for n in ok fail sig run hold canc; do
  eval id=\$$n
  squeue --json --states=all --jobs=$id > $R/squeue-json-$n.out 2>$R/squeue-json-$n.err; echo $? > $R/squeue-json-$n.exit
  squeue -h --states=all --jobs=$id -o '%A|%T|%r|%P|%N|%M|%j' > $R/squeue-p-$n.out 2>$R/squeue-p-$n.err; echo $? > $R/squeue-p-$n.exit
  scontrol show job $id > $R/scontrol-$n.out 2>$R/scontrol-$n.err; echo $? > $R/scontrol-$n.exit
  sacct --json -j $id > $R/sacct-json-$n.out 2>$R/sacct-json-$n.err; echo $? > $R/sacct-json-$n.exit
  sacct -n -P -X -j $id -o JobIDRaw,State,ExitCode,Partition,NodeList,Elapsed,JobName > $R/sacct-p-$n.out 2>$R/sacct-p-$n.err; echo $? > $R/sacct-p-$n.exit
done
squeue --json --states=all --jobs=999999 > $R/squeue-json-none.out 2>$R/squeue-json-none.err; echo $? > $R/squeue-json-none.exit
squeue -h --states=all --jobs=999999 -o '%A|%T' > $R/squeue-p-none.out 2>$R/squeue-p-none.err; echo $? > $R/squeue-p-none.exit
scontrol show job 999999 > $R/scontrol-none.out 2>$R/scontrol-none.err; echo $? > $R/scontrol-none.exit
sacct --json -j 999999 > $R/sacct-json-none.out 2>$R/sacct-json-none.err; echo $? > $R/sacct-json-none.exit
sacct -n -P -X -j 999999 -o JobIDRaw,State > $R/sacct-p-none.out 2>$R/sacct-p-none.err; echo $? > $R/sacct-p-none.exit
scancel 999999 > $R/scancel-none.out 2>$R/scancel-none.err; echo $? > $R/scancel-none.exit
scancel $run > $R/scancel-run.out 2>$R/scancel-run.err; echo $? > $R/scancel-run.exit
scancel $hold
scontrol show config > $R/config.out 2>&1
sbatch --version > $R/version.out 2>&1
echo waiting for timeout; sleep 100
squeue --json --states=all --jobs=$to > $R/squeue-json-to.out 2>$R/squeue-json-to.err
scontrol show job $to > $R/scontrol-to.out 2>&1
sacct --json -j $to > $R/sacct-json-to.out 2>&1
sacct -n -P -X -j $to -o JobIDRaw,State,ExitCode,Partition,NodeList,Elapsed,JobName > $R/sacct-p-to.out 2>&1
sleep 3
for n in run hold; do
  eval id=\$$n
  squeue --json --states=all --jobs=$id > $R/squeue-json-$n-after.out 2>&1
  sacct -n -P -X -j $id -o JobIDRaw,State,ExitCode,Partition,NodeList,Elapsed,JobName > $R/sacct-p-$n-after.out 2>&1
  scontrol show job $id > $R/scontrol-$n-after.out 2>&1
done
R=/tmp/rec2; rm -rf $R; mkdir -p $R
for id in 1 2 3 4 5 6 7 8 999999; do
  squeue -h --states=all --jobs=$id -o '%A|%T|%r|%P|%N|%j' > $R/squeue-p-$id.out 2>$R/squeue-p-$id.err; echo $? > $R/squeue-p-$id.exit
  sacct -n -P -X -j $id -o JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName > $R/sacct-p-$id.out 2>$R/sacct-p-$id.err; echo $? > $R/sacct-p-$id.exit
done
squeue -M jtest --json --states=all --jobs=8 > $R/squeue-json-M-8.out 2>&1
echo DONE
