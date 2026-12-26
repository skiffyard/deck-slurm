# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# slurm - white-box tests for the job topic: specs, the #SBATCH header,
# submit and cancel. Spliced into slurm_test.j via include.

/**
 * A spec with one string field set, by the field's name.
 *
 * @param field {string} the field
 * @param value {string} its value
 * @return {Spec} the spec
 */
func specWith(field as string, value as string) {
    def s as Spec init Spec{script: "true\n"};
    match ($field) {
        when "name" { $s.name = $value; }
        when "shell" { $s.shell = $value; }
        when "partition" { $s.partition = $value; }
        when "account" { $s.account = $value; }
        when "time" { $s.time = $value; }
        when "memory" { $s.memory = $value; }
        when "gres" { $s.gres = $value; }
        when "output" { $s.output = $value; }
        when "error" { $s.error = $value; }
        when "chdir" { $s.chdir = $value; }
        when "option" { $s.options = [$value]; }
        when "env" { $s.env = {"VALUE": $value}; }
        else { $s.script = $value; }
    }
    return $s;
}

/**
 * Assert that `render` refuses a value for a field.
 *
 * @param field {string} the field
 * @param value {string} the value
 */
func assertRefused(field as string, value as string) {
    try {
        render(specWith($field, $value));
        missed($field + " took " + $value);
    } catch (e) {
        if ($e.kind != "slurm") {
            testing.assertEqual($field + ": " + $e.kind + ": " + $e.message, "a slurm error");
        }
        assertSlurm($e, "input");
    }
}

func testSpecDefaults() {
    def s as Spec init Spec{script: "srun x\n"};
    testing.assertEqual($s.script, "srun x\n");
    testing.assertEqual($s.name, "");
    testing.assertEqual($s.nodes, 0);
    testing.assertEqual(len($s.env), 0);
    testing.assertEqual(len($s.options), 0);
}

func testRenderMinimalSpec() {
    testing.assertEqual(render(Spec{script: "srun hostname"}), "#!/bin/sh\nsrun hostname\n");
    testing.assertEqual(render(Spec{script: "a\nb\n"}), "#!/bin/sh\na\nb\n");
}

func testRenderEveryField() {
    def s as Spec init Spec{script: "srun ./sim in.dat\n"};
    $s.name = "sim-1.2_a+b";
    $s.shell = "/bin/bash";
    $s.partition = "gpu,short";
    $s.account = "proj_42";
    $s.time = "1-02:30:00";
    $s.nodes = 2;
    $s.tasks = 16;
    $s.cpusPerTask = 4;
    $s.memory = "64G";
    $s.gres = "gpu:a100:2";
    $s.output = "out-%x-%j.txt";
    $s.error = "logs/err-%j.txt";
    $s.chdir = "/scratch/ada/run";
    $s.env = {"OMP_NUM_THREADS": "4", "LABEL": "a b"};
    $s.options = ["--qos=normal", "--exclusive", "--constraint=intel"];
    testing.assertEqual(
        render($s),
        "#!/bin/bash\n" +
            "#SBATCH --job-name=sim-1.2_a+b\n" +
            "#SBATCH --partition=gpu,short\n" +
            "#SBATCH --account=proj_42\n" +
            "#SBATCH --time=1-02:30:00\n" +
            "#SBATCH --mem=64G\n" +
            "#SBATCH --gres=gpu:a100:2\n" +
            "#SBATCH --output=out-%x-%j.txt\n" +
            "#SBATCH --error=logs/err-%j.txt\n" +
            "#SBATCH --chdir=/scratch/ada/run\n" +
            "#SBATCH --nodes=2\n" +
            "#SBATCH --ntasks=16\n" +
            "#SBATCH --cpus-per-task=4\n" +
            "#SBATCH --qos=normal\n" +
            "#SBATCH --exclusive\n" +
            "#SBATCH --constraint=intel\n" +
            "export OMP_NUM_THREADS='4'\n" +
            "export LABEL='a b'\n" +
            "srun ./sim in.dat\n");
}

func testRenderAcceptsSlurmValueForms() {
    for (def t in ["30", "30:00", "1:30:00", "2-12", "2-12:30", "2-12:30:15", "UNLIMITED"]) {
        render(specWith("time", $t));
    }
    for (def g in ["gpu", "gpu:2", "gpu:a100:2", "gpu:2,shard:1"]) {
        render(specWith("gres", $g));
    }
    for (def m in ["4000", "4G", "512M", "1T"]) {
        render(specWith("memory", $m));
    }
}

func testRenderedEnvironmentReachesTheScript() {
    def tricky as list of string init ["it's", "$HOME", "a  b", "`id`", "\\n", "x;y", "", "'"];
    def s as Spec init Spec{
        script: 'for n in V0 V1 V2 V3 V4 V5 V6 V7; do eval "v=\$$n"; printf "%s|" "$v"; done'
    };
    for (def i in 0..len($tricky)) {
        $s.env["V" + convert.toString($i)] = $tricky[$i];
    }
    def d as string init fs.makeTempDir("", "slurm-test-");
    defer fs.removeAll($d);
    fs.writeString($d + "/job.sh", render($s));
    def r as os.Result init os.run(["sh", $d + "/job.sh"]);
    testing.assertEqual($r.stderr, "");
    testing.assertEqual($r.stdout, strings.join($tricky, "|") + "|");
}

func testRenderRefusesLineBreaksInEveryValue() {
    for (def field in [
        "name",
        "shell",
        "partition",
        "account",
        "time",
        "memory",
        "gres",
        "output",
        "error",
        "chdir",
        "option",
        "env"
    ]) {
        assertRefused($field, "a\nb");
        assertRefused($field, "a\rb");
    }
    assertRefused("option", "--qos=normal\n#SBATCH --partition=x");
}

func testRenderRefusesWhatAnSbatchLineCannotCarry() {
    for (def field in ["name", "partition", "account", "output", "error", "gres"]) {
        for (def v in ["a b", "a#b", "a'b", "a\"b", "a\tb", "a\\b", "$x"]) {
            assertRefused($field, $v);
        }
    }
    for (def v in ["1:2:3:4", "1-", "-1", "1h", "forever", " 10"]) {
        assertRefused("time", $v);
    }
    for (def v in ["4 GB", "4GB", "-1", "G"]) {
        assertRefused("memory", $v);
    }
    for (def v in ["relative/dir", "/a b", "/a;b", "~/x"]) {
        assertRefused("chdir", $v);
    }
    assertRefused("shell", "bash");
}

func testRenderRefusesOptionsItManagesOrDoesNotSupport() {
    for (def v in [
        "--partition=x",
        "--job-name=y",
        "--time=10",
        "--mem=1G",
        "--wrap=hostname",
        "--wait",
        "--parsable",
        "--array=1-10",
        "--dependency=afterok:1",
        "--test-only",
        "--chdir=/tmp",
        "-N 2",
        "-p",
        "--qos=a b",
        "--Qos=x",
        "qos=x"
    ]) {
        assertRefused("option", $v);
    }
}

func testRenderRefusesUnusableScripts() {
    for (def v in [
        "",
        "  \n",
        "#!/bin/bash\nsrun x\n",
        "#SBATCH --partition=x\nsrun x\n",
        "srun x\n#SBATCH --time=5\n",
        "srun x\n  #SBATCH --time=5\n",
        "srun x\r\n",
        "srun x\0\n"
    ]) {
        assertRefused("script", $v);
    }
}

func testRenderRefusesBadEnvironmentNames() {
    for (def name in ["", "1A", "A-B", "A B", "A=B"]) {
        def s as Spec init Spec{script: "true\n"};
        $s.env = {$name: "x"};
        try {
            render($s);
            missed("env took the name " + $name);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
}

func testRenderRefusesNegativeCounts() {
    def s as Spec init Spec{script: "true\n"};
    $s.nodes = -1;
    try {
        render($s);
        missed("a negative node count");
    } catch (e) {
        assertSlurm($e, "input");
    }
    $s.nodes = 0;
    $s.cpusPerTask = -2;
    try {
        render($s);
        missed("a negative CPU count");
    } catch (e) {
        assertSlurm($e, "input");
    }
}

func testRenderRefusesAScriptOverTheCap() {
    render(Spec{script: strings.replicate("x", MAX_SCRIPT - 20) + "\n"});
    try {
        render(Spec{script: strings.replicate("x", MAX_SCRIPT) + "\n"});
        missed("a script over MAX_SCRIPT");
    } catch (e) {
        assertSlurm($e, "input");
    }
}

# --- submit and cancel -------------------------------------------------------

func testSubmitSendsTheScriptOnStdin() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "12345\n", "", 0);
    def s as Spec init Spec{script: "srun hostname\n"};
    $s.partition = "short";
    def j as Job init submit(fakeLocal("json", "yes"), $s);
    testing.assertEqual($j.id, 12345);
    testing.assertEqual($j.cluster, "");
    testing.assertEqual(calls($d), [["sbatch", "--parsable", "--ignore-pbs"]]);
    testing.assertEqual(fs.readString($d + "/sbatch.1.stdin"), render($s));
}

func testSubmitReadsTheClusterForm() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "8;jtest\n", "", 0);
    def j as Job init submit(fakeLocal("json", "yes"), Spec{script: "true\n"});
    testing.assertEqual($j.id, 8);
    testing.assertEqual($j.cluster, "jtest");
}

func testSubmittedRefusesAnythingButAnId() {
    for (def out in [
        "",
        "Submitted batch job 5\n",
        "5\n6\n",
        "0\n",
        "-3\n",
        "5;\n",
        "5;a b\n",
        "99999999999999999999999\n",
        "5 extra\n"
    ]) {
        try {
            submitted($out);
            missed("sbatch printed " + $out);
        } catch (e) {
            assertSlurm($e, "data");
            testing.assertEqual($e.command, "sbatch");
        }
    }
}

func testSubmitPassesTheRefusalOn() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    def why as string init "sbatch: error: Batch job submission failed: " +
        "Invalid partition name specified\n";
    answer($d, "sbatch", "", $why, 1);
    try {
        submit(fakeLocal("json", "yes"), Spec{script: "true\n"});
        missed("a refused job came back");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "sbatch");
        testing.assertEqual($e.exitCode, 1);
        testing.assertEqual($e.stderr, $why);
        testing.assertTrue(strings.endsWith($e.message, "Invalid partition name specified"));
    }
}

func testSubmitRefusesASpecBeforeRunning() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "1\n", "", 0);
    try {
        submit(fakeLocal("json", "yes"), specWith("partition", "a b"));
        missed("a bad spec was submitted");
    } catch (e) {
        assertSlurm($e, "input");
    }
    testing.assertEqual(len(calls($d)), 0);
}

func testSubmitOverSshSendsTheScriptOnStdin() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "sbatch", "77\n", "", 0);
    def s as Spec init Spec{script: "srun hostname\n"};
    $s.env = {"A": "it's"};
    def j as Job init submit(fakeRemote(), $s);
    testing.assertEqual($j.id, 77);
    testing.assertEqual(calls($d), [["sbatch", "--parsable", "--ignore-pbs"]]);
    testing.assertEqual(fs.readString($d + "/sbatch.1.stdin"), render($s));
    testing.assertEqual(len(callsIn($d, "ssh.log")), 1);
}

func testCancelRunsScancel() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer($d, "scancel", "", "", 0);
    cancel(fakeLocal("json", "yes"), job(12));
    cancel(fakeLocal("json", "yes"), Job{id: 13, cluster: "jtest"});
    cancel(fakeRemote(), job(14));
    testing.assertEqual(
        calls($d),
        [["scancel", "12"], ["scancel", "-M", "jtest", "13"], ["scancel", "14"]]);
}

func testCancelPassesFailureOn() {
    def d as string init fakeDir();
    defer fs.removeAll($d);
    answer(
        $d,
        "scancel",
        "",
        "scancel: error: Kill job error on job id 12: Access/permission denied\n",
        1);
    try {
        cancel(fakeLocal("json", "yes"), job(12));
        missed("a failed scancel");
    } catch (e) {
        assertSlurm($e, "exit");
        testing.assertEqual($e.command, "scancel");
    }
}

func testJobsAreChecked() {
    for (def id in [0, -1]) {
        try {
            job($id);
            missed("job took " + convert.toString($id));
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    for (def name in ["a b", "-M", "x;y"]) {
        try {
            cancel(fakeLocal("json", "yes"), Job{id: 5, cluster: $name});
            missed("a cluster named " + $name);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    testing.assertEqual(clusterArgs(job(5)), []);
    testing.assertEqual(clusterArgs(Job{id: 5, cluster: "jtest"}), ["-M", "jtest"]);
}

func testShellQuote() {
    testing.assertEqual(shellQuote("a"), "'a'");
    testing.assertEqual(shellQuote(""), "''");
    testing.assertEqual(shellQuote("it's"), "'it'\\''s'");
}

func testRenderRefusesPrefixesOfManagedOptions() {
    for (def opt in [
        "--arr=1-3",
        "--a=1-3",
        "--depend=afterok:1",
        "--test",
        "--parsa",
        "--wra=hostname",
        "--wai",
        "--job=x",
        "--part=debug",
        "--chd=/tmp",
        "--ignore",
        "--ntask=2",
        "--cpus=2",
        "--n=2"
    ]) {
        def s as Spec init Spec{script: "true\n", options: [$opt]};
        try {
            render($s);
            missed("render took " + $opt);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    def ok as Spec init Spec{
        script: "true\n",
        options: ["--mem-per-cpu=1G", "--export=NONE", "--nodelist=n1", "--qos=low", "--exclusive"]
    };
    testing.assertTrue(strings.contains(render($ok), "#SBATCH --mem-per-cpu=1G\n"));
}

func testRenderRefusesPbsAndBsubDirectives() {
    for (def script in [
        "#PBS -t 1-3\ntrue\n",
        "true\n  #PBS -J 1-3\n",
        "\t#PBS -l walltime=1:00:00\n",
        "#BSUB -J x[1-3]\ntrue\n"
    ]) {
        try {
            render(Spec{script: $script});
            missed("render took " + $script);
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    # a comment that only mentions them stays
    testing.assertTrue(strings.contains(render(Spec{script: "echo '#PBS' # PBS\n"}), "echo"));
}

func testRenderRefusesControlCharactersButTabAndNewline() {
    for (def script in [
        "a\u0001b\n",
        "printf '\u001b[31m'\n",
        "a\u007fb\n",
        "a\u0085b\n",
        "a\rb\n",
        "a\0b\n",
        "a\u000bb\n"
    ]) {
        try {
            render(Spec{script: $script});
            missed("render took a control character");
        } catch (e) {
            assertSlurm($e, "input");
        }
    }
    testing.assertTrue(strings.contains(render(Spec{script: "a\tb\n"}), "a\tb\n"));
}
