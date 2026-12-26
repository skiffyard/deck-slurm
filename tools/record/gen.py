#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# Turn the output of record.sh into src/topics/fixtures/records_test.j: the
# JSON cut to the fields the deck reads and a few neighbours, the text as
# recorded.
#
#   python3 tools/record/gen.py src/topics/fixtures/records_test.j \
#       REC_22.05_ACCT REC_24.11_ACCT REC_24.11_NOACCT REC2_22.05 REC2_24.11
import json, sys
def load(p): return json.load(open(p))
JOBKEYS=["account","cluster","exit_code","job_id","job_state","name","nodes","partition","state_reason","user_name"]
SACCTKEYS=["account","cluster","exit_code","job_id","name","nodes","partition","state","steps","user"]
def trim_squeue(d):
    out={}
    for k in d:
        if k=="jobs":
            out["jobs"]=[{kk:j[kk] for kk in j if kk in JOBKEYS} for j in d["jobs"]]
        elif k=="meta":
            out["meta"]=d["meta"]
        else:
            out[k]=d[k]
    return out
def trim_sacct(d):
    out={}
    for k in d:
        if k=="jobs":
            js=[]
            for j in d["jobs"]:
                t={kk:j[kk] for kk in j if kk in SACCTKEYS}
                t["steps"]=[{"step":s["step"],"state":s["state"],"exit_code":s["exit_code"]} for s in j.get("steps",[])]
                js.append(t)
            out["jobs"]=js
        else:
            out[k]=d[k]
    return out
def dump(d):
    s=json.dumps(d, indent=2)
    assert "'" not in s
    return s
consts=[]
def const(name, doc, text):
    assert "'" not in text, name
    consts.append((name, doc, text))
src22, src24, src24n, txt22, txt24 = sys.argv[2:7]
const("SQUEUE_JSON_V22_RUNNING", "`squeue --json --states=all --jobs=4` on Slurm 22.05.8: every job, the filter ignored; job 4 running, 5 held, 2 exited 3 (wait status 768), 3 killed by signal 9.", dump(trim_squeue(load(src22+"/squeue-json-run.out"))))
const("SQUEUE_JSON_V22_ENDED", "`squeue --json --states=all --jobs=7` on Slurm 22.05.8, after the runs: job 7 hit its time limit (wait status 15), job 4 cancelled.", dump(trim_squeue(load(src22+"/squeue-json-to.out"))))
for n,doc in [("ok","completed, exit 0"),("fail","failed, exit 3"),("sig","failed, killed by signal 9"),("hold","pending, held"),("to","timed out")]:
    const("SQUEUE_JSON_V24_"+n.upper(), "`squeue --json --states=all --jobs=ID` on Slurm 24.11.5: one job, "+doc+".", dump(trim_squeue(load(src24+"/squeue-json-"+n+".out"))))
for n,doc in [("ok","completed, exit 0"),("fail","failed, exit 3"),("sig","failed, killed by signal 9"),("to","timed out"),("canc","cancelled while pending"),("none","an unknown job: no record")]:
    const("SACCT_JSON_V24_"+n.upper(), "`sacct --json -j ID` on Slurm 24.11.5: "+doc+".", dump(trim_sacct(load(src24+"/sacct-json-"+n+".out"))))
for n,doc in [("fail","failed with exit 3, which this version reports as SUCCESS 0"),("sig","failed, killed by signal 9"),("none","an unknown job: error 9003, exit 0")]:
    const("SACCT_JSON_V22_"+n.upper(), "`sacct --json -j ID` on Slurm 22.05.8: "+doc+".", dump(trim_sacct(load(src22+"/sacct-json-"+n+".out"))))
for n,doc in [("sig","killed by signal 9"),("hold","pending, held"),("to","timed out")]:
    const("SCONTROL_V24_"+n.upper(), "`scontrol show job ID` on Slurm 24.11.5 without accounting: "+doc+".", open(src24n+"/scontrol-"+n+".out").read())
const("SCONTROL_V22_FAIL", "`scontrol show job 2` on Slurm 22.05.8: failed, exit 3.", open(src22+"/scontrol-fail.out").read())
def cfg(p):
    keep=[l for l in open(p).read().splitlines() if l.split(" ")[0] in ("Configuration","AccountingStorageEnforce","AccountingStorageHost","AccountingStorageType","AccountingStorageUser","AuthType","ClusterName","SLURM_CONF","SLURM_VERSION","SlurmctldHost[0]","SelectType")]
    return "\n".join(keep)+"\n"
const("CONFIG_V22", "`scontrol show config` on Slurm 22.05.8 with slurmdbd, cut to some lines.", cfg(src22+"/config.out"))
const("CONFIG_V24", "`scontrol show config` on Slurm 24.11.5 with slurmdbd, cut to some lines.", cfg(src24+"/config.out"))
const("CONFIG_V24_NO_ACCOUNTING", "`scontrol show config` on Slurm 24.11.5 without accounting (the type reads `(null)`), cut to some lines.", cfg(src24n+"/config.out"))
for v,src in [("V22",txt22),("V24",txt24)]:
    sq=[open(src+"/squeue-p-%d.out"%i).read() for i in range(1,9)]
    sa=[open(src+"/sacct-p-%d.out"%i).read() for i in range(1,9)]
    const("SQUEUE_TEXT_"+v, "`squeue -h --states=all --jobs=ID -o %A|%T|%r|%P|%N|%j` on Slurm "+("22.05.8" if v=="V22" else "24.11.5")+" for jobs 1 to 8 (ok, fail, sig, run, held, canc, to, cl), after they ended, one line each.", "".join(sq))
    const("SACCT_TEXT_"+v, "`sacct -n -P -X -j ID -o JobIDRaw,State,ExitCode,Reason,Partition,NodeList,JobName` on Slurm "+("22.05.8" if v=="V22" else "24.11.5")+" for jobs 1 to 8, one line each.", "".join(sa))
out=open(sys.argv[1],"w")
out.write("""# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - recorded command output, kept in src/ because jvc runs the overlays
# from a copy of src/ alone. Recorded on single-node clusters in containers
# (Debian bookworm: Slurm 22.05.8, slurmdbd; Debian trixie: Slurm 24.11.5,
# with and without slurmdbd), the job ids 1 to 8 of one run. The JSON is cut
# to the fields the deck reads and a few neighbours; everything else is as
# the commands printed it. Generated by tools/record/gen.py from the output of tools/record/record.sh.

""")
for name,doc,text in consts:
    out.write("/** %s */\ndef const %s as string init '%s';\n\n" % (doc, name, text))
