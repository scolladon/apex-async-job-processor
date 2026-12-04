import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, readFileSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, it } from "node:test";
import { fileURLToPath } from "node:url";

const HARNESS = fileURLToPath(new URL("./harness.mjs", import.meta.url));
const RUN_SH = fileURLToPath(new URL("./run.sh", import.meta.url));
const DEFAULT_CONFIG = fileURLToPath(new URL("./mutation.config.json", import.meta.url));
const USAGE_EXIT = 2;
const REFUSAL = "Original tests failed! Cannot proceed with mutation testing.";

const SOURCE = ["public class Sample {", "  Integer a = 1;", "  Integer b = 2;", "}"].join("\n");

const mutant = (status, line, replacement) => ({
  status,
  mutatorName: "ArithmeticOperatorMutator",
  replacement,
  location: { start: { line } }
});

const REPORT = {
  files: {
    "force-app/main/default/classes/Sample.cls": {
      source: SOURCE,
      mutants: [mutant("Killed", 1, "k"), mutant("Survived", 2, "x"), mutant("NoCoverage", 3, "y")]
    }
  }
};

const htmlOf = (report) => `<html><script id="mutation-report-data" type="application/json">${JSON.stringify(report)}</script></html>`;

const loadHarness = () => import("./harness.mjs");

describe("parseReport", () => {
  it("Given a report page When parsed Then the embedded payload is returned", async () => {
    // Arrange
    const { parseReport } = await loadHarness();
    const sut = parseReport;
    // Act
    const result = sut(htmlOf(REPORT));
    // Assert
    assert.deepEqual(result, REPORT);
  });

  it("Given a page without payload When parsed Then it throws naming the payload", async () => {
    // Arrange
    const { parseReport } = await loadHarness();
    const sut = parseReport;
    // Act
    const act = () => sut("<html></html>");
    // Assert
    assert.throws(act, /mutation-report-data/);
  });
});

describe("survivorLines", () => {
  it("Given killed, survived and uncovered mutants When listed Then only the last two appear in report order", async () => {
    // Arrange
    const { survivorLines } = await loadHarness();
    const sut = survivorLines;
    // Act
    const result = sut(REPORT);
    // Assert
    assert.deepEqual(result, ["Sample.cls:2 [Survived] ArithmeticOperatorMutator: x | Integer a = 1;", "Sample.cls:3 [NoCoverage] ArithmeticOperatorMutator: y | Integer b = 2;"]);
  });
});

describe("scoreOf", () => {
  it("Given a successful plugin result When read Then the score is returned", async () => {
    // Arrange
    const { scoreOf } = await loadHarness();
    const sut = scoreOf;
    // Act
    const result = sut({ status: 0, result: { score: 85.5 } });
    // Assert
    assert.deepEqual(result, { score: 85.5, message: null });
  });

  it("Given a refused plugin result When read Then the score is null and the message is kept", async () => {
    // Arrange
    const { scoreOf } = await loadHarness();
    const sut = scoreOf;
    // Act
    const result = sut({ status: 1, message: REFUSAL });
    // Assert
    assert.deepEqual(result, { score: null, message: REFUSAL });
  });
});

describe("parityMethods", () => {
  const CONF = ["# header", "", "FirstTest.methodOne  # reason one", "FirstTest.methodTwo", "SecondTest.methodThree  # reason three"].join("\n");

  it("Given a conf with comments and two classes When filtered by the listed classes Then only those methods are returned", async () => {
    // Arrange
    const { parityMethods } = await loadHarness();
    const sut = parityMethods;
    // Act
    const result = sut(CONF, ["FirstTest"]);
    // Assert
    assert.deepEqual(result, { FirstTest: ["methodOne", "methodTwo"] });
  });

  it("Given a malformed line When parsed Then it throws naming the line number", async () => {
    // Arrange
    const { parityMethods } = await loadHarness();
    const sut = parityMethods;
    // Act
    const act = () => sut("# ok\nnodothere", ["FirstTest"]);
    // Assert
    assert.throws(act, /line 2/);
  });
});

describe("untest", () => {
  const CLASS = ["@IsTest", "private class T {", "  @IsTest", "  static void first() {}", "  @IsTest", "  static void second() {}", "  static void plain() {}", "}"].join("\n");

  it("Given two annotated methods When one is untested Then only that one loses its annotation", async () => {
    // Arrange
    const { untest } = await loadHarness();
    const sut = untest;
    // Act
    const result = sut(CLASS, ["first"]);
    // Assert
    assert.equal(result.split("\n").filter((l) => l.trim() === "@IsTest").length, 2);
    assert.ok(result.includes("  @IsTest\n  static void second()"));
    assert.ok(!result.includes("  @IsTest\n  static void first()"));
  });

  it("Given an unknown method When untested Then it throws naming the method", async () => {
    // Arrange
    const { untest } = await loadHarness();
    const sut = untest;
    // Act
    const act = () => sut(CLASS, ["ghost"]);
    // Assert
    assert.throws(act, /ghost/);
  });

  it("Given a method without annotation When untested Then it throws naming the method", async () => {
    // Arrange
    const { untest } = await loadHarness();
    const sut = untest;
    // Act
    const act = () => sut(CLASS, ["plain"]);
    // Assert
    assert.throws(act, /plain/);
  });
});

describe("failingMethods", () => {
  it("Given a test run with a failure When listed Then the failing method and its truncated message appear", async () => {
    // Arrange
    const { failingMethods } = await loadHarness();
    const sut = failingMethods;
    const json = {
      result: {
        tests: [
          { MethodName: "good", Outcome: "Pass", Message: null },
          { MethodName: "bad", Outcome: "Fail", Message: "x".repeat(300) }
        ]
      }
    };
    // Act
    const result = sut(json);
    // Assert
    assert.deepEqual(result, [`bad | ${"x".repeat(200)}`]);
  });

  it("Given an sf error instead of a test run When listed Then it throws the sf error name and message", async () => {
    // Arrange
    const { failingMethods } = await loadHarness();
    const sut = failingMethods;
    const json = { status: 1, name: "INVALID_INPUT", message: "This class name's value is invalid: SomeTest." };
    // Act
    const act = () => sut(json);
    // Assert
    assert.throws(act, /^Error: INVALID_INPUT: This class name's value is invalid: SomeTest\.$/);
  });
});

const run = (file, args, env = {}) => spawnSync("bash", [file, ...args], { encoding: "utf8", env: { ...process.env, ...env } });

describe("harness CLI", () => {
  it("Given an unknown command When run Then it exits 2 with usage on stderr", () => {
    // Arrange
    const sut = HARNESS;
    // Act
    const result = spawnSync(process.execPath, [sut, "bogus"], { encoding: "utf8" });
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /Usage/);
  });
});

describe("run.sh", () => {
  it("Given no argument When run Then it exits 2 with usage", () => {
    // Arrange
    const sut = RUN_SH;
    // Act
    const result = run(sut, []);
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /Usage/);
  });

  it("Given --tests without a class When run Then it exits 2", () => {
    // Arrange
    const sut = RUN_SH;
    // Act
    const result = run(sut, ["--tests"]);
    // Assert
    assert.equal(result.status, USAGE_EXIT);
  });

  it("Given a non numeric AER_PORT When run Then it exits 2 naming the knob", () => {
    // Arrange
    const sut = RUN_SH;
    // Act
    const result = run(sut, ["Cls", "ClsTest"], { AER_PORT: "abc" });
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /AER_PORT/);
  });

  it("Given a non numeric MUTATION_LINES When run Then it exits 2 naming the knob", () => {
    // Arrange
    const sut = RUN_SH;
    // Act
    const result = run(sut, ["Cls", "ClsTest"], { MUTATION_LINES: "abc" });
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /MUTATION_LINES/);
  });

  it("Given a reversed MUTATION_LINES range When run Then it exits 2 naming the knob", () => {
    // Arrange
    const sut = RUN_SH;
    // Act
    const result = run(sut, ["Cls", "ClsTest"], { MUTATION_LINES: "9-3" });
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /MUTATION_LINES/);
  });

  it("Given a PATH without aer When run Then it exits 2 naming aer", () => {
    // Arrange
    const sut = RUN_SH;
    const bareNodePath = [path.dirname(process.execPath), "/usr/bin", "/bin"].join(":");
    // Act
    const result = run(sut, ["Cls", "ClsTest"], { PATH: bareNodePath, MOCKERY_DIR: "/nonexistent" });
    // Assert
    assert.equal(result.status, USAGE_EXIT);
    assert.match(result.stderr, /aer/);
  });

  describe("with stubbed tools", () => {
    const STUB_AER = ["#!/bin/bash", 'echo started >>"$STUB_AER_LOG"', 'echo "listening on"', "exec sleep 30"].join("\n");
    const STUB_SF = [
      "#!/bin/bash",
      'echo "$*" >>"$STUB_SF_LOG"',
      'case "$*" in',
      '  *"--help"*) exit 0 ;;',
      '  *"data query"*) echo "$STUB_ORG"; exit 0 ;;',
      '  *"org login"*) exit 0 ;;',
      "esac",
      'while (($#)); do [[ "$1" == "-c" ]] && class="$2"; [[ "$1" == "-r" ]] && report="$2"; shift; done',
      'per_class="STUB_PLUGIN_JSON_$(echo "$class" | tr a-z A-Z)"',
      'STUB_PLUGIN_JSON="${!per_class:-${STUB_PLUGIN_JSON:-}}"',
      'DEFAULT_PLUGIN_JSON=\'{"status":0,"result":{"score":100}}\'',
      'if [[ -n "${STUB_REPORT:-}" ]]; then mkdir -p "$report" && cp "$STUB_REPORT" "$report/index.html"; fi',
      'echo "${STUB_PLUGIN_JSON:-$DEFAULT_PLUGIN_JSON}"'
    ].join("\n");
    const STUB_GIT = ["#!/bin/bash", "for last; do :; done", 'mkdir -p "$last/force-app/src"'].join("\n");

    const SCRATCH_ORG = JSON.stringify({ result: { records: [{ IsSandbox: true, TrialExpirationDate: "2026-12-31" }] } });
    const SANDBOX_ORG = JSON.stringify({ result: { records: [{ IsSandbox: true, TrialExpirationDate: null }] } });

    const stubbedRun = (extraEnv = {}, args = ["Cls", "ClsTest"]) => {
      const root = mkdtempSync(path.join(os.tmpdir(), "harness-test-"));
      const bin = path.join(root, "bin");
      const tmp = path.join(root, "tmp");
      mkdirSync(bin);
      mkdirSync(tmp);
      for (const [name, body] of Object.entries({ aer: STUB_AER, sf: STUB_SF, git: STUB_GIT })) {
        writeFileSync(path.join(bin, name), body);
        chmodSync(path.join(bin, name), 0o755);
      }
      writeFileSync(path.join(root, "report.html"), htmlOf(REPORT));
      const result = run(RUN_SH, args, {
        PATH: `${bin}:${process.env.PATH}`,
        TMPDIR: tmp,
        AER_PORT: "48787",
        MOCKERY_DIR: "",
        OUT_DIR: "",
        STUB_SF_LOG: path.join(root, "sf.log"),
        STUB_AER_LOG: path.join(root, "aer.log"),
        ...extraEnv({ root })
      });
      const leftovers = readdirSync(tmp);
      const readLog = (name) => (existsSync(path.join(root, name)) ? readFileSync(path.join(root, name), "utf8") : "");
      const logs = { sf: readLog("sf.log"), aer: readLog("aer.log") };
      rmSync(root, { recursive: true, force: true });
      return { ...result, leftovers, logs };
    };

    it("Given a complete run When it exits Then no temporary directory remains", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.equal(result.status, 0);
      assert.deepEqual(result.leftovers, []);
    });

    it("Given a report that cannot be parsed When the run ends Then it exits 2 as a setup error", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(() => ({}));
      // Assert
      assert.equal(result.status, USAGE_EXIT);
      assert.doesNotMatch(result.stdout, /REFUSED/);
    });

    it("Given MUTATION_ORG on a scratch org When run Then the plugin targets that org and no aer server starts", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ MUTATION_ORG: "my-scratch", STUB_ORG: SCRATCH_ORG, STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.equal(result.status, 0);
      assert.match(result.logs.sf, /apex mutation test run -o my-scratch -c Cls -t ClsTest/);
      assert.doesNotMatch(result.logs.sf, /login/);
      assert.equal(result.logs.aer, "");
      assert.match(result.stdout, /^SCORE Cls 100$/m);
    });

    it("Given MUTATION_ORG on a non scratch org When run Then it exits 2 before any mutation", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(() => ({ MUTATION_ORG: "my-sandbox", STUB_ORG: SANDBOX_ORG }));
      // Assert
      assert.equal(result.status, USAGE_EXIT);
      assert.match(result.stderr, /not a scratch org/);
      assert.doesNotMatch(result.logs.sf, /mutation test run -o/);
    });

    it("Given the no-mutable-pattern refusal When run Then the score is n/a and it exits 0", () => {
      // Arrange
      const sut = stubbedRun;
      const message = "No mutations could be generated for 'Cls'. 4 eligible line(s) but no mutable patterns found.";
      // Act
      const result = sut(() => ({ STUB_PLUGIN_JSON: JSON.stringify({ status: 1, message }) }));
      // Assert
      assert.equal(result.status, 0);
      assert.match(result.stdout, /^SCORE Cls n\/a$/m);
    });

    it("Given the skip-patterns refusal When run Then the score is n/a and it exits 0", () => {
      // Arrange
      const sut = stubbedRun;
      const message = "No mutations could be generated for 'Cls'. All 3 candidate line(s) were excluded by --skip-patterns.";
      // Act
      const result = sut(() => ({ STUB_PLUGIN_JSON: JSON.stringify({ status: 1, message }) }));
      // Assert
      assert.equal(result.status, 0);
      assert.match(result.stdout, /^SCORE Cls n\/a$/m);
    });

    it("Given no MUTATION_CONFIG When run on aer Then the plugin receives the committed config file", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.equal(result.status, 0);
      assert.ok(result.logs.sf.includes(`--config-file ${DEFAULT_CONFIG}`), result.logs.sf);
    });

    it("Given MUTATION_ORG When run Then the plugin receives the committed config file", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ MUTATION_ORG: "my-scratch", STUB_ORG: SCRATCH_ORG, STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.ok(result.logs.sf.includes(`--config-file ${DEFAULT_CONFIG}`), result.logs.sf);
    });

    it("Given MUTATION_CONFIG When run Then the plugin receives that file instead", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => {
        writeFileSync(path.join(root, "own.json"), "{}");
        return { MUTATION_CONFIG: path.join(root, "own.json"), STUB_REPORT: path.join(root, "report.html") };
      });
      // Assert
      assert.equal(result.status, 0);
      assert.match(result.logs.sf, /--config-file \S+\/own\.json/);
      assert.ok(!result.logs.sf.includes(DEFAULT_CONFIG), result.logs.sf);
    });

    it("Given a MUTATION_CONFIG file that does not exist When run Then it exits 2 naming the knob", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(() => ({ MUTATION_CONFIG: "/nonexistent/mutation.json" }));
      // Assert
      assert.equal(result.status, USAGE_EXIT);
      assert.match(result.stderr, /MUTATION_CONFIG/);
    });

    it("Given MUTATION_GROUPING=1 When run Then the plugin receives --mutation-grouping", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ MUTATION_GROUPING: "1", MUTATION_ORG: "my-scratch", STUB_ORG: SCRATCH_ORG, STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.equal(result.status, 0);
      assert.match(result.logs.sf, /apex mutation test run .*--mutation-grouping/);
    });

    it("Given no MUTATION_GROUPING When run Then the plugin does not receive --mutation-grouping", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(({ root }) => ({ MUTATION_ORG: "my-scratch", STUB_ORG: SCRATCH_ORG, STUB_REPORT: path.join(root, "report.html") }));
      // Assert
      assert.doesNotMatch(result.logs.sf, /--mutation-grouping/);
    });

    it("Given a bad MUTATION_GROUPING When run Then it exits 2 naming the knob", () => {
      // Arrange
      const sut = stubbedRun;
      // Act
      const result = sut(() => ({ MUTATION_GROUPING: "yes" }));
      // Assert
      assert.equal(result.status, USAGE_EXIT);
      assert.match(result.stderr, /MUTATION_GROUPING/);
    });

    describe("with --all", () => {
      const allRun = (targets, extraEnv) =>
        stubbedRun(
          ({ root }) => {
            writeFileSync(path.join(root, "targets.conf"), targets);
            return { MUTATION_TARGETS: path.join(root, "targets.conf"), MUTATION_ORG: "my-scratch", STUB_ORG: SCRATCH_ORG, ...extraEnv({ root }) };
          },
          ["--all"]
        );

      it("Given an unknown plugin error on the first target When --all runs Then it prints FAILED, continues and exits 2", () => {
        // Arrange
        const sut = allRun;
        const unknown = JSON.stringify({ status: 1, message: "An unknown exception occurred." });
        // Act
        const result = sut("First FirstTest\nSecond SecondTest\n", ({ root }) => ({ STUB_PLUGIN_JSON_FIRST: unknown, STUB_REPORT: path.join(root, "report.html") }));
        // Assert
        assert.equal(result.status, USAGE_EXIT);
        assert.match(result.stdout, /^FAILED First: An unknown exception occurred\.$/m);
        assert.match(result.stdout, /^SCORE Second 100$/m);
        assert.doesNotMatch(result.stdout, /^SCORE First/m);
      });

      it("Given a refusal and a failure When --all runs Then the failure wins and the exit is 2", () => {
        // Arrange
        const sut = allRun;
        const refusal = JSON.stringify({ status: 1, message: REFUSAL });
        const unknown = JSON.stringify({ status: 1, message: "boom" });
        // Act
        const result = sut("First FirstTest\nSecond SecondTest\n", () => ({ STUB_PLUGIN_JSON_FIRST: refusal, STUB_PLUGIN_JSON_SECOND: unknown }));
        // Assert
        assert.equal(result.status, USAGE_EXIT);
        assert.match(result.stdout, /^REFUSED First: /m);
        assert.match(result.stdout, /^FAILED Second: boom$/m);
      });

      it("Given MUTATION_TARGETS When --all runs Then only that file's targets are mutated", () => {
        // Arrange
        const sut = allRun;
        // Act
        const result = sut("Only OnlyTest\n", ({ root }) => ({ STUB_REPORT: path.join(root, "report.html") }));
        // Assert
        assert.equal(result.status, 0);
        assert.match(result.stdout, /^SCORE Only 100$/m);
        assert.doesNotMatch(result.logs.sf, /-c ChunkSizeLimit /);
      });

      it("Given a MUTATION_TARGETS file that does not exist When --all runs Then it exits 2 naming the knob", () => {
        // Arrange
        const sut = stubbedRun;
        // Act
        const result = sut(() => ({ MUTATION_TARGETS: "/nonexistent/targets.conf" }), ["--all"]);
        // Assert
        assert.equal(result.status, USAGE_EXIT);
        assert.match(result.stderr, /MUTATION_TARGETS/);
      });
    });
  });
});

describe("mutation.config.json", () => {
  const patterns = () => JSON.parse(readFileSync(DEFAULT_CONFIG, "utf8")).skipPatterns.map((pattern) => new RegExp(pattern));
  const skipped = (line) => patterns().some((pattern) => pattern.test(line));

  it("Given the engine call shapes When matched Then every logging and constant line is skipped", () => {
    // Arrange
    const sut = skipped;
    const lines = [
      "    System.debug(level, message); //NOPMD",
      "      this.logger.error(e.getMessage());",
      "    this.factory.getLogger().error(LEASE_SKIPPED_LOG_PREFIX + jobId);",
      "      this.fallbackLogger.debug(message);",
      "    this.log(message, LoggingLevel.ERROR);",
      "  private static final String PREFIX = 'x';",
      "  public static final Integer MAX = 5;"
    ];
    // Act
    const results = lines.map(sut);
    // Assert
    assert.deepEqual(
      results,
      lines.map(() => true)
    );
  });

  it("Given ordinary logic lines When matched Then none is skipped", () => {
    // Arrange
    const sut = skipped;
    const lines = ["    Integer debugCount = items.size();", "    return this.errorCount > 0;", "    final Integer total = 5;", "  private static Integer counter = 0;"];
    // Act
    const results = lines.map(sut);
    // Assert
    assert.deepEqual(
      results,
      lines.map(() => false)
    );
  });
});
