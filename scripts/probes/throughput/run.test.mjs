import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { after, before, describe, it } from "node:test";
import { fileURLToPath } from "node:url";

const RUN_SH = fileURLToPath(new URL("./run.sh", import.meta.url));
const STUB = fileURLToPath(new URL("./sf-stub.mjs", import.meta.url));
const SIGINT_EXIT = 130;
const LOG_WAIT_MS = 20000;
const LOG_POLL_MS = 50;

let shimDir;
let logCounter = 0;

const freshLog = () => path.join(shimDir, `stub-${logCounter++}.log`);

const readLog = (file) => (fs.existsSync(file) ? fs.readFileSync(file, "utf8").split("\n").filter(Boolean) : []);

const probeEnv = (log, env) => ({
  ...process.env,
  PATH: shimDir + ":" + process.env.PATH,
  STUB_LOG: log,
  POLL_SECONDS: "1",
  EXIT_WAIT_SECONDS: "1",
  ITEMS: "10",
  BURN_MS_LIST: "0",
  REPEATS: "1",
  ...env
});

const runProbe = ({ args, env = {} }) => {
  const log = freshLog();
  const result = spawnSync("bash", [RUN_SH, ...args], {
    encoding: "utf8",
    timeout: 60000,
    env: probeEnv(log, env)
  });
  return {
    status: result.status,
    stdout: result.stdout,
    stderr: result.stderr,
    log: readLog(log)
  };
};

const startProbe = ({ args, env = {} }) => {
  const log = freshLog();
  const child = spawn("bash", [RUN_SH, ...args], {
    env: probeEnv(log, env),
    stdio: ["ignore", "pipe", "pipe"]
  });
  return { child, log };
};

const waitForLog = async (log, needle) => {
  const deadline = Date.now() + LOG_WAIT_MS;
  while (Date.now() < deadline) {
    if (readLog(log).some((line) => line.includes(needle))) {
      return true;
    }
    await new Promise((resolve) => setTimeout(resolve, LOG_POLL_MS));
  }
  return false;
};

const keysOf = (log) => log.filter((line) => line.startsWith("apex run KEYS=")).flatMap((line) => line.slice("apex run KEYS=".length).split(","));

const callsOf = (log, prefix) => log.filter((line) => line.startsWith(prefix));

const TRAP_SEQUENCE = ["DISABLED", "REQUESTS_DELETED", "BUSY", "ABORTED", "DESCRIPTION_DELETED", "RESTORED"];

const assertTrapRan = (log) => {
  const keys = keysOf(log);
  const trapKeys = keys.slice(keys.indexOf("DISABLED"));
  assert.deepEqual(trapKeys, TRAP_SEQUENCE);
  const apexRuns = log.filter((line) => line.startsWith("apex run"));
  const lastApex = log.lastIndexOf(apexRuns[apexRuns.length - 1]);
  const deleteSource = log.findIndex((line) => line.startsWith("project delete source"));
  assert.ok(deleteSource > lastApex, "class deleted after the last apex step");
};

describe("run.sh", () => {
  before(() => {
    shimDir = fs.mkdtempSync(path.join(os.tmpdir(), "tp-"));
    const shim = path.join(shimDir, "sf");
    fs.writeFileSync(shim, `#!/usr/bin/env bash\nexec node "${STUB}" "$@"\n`, { mode: 0o755 });
    assert.ok(fs.existsSync(shim), "the sf shim must exist");
  });

  after(() => {
    fs.rmSync(shimDir, { recursive: true, force: true });
  });

  describe("entry", () => {
    it("Given no argument When run.sh starts Then it exits 2 with the usage and calls no sf", () => {
      const sut = runProbe;

      const result = sut({ args: [] });

      assert.equal(result.status, 2);
      assert.match(result.stderr, /Usage:/);
      assert.deepEqual(result.log, []);
    });

    it("Given POLL_SECONDS=x When run.sh starts Then it exits 2 and calls no sf", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { POLL_SECONDS: "x" } });

      assert.equal(result.status, 2);
      assert.match(result.stderr, /Usage:/);
      assert.deepEqual(result.log, []);
    });

    it("Given EXIT_WAIT_SECONDS=0 When run.sh starts Then it exits 2 and calls no sf", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { EXIT_WAIT_SECONDS: "0" } });

      assert.equal(result.status, 2);
      assert.deepEqual(result.log, []);
    });

    it("Given a production org When run.sh starts Then it refuses the org and deploys nothing", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_ORG: "production" } });

      assert.equal(result.status, 2);
      assert.match(result.stderr, /Refusing to run/);
      assert.ok(result.log.some((line) => line.includes("FROM Organization")));
      assert.equal(callsOf(result.log, "project deploy start").length, 0);
    });
  });

  describe("deploy", () => {
    it("Given --check When run.sh runs Then it exits 0 after one dry-run deploy and nothing else", () => {
      const sut = runProbe;

      const result = sut({ args: ["--check", "org"] });

      assert.equal(result.status, 0);
      const deploys = callsOf(result.log, "project deploy start");
      assert.equal(deploys.length, 1);
      assert.match(deploys[0], /--dry-run/);
      assert.match(deploys[0], /files=ThroughputProbeProcessor\.cls,ThroughputProbeProcessor\.cls-meta\.xml/);
      assert.equal(callsOf(result.log, "apex run").length, 0);
      assert.equal(callsOf(result.log, "org assign permset").length, 0);
    });

    it("Given the deploy fails When run.sh runs Then it exits 2 and runs no apex", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_FAIL_ON: "deploy" } });

      assert.equal(result.status, 2);
      assert.equal(callsOf(result.log, "apex run").length, 0);
    });

    it("Given the permission set is missing When run.sh runs Then it assigns it", () => {
      const sut = runProbe;

      const result = sut({
        args: ["org"],
        env: { STUB_PERMSET_ASSIGNED: "0" }
      });

      assert.equal(callsOf(result.log, "org assign permset").length, 1);
    });

    it("Given the assignment fails When run.sh runs Then it exits 2", () => {
      const sut = runProbe;

      const result = sut({
        args: ["org"],
        env: { STUB_PERMSET_ASSIGNED: "0", STUB_FAIL_ON: "permset" }
      });

      assert.equal(result.status, 2);
      assert.match(result.stderr, /Cannot assign/);
    });
  });

  describe("point setup", () => {
    it("Given the setup transaction fails When a point runs Then run.sh exits 2", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_FAIL_ON: "COLD" } });

      assert.equal(result.status, 2);
    });

    it("Given a non-numeric T0 When a point runs Then run.sh exits 2", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_T0: "abc" } });

      assert.equal(result.status, 2);
    });

    it("Given a warm description When a point runs Then it is INCONCLUSIVE, exits 3 and never polls", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_COLD: "50 5 0.98" } });

      assert.equal(result.status, 3);
      assert.match(result.stdout, /POINT t=0 rep=1 INCONCLUSIVE not cold: 50 5 0.98/);
      assert.ok(!keysOf(result.log).includes("PROBE_ROWS"));
    });
  });

  describe("point measurement", () => {
    const resultLines = (stdout) => stdout.split("\n").filter((line) => line.startsWith("RESULT "));

    it("Given a drained point When it is measured Then stdout holds the RESULT line and run.sh exits 0", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"] });

      assert.equal(result.status, 0);
      assert.deepEqual(resultLines(result.stdout), ["RESULT t=0 rep=1 items=10 hops=2 hops_pred=2 chunk=5.0 max_chunk=9 safety=0.79 streak=2 run_s=3.000 hop_s=1.500 overhead_s=1.500 per_min=200.0"]);
      assert.match(result.stdout, /POINT t=0 rep=1 GREEN/);
    });

    it("Given two points and two repetitions When they are measured Then the RESULT lines interleave the points", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { BURN_MS_LIST: "0 10", REPEATS: "2" } });

      const order = resultLines(result.stdout).map((line) => line.split(" ").slice(1, 3).join(" "));
      assert.deepEqual(order, ["t=0 rep=1", "t=10 rep=1", "t=0 rep=2", "t=10 rep=2"]);
    });

    it("Given a 2000 ms point and no ITEMS When it is measured Then the point is sized on the cold trajectory", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { BURN_MS_LIST: "2000", ITEMS: "" } });

      assert.match(resultLines(result.stdout)[0], /^RESULT t=2000 rep=1 items=45 hops=\d+ hops_pred=3 /);
    });

    it("Given a request left FAILURE When it is measured Then the point is RED, cleaned, unmeasured and exits 1", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_PROBE_ROWS: "1", STUB_NOT_READY: "1" } });

      assert.equal(result.status, 1);
      assert.match(result.stdout, /POINT t=0 rep=1 RED 1 request\(s\) not READY/);
      assert.deepEqual(resultLines(result.stdout), []);
      const keys = keysOf(result.log);
      assert.deepEqual(keys.slice(keys.indexOf("NOT_READY") + 1, keys.indexOf("DISABLED")), ["REQUESTS_DELETED", "BUSY", "ABORTED"]);
    });

    it("Given the end read fails When it is measured Then run.sh exits 2", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_FAIL_ON: "END" } });

      assert.equal(result.status, 2);
    });

    it("Given a chain with no busy hop When it is measured Then the point is INCONCLUSIVE and exits 3", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_EXECUTORS: "2" } });

      assert.equal(result.status, 3);
      assert.match(result.stdout, /POINT t=0 rep=1 INCONCLUSIVE unexpected chain tail/);
      assert.deepEqual(resultLines(result.stdout), []);
    });

    it("Given an end not after T0 When it is measured Then the point is INCONCLUSIVE and exits 3", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_END: "1764500000000" } });

      assert.equal(result.status, 3);
      assert.match(result.stdout, /POINT t=0 rep=1 INCONCLUSIVE end before T0/);
    });

    it("Given a rated chain of two executors When it is measured Then the point is measured", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { RATE_PER_MINUTE: "100", STUB_EXECUTORS: "2" } });

      assert.equal(result.status, 0);
      assert.equal(resultLines(result.stdout).length, 1);
    });
  });

  describe("summary", () => {
    it("Given one measured point When the run ends Then stdout holds the header and the row", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"] });

      assert.match(result.stdout, /API 66\.0 .* engine [0-9a-f]{7,} /);
      assert.ok(result.stdout.includes("| 0 | 10 | 2 (2) | 200.0 (200.0-200.0) | 200.0 | 2000.0 | 9 (9) | 0.79 (0.79) | 1.50 | 1.50 | 12000 | 288000 | 57600 |"));
    });

    it("Given a rated run When it ends Then stdout holds the rated row", () => {
      const sut = runProbe;

      const result = sut({
        args: ["org"],
        env: {
          RATE_PER_MINUTE: "100",
          ITEMS: "300",
          H0_SECONDS: "1.07",
          STUB_EXECUTORS: "10",
          STUB_END: "1764500130000",
          STUB_MAX_CHUNK: "50",
          STUB_SAFETY: "0.98",
          STUB_STREAK: "7"
        }
      });

      assert.ok(result.stdout.includes("| 0 | 100 | 300 | 9 | 138.5 (138.5-138.5) | 137.8 | 94.2 | 8310 | 199440 |"));
    });

    it("Given an invalid knob When run.sh starts Then it exits 2 and calls no sf", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { BURN_MS_LIST: "0 x" } });

      assert.equal(result.status, 2);
      assert.deepEqual(result.log, []);
    });
  });

  describe("start and trap", () => {
    it("Given a leftover request When run.sh starts Then it exits 3 and the trap cleans in order", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_REQUESTS: "3" } });

      assert.equal(result.status, 3);
      assert.match(result.stderr, /delete every JobRequest__c row first, or use a fresh org/);
      const keys = keysOf(result.log);
      assert.deepEqual(keys.slice(0, 3), ["ORIGINAL", "START", "WATCHERS"]);
      assertTrapRan(result.log);
    });

    it("Given a scheduled Watcher When run.sh starts Then it exits 3 naming the Watcher", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_WATCHERS: "1" } });

      assert.equal(result.status, 3);
      assert.match(result.stderr, /a Watcher is scheduled/);
    });

    it("Given a live executor When run.sh starts Then it exits 3 naming the executor", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_LIVE: "2" } });

      assert.equal(result.status, 3);
      assert.match(result.stderr, /an executor is alive/);
    });

    it("Given a held lease When run.sh starts Then it exits 3 naming the lease", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_LEASE: "true" } });

      assert.equal(result.status, 3);
      assert.match(result.stderr, /the lease is held/);
    });

    it("Given enabling the engine fails When run.sh starts Then it exits 2 with no engine cleanup and the class deleted", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"], env: { STUB_FAIL_ON: "ORIGINAL" } });

      assert.equal(result.status, 2);
      assert.ok(!keysOf(result.log).includes("DISABLED"));
      assert.equal(callsOf(result.log, "project delete source").length, 1);
    });

    it("Given a clean org When run.sh runs Then it exits 0 and the trap restores the switch", () => {
      const sut = runProbe;

      const result = sut({ args: ["org"] });

      assert.equal(result.status, 0);
      assertTrapRan(result.log);
    });

    it("Given a cleanup step fails When run.sh exits Then it prints a Cleanup line and goes on", () => {
      const sut = runProbe;

      const result = sut({
        args: ["org"],
        env: { STUB_FAIL_ON: "REQUESTS_DELETED" }
      });

      assert.match(result.stderr, /Cleanup: .*delete the throwaway org/);
      assert.ok(keysOf(result.log).includes("RESTORED"));
      assert.equal(callsOf(result.log, "project delete source").length, 1);
    });

    it("Given a run interrupted while the preconditions are read When SIGINT reaches run.sh Then it exits 130 and the trap runs", async () => {
      const { child, log } = startProbe({
        args: ["org"],
        env: { STUB_SLEEP_ON: "WATCHERS", STUB_SLEEP_SECONDS: "5" }
      });
      const closed = new Promise((resolve) => child.on("close", resolve));
      const seen = await waitForLog(log, "WATCHERS");
      if (!seen) {
        child.kill("SIGKILL");
      }
      assert.ok(seen, "the stub never reached the preconditions");

      child.kill("SIGINT");
      const status = await closed;

      assert.equal(status, SIGINT_EXIT);
      assertTrapRan(readLog(log));
    });
  });
});
