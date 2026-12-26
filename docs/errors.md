# Errors

| Kind | Thrown as | When |
|---|---|---|
| `"slurm"` | `slurm.SlurmError` | the deck's own failures, by `reason` below |
| `"timeout"` | `Error` | `wait`'s deadline (the message names the last failed poll), a local command's deadline; over ssh the ssh deck's, unchanged |
| `"limit"` | `Error` | a JSON decoder cap, a local output or fetch cap; over ssh the ssh deck's, unchanged |
| `"ssh"` | `ssh.SshError` | OpenSSH failed (exit 255), a refused host or word: from `@deckyard/ssh`, unchanged |
| `"cancelled"` | `Error` | the task was cancelled |

| `reason` | Meaning | `command`, `exitCode`, `stderr` |
|---|---|---|
| `"input"` | a value refused before anything ran: a spec field, an option or a prefix of a managed one, a `#PBS` line, a pattern, a cluster field | empty |
| `"start"` | a local program is not on `PATH` or cannot start | the program |
| `"exit"` | a command exited non-zero where the call needs success | set; the last line of `stderr` ends `message` |
| `"data"` | a command's output is not what it prints: not UTF-8, not the format, an unknown state | the command |
| `"unknown"` | no source knows the job: gone from the controller, no accounting record | empty |
| `"local"` | a local file or directory could not be made, written, read or removed: a stream file, a `fetch` file (those written are removed again), a local workspace | empty |

```jennifer
try {
    def j as slurm.Job init slurm.submit($c, $s);
} catch (e) {
    if ($e.kind == "slurm") {
        def err as slurm.SlurmError init $e;
        io.printf("%s (%s, exit %d)\n", $err.message, $err.command, $err.exitCode);
    } elseif ($e.kind == "ssh") {
        io.printf("no connection: %s\n", $e.message);
    } else {
        throw $e;
    }
}
```

Which deck speaks depends on the backend:

| Backend | A deadline, a cap | A refusal, a missing program |
|---|---|---|
| `"local"` | same kind, message `slurm: <command>: ...` | `SlurmError`, reason `"input"`, `"start"` or `"local"` |
| `"ssh"` | from `@deckyard/ssh`, unchanged (`ssh: ...`) | `ssh.SshError`, unchanged |

Locally no ssh is involved, so nothing says `ssh:`, although the deck runs
the program through `ssh.runLocal`. Over ssh the caller chose OpenSSH,
and its errors (exit 255, a refused host key, its deadlines) are the ssh
deck's to report. A cancelled task stays `"cancelled"` either way.

Match `kind` and `reason`, never the message. A helper that takes a caught
error is typed `slurm.SlurmError`, not `Error`, which refuses a struct.
