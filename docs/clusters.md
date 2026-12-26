# Clusters

A `Cluster` says where the Slurm commands run. It is a struct whose fields
all have defaults, so `slurm.Cluster{}` is this machine; every call checks
the fields.

| `backend` | Literal | Runs commands |
|---|---|---|
| `"local"` (default) | `slurm.Cluster{}` | on this machine, a login node: spawned with a deadline and output caps |
| `"ssh"` | `slurm.Cluster{backend: "ssh", host: h}` | on the login node `h` (an `ssh.Host`) through `@deckyard/ssh`: `BatchMode=yes`, strict host keys, every word quoted |

Both backends go through the same layer: `slurm.run` and `slurm.output`
for any command, and every other call of the deck on top of them.

```jennifer
def here as slurm.Cluster init slurm.Cluster{};
def there as slurm.Cluster init slurm.Cluster{
    backend: "ssh",
    host: ssh.Host{destination: "ada@login.hpc.example.org", jump: "gw.example.org"}
};
def r as os.Result init slurm.run($there, ["sinfo", "--noheader", "--format=%P %a"]);
io.printf("%s", $r.stdout);
```

## Settings

| Field | Default | Meaning |
|---|---|---|
| `format` | `""` | `"json"` or `"parsable"`; `""` lets `detect` choose |
| `accounting` | `""` | `"yes"` (final states from `sacct`) or `"no"` (`scontrol show job`); `""` lets `detect` read it |
| `timeoutMs` | 0 | deadline of one command; 0 is 60 s locally, the host's own over ssh |
| `maxOutput` | 0 | cap on each output stream; 0 is 16 MiB locally, the host's own over ssh; at most `MAX_READ` (256 MiB), `math.MAX_INT` for `MAX_READ` |
| `maxFetch` | 0 | cap on `fetch`, 0 for 64 MiB; at most `MAX_READ`, `math.MAX_INT` for `MAX_READ` |
| `pollMs`, `maxPollMs` | 0 | first and longest pause of `wait`: 2 s doubling to 60 s |

Over ssh a non-zero `timeoutMs` or `maxOutput` replaces the host's
(`timeoutMs`, `maxOutput` of the `ssh.Host`) for each call; transfers keep
the host's transfer deadline.

## detect

`slurm.detect(c)` runs `scontrol show config` once and fills in what is
left open. Call it once and keep the result: a call that needs an open
field runs it again.

| Field | Set from | Value |
|---|---|---|
| `version` | `SLURM_VERSION` | always |
| `format` | the version | `"json"` from 23.02, `"parsable"` before |
| `accounting` | `AccountingStorageType` | `"no"` for `accounting_storage/none`, `(null)` or empty, else `"yes"` |

```jennifer
def c as slurm.Cluster init slurm.detect(slurm.Cluster{});
io.printf("Slurm %s, %s output, accounting %s\n", $c.version, $c.format, $c.accounting);
```

A cluster built without the JSON plugins (`squeue --json` answers with a
plugin error) takes `$c.format = "parsable";` before or after `detect`.

## Logins with a one-time password

An `"ssh"` cluster uses its host as given, so a cluster that asks for a code at every
login needs one login shared by all calls: open a ControlMaster with a
prompt and pass its host.

```jennifer
def m as ssh.Master init ssh.openMaster(ssh.Host{destination: "ada@login.hpc.example.org"}, true);
defer ssh.closeMaster($m);
def c as slurm.Cluster init slurm.detect(slurm.Cluster{backend: "ssh", host: $m.host});
```

`roundTrip` opens a master without a prompt by itself when the host has
none, and closes it at the end.

## run and output

| Function | A non-zero exit |
|---|---|
| `slurm.run(c, argv)` | comes back in `os.Result` |
| `slurm.output(c, argv)` | throws reason `"exit"` with the command, exit code and stderr |

Locally the program is looked up on `PATH` (a missing one is reason
`"start"`), its streams go to files in a private directory, and at the
deadline, a cap or a cancelled task its process group gets SIGTERM, then
SIGKILL (`ssh.runLocal`). Over ssh,
exit 255 is OpenSSH's own failure and throws an `ssh.SshError`; a word
with a control character is refused by both backends, one with `\` or `!`
by ssh.
