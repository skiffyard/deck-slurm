# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - job: the job spec, its `#SBATCH` header, `submit` and `cancel`.
# Spliced into slurm.j via include.

/** The largest batch script `render` writes, in bytes: Slurm's default `max_script_size`. */
export def const MAX_SCRIPT as int init 4194304;

# a job name, an account: no white space, quotes, `#` or `=`
def const NAME_VALUE as string init '^[A-Za-z0-9._+-]+$';

# one partition or a comma-separated list
def const PARTITION_VALUE as string init '^[A-Za-z0-9._-]+(,[A-Za-z0-9._-]+)*$';

# a time limit: minutes, minutes:seconds, hours:minutes:seconds, days-hours,
# days-hours:minutes, days-hours:minutes:seconds, or no limit
def const TIME_VALUE as string init '^(UNLIMITED|INFINITE|[0-9]+(:[0-9]+){0,2}|' +
    '[0-9]+-[0-9]+(:[0-9]+){0,2})$';

# memory per node: a number and an optional unit
def const MEMORY_VALUE as string init '^[0-9]+[KMGT]?$';

# generic resources: `name[:type][:count]`, comma-separated
def const GRES_VALUE as string init '^[A-Za-z0-9_.-]+(:[A-Za-z0-9_.-]+)*(,[A-Za-z0-9_.-]+(:[A-Za-z0-9_.-]+)*)*$';

# an output or error file pattern (`%j`, `%x`, ...) or a directory
def const FILE_VALUE as string init '^[A-Za-z0-9._/%+=@,-]+$';

# an absolute path without white space or shell syntax
def const ABSOLUTE_VALUE as string init '^/[A-Za-z0-9._/+=@,-]*$';

# an environment variable name
def const ENV_NAME as string init '^[A-Za-z_][A-Za-z0-9_]*$';

# one more sbatch option: `--name` or `--name=value`
def const OPTION_VALUE as string init '^--[a-z][a-z0-9-]*(=[A-Za-z0-9._/%+=@,:-]+)?$';

# a line sbatch reads as an option, also with white space in front:
# `#SBATCH`, and the `#PBS` and `#BSUB` directives it reads unless told
# `--ignore-pbs`
def const DIRECTIVE_LINE as string init '(?m)^[ \t]*#(SBATCH|PBS|BSUB)';

# what a script may not hold: control characters but tab and newline
def const SCRIPT_CONTROL as string init '[\x00-\x08\x0b-\x1f\x7f-\x9f]';

# the options `Spec` writes itself, and those that change what a submission is
# (`--wrap` replaces the script, `--wait` holds the call for the job's lifetime,
# arrays and dependencies are not handled yet, `--ignore-pbs` is always
# passed). sbatch takes any unambiguous prefix of a long option, so a prefix
# of one of these is refused too
def const MANAGED_OPTIONS as list of string init [
    "account",
    "array",
    "chdir",
    "cpus-per-task",
    "dependency",
    "error",
    "gres",
    "ignore-pbs",
    "job-name",
    "mem",
    "nodes",
    "ntasks",
    "output",
    "parsable",
    "partition",
    "test-only",
    "time",
    "wait",
    "wrap"
];

# what `sbatch --parsable` prints: the job id, and `;cluster` on a
# multi-cluster or federated system
def const SUBMITTED as string init '^([0-9]+)(;([A-Za-z0-9_.][A-Za-z0-9_.-]*))?$';

# a cluster name
def const CLUSTER_NAME as string init '^[A-Za-z0-9_.][A-Za-z0-9_.-]*$';

/**
 * A batch job: the script and the `#SBATCH` options it is rendered with.
 * Only `script` must be named, every other field has a default:
 * `slurm.Spec{script: "srun ./simulate\n", time: "02:00:00"}`. `render` and
 * `submit` check every value. A string left `""` and a number left 0 is not
 * written, so Slurm's default applies.
 *
 * @field script {string} the commands, without a `#!` line or `#SBATCH`, `#PBS` or `#BSUB`
 *   lines; no control characters but tab and newline
 * @field name {string} `--job-name`: letters, digits, `.`, `_`, `+`, `-`
 * @field shell {string} the interpreter for the `#!` line, an absolute path; `""` for `/bin/sh`
 * @field partition {string} `--partition`, one name or several separated by `,`
 * @field account {string} `--account`
 * @field time {string} `--time`: `M`, `M:S`, `H:M:S`, `D-H`, `D-H:M`, `D-H:M:S` or `UNLIMITED`
 * @field nodes {int} `--nodes`
 * @field tasks {int} `--ntasks`
 * @field cpusPerTask {int} `--cpus-per-task`
 * @field memory {string} `--mem`, memory per node: a number and an optional `K`, `M`, `G` or `T`
 * @field gres {string} `--gres`, such as `gpu:a100:2`
 * @field output {string} `--output`, a file pattern such as `out-%j.txt`
 * @field error {string} `--error`, a file pattern
 * @field chdir {string} `--chdir`, an absolute directory
 * @field env {map of string to string} variables the script exports before its commands
 * @field options {list of string} more options as `--name` or `--name=value`; the ones the fields
 *   set and `--wrap`, `--wait`, `--parsable`, `--array`, `--dependency`, `--test-only`,
 *   `--ignore-pbs`, and any prefix of one of those (sbatch reads `--arr` as `--array`), are refused
 */
export def struct Spec {
    script as string,
    name as string init "",
    shell as string init "",
    partition as string init "",
    account as string init "",
    time as string init "",
    nodes as int init 0,
    tasks as int init 0,
    cpusPerTask as int init 0,
    memory as string init "",
    gres as string init "",
    output as string init "",
    error as string init "",
    chdir as string init "",
    env as map of string to string init {},
    options as list of string init []
};

/**
 * A submitted job.
 *
 * @field id {int} the job id
 * @field cluster {string} the cluster `sbatch` named (`id;cluster`), `""` for the default one;
 *   later calls pass it as `-M`
 */
export def struct Job {
    id as int,
    cluster as string
};

/**
 * A job by its id, for a job submitted elsewhere.
 *
 * @param id {int} the job id
 * @return {Job} the job on the default cluster
 * @throws {SlurmError} kind "slurm" (reason "input") if the id is not positive
 */
export func job(id as int) as Job {
    def j as Job init Job{id: $id, cluster: ""};
    checkJob($j);
    return $j;
}

/**
 * Refuse a job without a positive id or with an unusable cluster name.
 *
 * @param j {Job} the job
 * @throws {SlurmError} kind "slurm" (reason "input") for a refused field
 */
func checkJob(j as Job) {
    if ($j.id <= 0) {
        fail("input", "a job id is positive, got " + convert.toString($j.id));
    }
    if ($j.cluster != "" and not regex.matches(CLUSTER_NAME, $j.cluster)) {
        fail("input", "a cluster name holds letters, digits, ., _ and -, got " +
            shown($j.cluster));
    }
}

/**
 * The `-M cluster` arguments for a job on a named cluster.
 *
 * @param j {Job} the job
 * @return {list of string} `["-M", cluster]`, or empty for the default cluster
 */
func clusterArgs(j as Job) {
    if ($j.cluster == "") {
        return [];
    }
    return ["-M", $j.cluster];
}

/**
 * Refuse a string option that does not match its pattern.
 *
 * @param value {string} the value, `""` for not set
 * @param pattern {string} what it must match
 * @param field {string} the field, for the message
 * @throws {SlurmError} kind "slurm" (reason "input") if it does not match
 */
func checkValue(value as string, pattern as string, field as string) {
    if ($value != "" and not regex.matches($pattern, $value)) {
        fail(
            "input",
            "the job's " + $field + " " + shown($value) +
                " holds characters an #SBATCH line cannot carry or is malformed");
    }
}

/**
 * Refuse a count that is negative.
 *
 * @param value {int} the count, 0 for not set
 * @param field {string} the field, for the message
 * @throws {SlurmError} kind "slurm" (reason "input") if it is negative
 */
func checkCount(value as int, field as string) {
    if ($value < 0) {
        fail("input", "the job's " + $field + " is negative");
    }
}

/**
 * Refuse a spec with a value the header or the script cannot carry.
 *
 * @param s {Spec} the spec
 * @throws {SlurmError} kind "slurm" (reason "input") for a refused value
 */
func checkSpec(s as Spec) {
    if (strings.trim($s.script) == "") {
        fail("input", "the job's script is empty");
    }
    if (regex.matches(SCRIPT_CONTROL, $s.script)) {
        fail("input", "the job's script holds a control character other than tab and newline");
    }
    if (strings.startsWith($s.script, "#!")) {
        fail("input", "the job's script starts with #!; set the shell field instead");
    }
    if (regex.matches(DIRECTIVE_LINE, $s.script)) {
        fail(
            "input",
            "the job's script holds an #SBATCH, #PBS or #BSUB line; set the spec's fields instead");
    }
    checkValue($s.name, NAME_VALUE, "name");
    checkValue($s.shell, ABSOLUTE_VALUE, "shell");
    checkValue($s.partition, PARTITION_VALUE, "partition");
    checkValue($s.account, NAME_VALUE, "account");
    checkValue($s.time, TIME_VALUE, "time");
    checkCount($s.nodes, "node count");
    checkCount($s.tasks, "task count");
    checkCount($s.cpusPerTask, "CPUs per task");
    checkValue($s.memory, MEMORY_VALUE, "memory");
    checkValue($s.gres, GRES_VALUE, "gres");
    checkValue($s.output, FILE_VALUE, "output file");
    checkValue($s.error, FILE_VALUE, "error file");
    checkValue($s.chdir, ABSOLUTE_VALUE, "working directory");
    for (def name in $s.env) {
        if (not regex.matches(ENV_NAME, $name)) {
            fail(
                "input",
                "the job's environment variable name " + shown($name) +
                    " is not a shell name");
        }
        if (regex.matches(CONTROL, $s.env[$name])) {
            fail("input", "the job's environment variable " + $name +
                " holds a control character");
        }
    }
    for (def opt in $s.options) {
        if (not regex.matches(OPTION_VALUE, $opt)) {
            fail(
                "input",
                "the job's option " + shown($opt) +
                    " is not --name or --name=value with a plain value");
        }
        def key as string init $opt[2..];
        def at as int init strings.indexOf($key, "=");
        if ($at >= 0) {
            $key = $key[..$at];
        }
        for (def managed in MANAGED_OPTIONS) {
            if (strings.startsWith($managed, $key)) {
                fail(
                    "input",
                    "the job's option --" + $key + " is --" + $managed +
                        " or a prefix of it, set by a field of the spec or not supported");
            }
        }
    }
}

/**
 * A word in single quotes for `sh`: `'` becomes `'\''`.
 *
 * @param word {string} the word
 * @return {string} the quoted word
 */
func shellQuote(word as string) {
    return "'" + strings.replace($word, "'", "'\\''") + "'";
}

/**
 * The batch script for a spec: the `#!` line, one `#SBATCH` line per value
 * set, an `export` line per environment variable (values in single
 * quotes), then the script.
 *
 * @param s {Spec} the spec
 * @return {string} the batch script, ending in a newline
 * @throws {SlurmError} kind "slurm" (reason "input") for a value the header cannot carry, a script
 *   with `#!` or `#SBATCH` lines, `\r` or NUL, or a result over `MAX_SCRIPT` bytes
 * @example
 *   io.printf("%s", slurm.render($s));
 */
export func render(s as Spec) as string {
    checkSpec($s);
    def shell as string init $s.shell;
    if ($shell == "") {
        $shell = "/bin/sh";
    }
    def lines as list of string init ["#!" + $shell];
    def names as list of string init [
        "job-name",
        "partition",
        "account",
        "time",
        "mem",
        "gres",
        "output",
        "error",
        "chdir"
    ];
    def values as list of string init [
        $s.name,
        $s.partition,
        $s.account,
        $s.time,
        $s.memory,
        $s.gres,
        $s.output,
        $s.error,
        $s.chdir
    ];
    def counts as list of int init [$s.nodes, $s.tasks, $s.cpusPerTask];
    def countNames as list of string init ["nodes", "ntasks", "cpus-per-task"];
    for (def i in 0..len($names)) {
        if ($values[$i] != "") {
            $lines[] = "#SBATCH --" + $names[$i] + "=" + $values[$i];
        }
    }
    for (def i in 0..len($counts)) {
        if ($counts[$i] > 0) {
            $lines[] = "#SBATCH --" + $countNames[$i] + "=" + convert.toString($counts[$i]);
        }
    }
    for (def opt in $s.options) {
        $lines[] = "#SBATCH " + $opt;
    }
    for (def name in $s.env) {
        $lines[] = "export " + $name + "=" + shellQuote($s.env[$name]);
    }
    def script as string init strings.join($lines, "\n") + "\n" + $s.script;
    if (not strings.endsWith($script, "\n")) {
        $script = $script + "\n";
    }
    if (encoding.lenBytes($script) > MAX_SCRIPT) {
        fail("input", "the batch script is over " + convert.toString(MAX_SCRIPT) + " bytes");
    }
    return $script;
}

/**
 * Submit a job: the rendered script on the standard input of `sbatch
 * --parsable`, so nothing is written to the cluster's filesystem. The job
 * starts in `chdir`, else in the directory `sbatch` runs in (the home
 * directory over ssh).
 *
 * @param c {Cluster} the cluster
 * @param s {Spec} the spec
 * @return {Job} the job id, and its cluster when `sbatch` names one
 * @throws {SlurmError} kind "slurm": reason "input" for a refused spec, "exit" if `sbatch` refuses
 *   the job (its message in `stderr`), "data" if it prints something other than an id
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   def job as slurm.Job init slurm.submit($c, $s);
 *   io.printf("submitted %d\n", $job.id);
 */
export func submit(c as Cluster, s as Spec) as Job {
    def script as string init render($s);
    def argv as list of string init ["sbatch", "--parsable", "--ignore-pbs"];
    def r as os.Result init command($c, $argv, $script, true);
    if ($r.exitCode != 0) {
        exited($argv, $r);
    }
    return submitted($r.stdout);
}

/**
 * The job `sbatch --parsable` printed: `id` or `id;cluster`.
 *
 * @param out {string} its standard output
 * @return {Job} the job
 * @throws {SlurmError} kind "slurm" (reason "data") for anything else
 */
func submitted(out as string) {
    def t as string init strings.trim($out);
    def m as regex.Match init regex.find(SUBMITTED, $t);
    if ($m.start == -1) {
        malformed("sbatch", "expected a job id, got " + shown($t));
    }
    def id as int;
    try {
        $id = convert.toInt($m.groups[0]);
    } catch (e) {
        malformed("sbatch", "the job id " + shown($m.groups[0]) + " is out of range");
    }
    if ($id <= 0) {
        malformed("sbatch", "the job id is 0");
    }
    return Job{id: $id, cluster: $m.groups[2]};
}

/**
 * Cancel a job (`scancel`). Cancelling a job that has ended, or that the
 * cluster no longer knows, is not an error: `scancel` exits 0 for both.
 *
 * @param c {Cluster} the cluster
 * @param j {Job} the job
 * @return {null} nothing
 * @throws {SlurmError} kind "slurm": reason "input" for a refused job, "exit" if `scancel` fails
 * @throws {ssh.SshError} kind "ssh", unchanged
 * @throws {Error} kind "timeout" and "limit", as `run`
 * @example
 *   slurm.cancel($c, $job);
 */
export func cancel(c as Cluster, j as Job) as null {
    checkJob($j);
    output($c, lists.concat(lists.concat(["scancel"], clusterArgs($j)), [convert.toString($j.id)]));
}
