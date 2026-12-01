import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  chunkForHop,
  chunksRun,
  coldPerMinute,
  coldRatePerMinute,
  endSafety,
  formatResult,
  pollTimeoutSeconds,
  sizeItems,
  summarize,
  steadyChunk,
  steadyPerMinute,
  steadyRatePerMinute
} from "./cold-model.mjs";

const trajectory = (t, hops) => Array.from({ length: hops }, (_, i) => chunkForHop(i + 1, t));

test("Given 2000 ms per item When the first seven hops are sized Then the chunks are 1, 21, 23, 24, 25, 27, 28", () => {
  // Arrange
  const sut = trajectory;

  // Act
  const result = sut(2000, 7);

  // Assert
  assert.deepEqual(result, [1, 21, 23, 24, 25, 27, 28]);
});

test("Given 1000 ms per item When the first five hops are sized Then the chunks are 1, 43, 46, 48, 50", () => {
  // Arrange
  const sut = trajectory;

  // Act
  const result = sut(1000, 5);

  // Assert
  assert.deepEqual(result, [1, 43, 46, 48, 50]);
});

test("Given 864 ms per item When hop 2 is sized Then it runs 50", () => {
  // Arrange
  const sut = chunkForHop;

  // Act
  const result = sut(2, 864);

  // Assert
  assert.equal(result, 50);
});

test("Given 865 ms per item When hop 2 is sized Then it runs 49", () => {
  // Arrange
  const sut = chunkForHop;

  // Act
  const result = sut(2, 865);

  // Assert
  assert.equal(result, 49);
});

test("Given 0 ms per item When the steady chunk is sized Then it is the cap of 50", () => {
  // Arrange
  const sut = steadyChunk;

  // Act
  const result = sut(0);

  // Assert
  assert.equal(result, 50);
});

const SIZED_POINTS = [
  [0, 2701, 55],
  [10, 1851, 38],
  [50, 851, 18],
  [100, 501, 11],
  [500, 151, 4],
  [1000, 90, 3],
  [2000, 45, 3]
];

for (const [t, items, hops] of SIZED_POINTS) {
  test(`Given ${t} ms per item When the point is sized with 3 hops and 60 s Then it holds ${items} items over ${hops} hops`, () => {
    // Arrange
    const sut = sizeItems;

    // Act
    const result = sut(t, 3, 60);

    // Assert
    assert.equal(result, items);
    assert.equal(chunksRun(result, t, 0).chunks.length, hops);
  });
}

test("Given 10 items at 0 ms When the run is predicted Then it takes 2 hops, the largest chunk is 9 and the end safety 0.79", () => {
  // Arrange
  const sut = chunksRun;

  // Act
  const result = sut(10, 0, 0);

  // Assert
  assert.deepEqual(result.chunks, [1, 9]);
  assert.equal(Math.max(...result.chunks), 9);
  assert.equal(endSafety(result.chunks.length), 0.79);
});

test("Given 300 items at 0 ms and 100 per minute When the chunks are run Then they are 1, 50, 49, 50, 50, 50, 50 over 3 cycles", () => {
  // Arrange
  const sut = chunksRun;

  // Act
  const result = sut(300, 0, 100);

  // Assert
  assert.deepEqual(result, { chunks: [1, 50, 49, 50, 50, 50, 50], cycles: 3 });
});

test("Given a 2701 item run without rate limit When the poll timeout is computed Then it is 242 seconds", () => {
  // Arrange
  const sut = pollTimeoutSeconds;

  // Act
  const result = sut(2701, 0, 0);

  // Assert
  assert.equal(result, 242);
});

test("Given 300 items at 100 per minute When the poll timeout is computed Then it covers the two idle delays: 453 seconds", () => {
  // Arrange
  const sut = pollTimeoutSeconds;

  // Act
  const result = sut(300, 0, 100);

  // Assert
  assert.equal(result, 453);
});

test("Given a hop overhead of 1.07 s When the cold and steady rates are computed for 2701 items Then they are 2753.8 and 2803.7 per minute", () => {
  // Arrange
  const sut = coldPerMinute;

  // Act
  const result = sut(2701, 0, 1.07);

  // Assert
  assert.equal(result.toFixed(1), "2753.8");
  assert.equal(steadyPerMinute(0, 1.07).toFixed(1), "2803.7");
  assert.equal((result / steadyPerMinute(0, 1.07)).toFixed(3), "0.982");
});

test("Given a hop overhead of 1.5 s When the cold and steady rates are computed for 10 items Then they are 200 and 2000 per minute", () => {
  // Arrange
  const sut = coldPerMinute;

  // Act
  const result = sut(10, 0, 1.5);

  // Assert
  assert.equal(result, 200);
  assert.equal(steadyPerMinute(0, 1.5), 2000);
});

test("Given 300 items limited to 100 per minute When the cold rate is computed Then it is 137.8 per minute", () => {
  // Arrange
  const sut = coldRatePerMinute;

  // Act
  const result = sut(300, 100, 0, 1.07);

  // Assert
  assert.equal(result.toFixed(1), "137.8");
});

test("Given a limit of 100 per minute When the steady rate is computed Then it is 94.2 per minute", () => {
  // Arrange
  const sut = steadyRatePerMinute;

  // Act
  const result = sut(100, 0, 1.07);

  // Assert
  assert.equal(result.toFixed(1), "94.2");
});

const UNRATED_INPUT = {
  t: 0,
  rep: 1,
  rate: 0,
  items: 10,
  hops_pred: 2,
  executors_total: 4,
  t0_ms: 1764500000000,
  end_ms: 1764500003000,
  max_chunk: 9,
  safety: 0.79,
  streak: 2
};

test("Given an unrated run of 10 items over 3 s When the result is formatted Then the line carries the hop columns", () => {
  // Arrange
  const sut = formatResult;

  // Act
  const result = sut(UNRATED_INPUT);

  // Assert
  assert.equal(result, "RESULT t=0 rep=1 items=10 hops=2 hops_pred=2 chunk=5.0 max_chunk=9 safety=0.79 streak=2 run_s=3.000 hop_s=1.500 overhead_s=1.500 per_min=200.0");
});

test("Given an executor count one short of the success streak When an unrated result is formatted Then the hops are the streak", () => {
  // Arrange
  const sut = formatResult;

  // Act
  const result = sut({ ...UNRATED_INPUT, executors_total: UNRATED_INPUT.streak + 1 });

  // Assert
  assert.match(result, / hops=2 /);
});

test("Given a rated run of 300 items over 130 s When the result is formatted Then the line carries executors and no hop columns", () => {
  // Arrange
  const sut = formatResult;

  // Act
  const result = sut({
    ...UNRATED_INPUT,
    rate: 100,
    items: 300,
    executors_total: 10,
    end_ms: UNRATED_INPUT.t0_ms + 130000,
    max_chunk: 50,
    safety: 0.98,
    streak: 7
  });

  // Assert
  assert.equal(result, "RESULT t=0 rep=1 rate=100 items=300 executors=9 max_chunk=50 safety=0.98 streak=7 run_s=130.000 per_min=138.5");
});

const unratedLine = (runMs, overrides = {}) => formatResult({ ...UNRATED_INPUT, end_ms: UNRATED_INPUT.t0_ms + runMs, ...overrides });

const RATED_LINE = formatResult({
  ...UNRATED_INPUT,
  rate: 100,
  items: 300,
  executors_total: 10,
  end_ms: UNRATED_INPUT.t0_ms + 130000,
  max_chunk: 50,
  safety: 0.98,
  streak: 7
});

const CONTEXT = { date: "2026-11-30", apiVersion: "68.0", engine: "13ade1a" };
const HEADER = "Measured on a scratch org, 2026-11-30 UTC \u00b7 API 68.0 \u00b7 engine 13ade1a \u00b7 3 repetitions per point, median (min-max)";
const UNRATED_TABLE = [
  "| t (ms) | W | hops (pred) | per min, median (min-max) | X_cold(W, t) | X steady | max chunk (pred) | end safety (pred) | H (s) | h (s) | per hour | per day | executions/day |",
  "|---|---|---|---|---|---|---|---|---|---|---|---|---|",
  "| 0 | 10 | 2 (2) | 200.0 (187.5-214.3) | 200.0 | 2000.0 | 9 (9) | 0.79 (0.79) | 1.50 | 1.50 | 12000 | 288000 | 57600 |"
];
const RATED_TABLE = [
  "| t (ms) | N | W | executors | per min, median (min-max) | X_rate,cold | X_N | per hour | per day |",
  "|---|---|---|---|---|---|---|---|---|",
  "| 0 | 100 | 300 | 9 | 138.5 (138.5-138.5) | 137.8 | 94.2 | 8310 | 199440 |"
];

const threeRepetitions = () => [unratedLine(3000, { rep: 1 }), unratedLine(3200, { rep: 2 }), unratedLine(2800, { rep: 3 })];

test("Given three unrated repetitions at 0 ms When they are summarized Then the unrated block reports the medians and predictions", () => {
  // Arrange
  const sut = summarize;

  // Act
  const result = sut(threeRepetitions(), CONTEXT);

  // Assert
  assert.equal(result, [HEADER, "", ...UNRATED_TABLE].join("\n"));
});

test("Given a rated repetition and a hop overhead of 1.07 When it is summarized Then the rated block reports the rate predictions", () => {
  // Arrange
  const sut = summarize;

  // Act
  const result = sut([RATED_LINE, "noise"], { ...CONTEXT, h0: 1.07 });

  // Assert
  assert.equal(result, [HEADER.replace("3 repetitions", "1 repetitions"), "", ...RATED_TABLE].join("\n"));
});

test("Given unrated and rated repetitions When they are summarized Then both blocks are separated by one blank line", () => {
  // Arrange
  const sut = summarize;

  // Act
  const result = sut([...threeRepetitions(), RATED_LINE], CONTEXT);

  // Assert
  assert.equal(result.includes(UNRATED_TABLE[2]), true);
  assert.equal(result.split("\n\n").length, 3);
  assert.match(result.split("\n").pop(), /^\| 0 \| 100 \| 300 \| 9 \| 138\.5 \(138\.5-138\.5\) \|/);
});

test("Given unrated repetitions at 10 ms only and no hop overhead When they are summarized Then both prediction cells are empty", () => {
  // Arrange
  const sut = summarize;

  // Act
  const result = sut([unratedLine(3000, { t: 10 })], CONTEXT);

  // Assert
  const cells = result
    .split("\n")
    .pop()
    .split("|")
    .slice(1, -1)
    .map((cell) => cell.trim());
  assert.equal(cells[4], "");
  assert.equal(cells[5], "");
});

test("Given no RESULT line When it is summarized Then the output is empty", () => {
  // Arrange
  const sut = summarize;

  // Act
  const result = sut(["other", ""], CONTEXT);

  // Assert
  assert.equal(result, "");
});

const cli = (args, input = "") =>
  spawnSync(process.execPath, [fileURLToPath(new URL("./cold-model.mjs", import.meta.url)), ...args], {
    encoding: "utf8",
    input
  });

for (const [args, expected] of [
  [["size", "2000", "3", "60"], "45\n"],
  [["predict", "300", "0", "100"], "7 453\n"],
  [["predict", "2701", "0", "0"], "55 242\n"]
]) {
  test(`Given the arguments ${args.join(" ")} When the CLI runs Then it prints ${expected.trim()}`, () => {
    // Arrange
    const sut = cli;

    // Act
    const result = sut(args);

    // Assert
    assert.equal(result.stdout, expected);
    assert.equal(result.status, 0);
  });
}

test("Given key=value pairs When the CLI result command runs Then it prints the RESULT line", () => {
  // Arrange
  const sut = cli;
  const pairs = Object.entries(UNRATED_INPUT).map(([key, value]) => `${key}=${value}`);

  // Act
  const result = sut(["result", ...pairs]);

  // Assert
  assert.equal(result.stdout, `${unratedLine(3000)}\n`);
});

test("Given RESULT lines on stdin When the CLI summary command runs Then it prints the summary", () => {
  // Arrange
  const sut = cli;

  // Act
  const result = sut(["summary", "2026-11-30", "68.0", "13ade1a"], threeRepetitions().join("\n"));

  // Assert
  assert.equal(result.stdout, `${[HEADER, "", ...UNRATED_TABLE].join("\n")}\n`);
});

for (const args of [["bogus"], [], ["size", "x", "3", "60"], ["summary", "d", "a"]]) {
  test(`Given the arguments "${args.join(" ")}" When the CLI runs Then it prints the usage and exits 2`, () => {
    // Arrange
    const sut = cli;

    // Act
    const result = sut(args);

    // Assert
    assert.equal(result.status, 2);
    assert.match(result.stderr, /^usage:/);
  });
}
