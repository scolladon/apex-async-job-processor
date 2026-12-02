import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const MAX_CHUNK = 50;
const COLD_START_CHUNK = 1;
const FIRST_LEARNED_HOP = 2;
const CPU_LIMIT_MS = 60000;
// CPU already spent before the first item runs in a hop
const BASE_CPU_MS = 100;
const AVAILABLE_LIMITS_BUFFER_PCT = 97;
const AVAILABLE_CPU_MS = Math.floor(((CPU_LIMIT_MS - BASE_CPU_MS) * AVAILABLE_LIMITS_BUFFER_PCT) / 100);
const INITIAL_SAFETY_PCT = 74;
const SAFETY_STEP_PCT = 5;
const MAX_SAFETY_PCT = 98;
const PERCENT = 100;
const MS_PER_SECOND = 1000;
// Observed wall time of one busy hop at 0 ms per item: enqueue plus start latency
const SIZING_HOP_MS = 1100;
const IDLE_DELAY_MS = 60000;
// Mean delay before an enqueued idle continuation starts
const START_LATENCY_MS = 500;
const POLL_TIMEOUT_FACTOR = 3;
const POLL_TIMEOUT_MARGIN_MS = 60000;
const SECONDS_PER_MINUTE = 60;

const safetyPct = (hop) => Math.min(MAX_SAFETY_PCT, INITIAL_SAFETY_PCT + SAFETY_STEP_PCT * (hop - FIRST_LEARNED_HOP));

const sizeWithSafety = (pct, t) => {
  const perItemMs = Math.max(t, 1);
  const items = Math.floor(((AVAILABLE_CPU_MS - perItemMs) * pct) / (PERCENT * perItemMs));
  return Math.min(MAX_CHUNK, items + 1);
};

export const chunkForHop = (hop, t) => (hop < FIRST_LEARNED_HOP ? COLD_START_CHUNK : sizeWithSafety(safetyPct(hop), t));

export const steadyChunk = (t) => sizeWithSafety(MAX_SAFETY_PCT, t);

export const chunksRun = (items, t, rateBudget) => {
  const rated = rateBudget > 0;
  const chunks = [];
  let left = items;
  let budget = rateBudget;
  let cycles = 1;
  while (left > 0) {
    if (rated && budget === 0) {
      budget = rateBudget;
      cycles += 1;
    }
    const cap = rated ? Math.min(left, budget) : left;
    const chunk = Math.min(chunkForHop(chunks.length + 1, t), cap);
    chunks.push(chunk);
    left -= chunk;
    budget -= chunk;
  }
  return { chunks, cycles };
};

export const sizeItems = (t, minHops, targetSeconds) => {
  let hops = 0;
  let items = 0;
  while (hops < minHops || hops * SIZING_HOP_MS + items * t < targetSeconds * MS_PER_SECOND) {
    hops += 1;
    items += chunkForHop(hops, t);
  }
  return items;
};

export const endSafety = (hops) => Math.min(MAX_SAFETY_PCT, INITIAL_SAFETY_PCT + SAFETY_STEP_PCT * (hops - 1)) / PERCENT;

const predictedMs = (items, t, rateBudget) => {
  const { chunks, cycles } = chunksRun(items, t, rateBudget);
  const idleMs = (cycles - 1) * (SIZING_HOP_MS + IDLE_DELAY_MS + START_LATENCY_MS);
  return chunks.length * SIZING_HOP_MS + items * t + idleMs;
};

export const pollTimeoutSeconds = (items, t, rateBudget) => Math.ceil((POLL_TIMEOUT_FACTOR * predictedMs(items, t, rateBudget) + POLL_TIMEOUT_MARGIN_MS) / MS_PER_SECOND);

const idleCycleSeconds = (hopSeconds) => hopSeconds + (IDLE_DELAY_MS + START_LATENCY_MS) / MS_PER_SECOND;

export const coldPerMinute = (items, t, hopSeconds) => {
  const { chunks } = chunksRun(items, t, 0);
  return (SECONDS_PER_MINUTE * items) / (chunks.length * hopSeconds + (items * t) / MS_PER_SECOND);
};

export const steadyPerMinute = (t, hopSeconds) => {
  const chunk = steadyChunk(t);
  return (SECONDS_PER_MINUTE * chunk) / (hopSeconds + (chunk * t) / MS_PER_SECOND);
};

export const coldRatePerMinute = (items, rateBudget, t, hopSeconds) => {
  const { chunks, cycles } = chunksRun(items, t, rateBudget);
  return (SECONDS_PER_MINUTE * items) / (chunks.length * hopSeconds + (cycles - 1) * idleCycleSeconds(hopSeconds));
};

export const steadyRatePerMinute = (rateBudget, t, hopSeconds) => {
  const chunk = steadyChunk(t);
  const busyHops = Math.ceil(rateBudget / chunk);
  const busySeconds = hopSeconds + (chunk * t) / MS_PER_SECOND;
  return (SECONDS_PER_MINUTE * rateBudget) / (busyHops * busySeconds + idleCycleSeconds(hopSeconds));
};

const RESULT_PREFIX = "RESULT";
const RATED_TAIL_EXECUTORS = 1;

const runSeconds = (input) => (input.end_ms - input.t0_ms) / MS_PER_SECOND;
const perMinute = (items, seconds) => (SECONDS_PER_MINUTE * items) / seconds;

const joinFields = (fields) => [RESULT_PREFIX, ...Object.entries(fields).map(([key, value]) => `${key}=${value}`)].join(" ");

const learnedFields = (input) => ({
  max_chunk: input.max_chunk,
  safety: input.safety.toFixed(2),
  streak: input.streak
});

const formatRated = (input) => {
  const seconds = runSeconds(input);
  return joinFields({
    t: input.t,
    rep: input.rep,
    rate: input.rate,
    items: input.items,
    executors: input.executors_total - RATED_TAIL_EXECUTORS,
    ...learnedFields(input),
    run_s: seconds.toFixed(3),
    per_min: perMinute(input.items, seconds).toFixed(1)
  });
};

const formatUnrated = (input) => {
  const seconds = runSeconds(input);
  // The wake-up executor can predate T0, so the executor count misses it; a cold run without failure counts one success per busy hop
  const hops = input.streak;
  const workSeconds = (input.items * input.t) / MS_PER_SECOND;
  return joinFields({
    t: input.t,
    rep: input.rep,
    items: input.items,
    hops,
    hops_pred: input.hops_pred,
    chunk: (input.items / hops).toFixed(1),
    ...learnedFields(input),
    run_s: seconds.toFixed(3),
    hop_s: (seconds / hops).toFixed(3),
    overhead_s: ((seconds - workSeconds) / hops).toFixed(3),
    per_min: perMinute(input.items, seconds).toFixed(1)
  });
};

export const formatResult = (input) => (input.rate > 0 ? formatRated(input) : formatUnrated(input));

const parseResult = (line) =>
  Object.fromEntries(
    line
      .trim()
      .split(/\s+/)
      .slice(1)
      .map((pair) => pair.split("="))
      .map(([key, value]) => [key, Number(value)])
  );

const SECONDS_PER_DAY = 86400;
const MINUTES_PER_HOUR = 60;
const MINUTES_PER_DAY = 1440;

const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
};

const column = (rows, key) => rows.map((row) => row[key]);
const medianOf = (rows, key) => median(column(rows, key));

const rangeCell = (values, digits) => `${median(values).toFixed(digits)} (${Math.min(...values).toFixed(digits)}-${Math.max(...values).toFixed(digits)})`;

const groupRows = (rows, keyOf) => {
  const groups = new Map();
  for (const row of rows) {
    const key = keyOf(row);
    groups.set(key, [...(groups.get(key) ?? []), row]);
  }
  return [...groups.values()];
};

const byTimeThenRate = (a, b) => a.t - b.t || a.rate - b.rate;

const row = (cells) => `| ${cells.join(" | ")} |`;
const tableOf = (titles, rows) => [row(titles), `|${titles.map(() => "---").join("|")}|`, ...rows].join("\n");

const predictionCell = (h0, compute) => (h0 === undefined ? "" : compute(h0).toFixed(1));

const UNRATED_TITLES = [
  "t (ms)",
  "W",
  "hops (pred)",
  "per min, median (min-max)",
  "X_cold(W, t)",
  "X steady",
  "max chunk (pred)",
  "end safety (pred)",
  "H (s)",
  "h (s)",
  "per hour",
  "per day",
  "executions/day"
];

const unratedRow = (group, h0) => {
  const { t } = group[0];
  const items = medianOf(group, "items");
  const predictedHops = Math.round(medianOf(group, "hops_pred"));
  const perMin = medianOf(group, "per_min");
  const hopSeconds = medianOf(group, "hop_s");
  return row([
    t,
    items,
    `${Math.round(medianOf(group, "hops"))} (${predictedHops})`,
    rangeCell(column(group, "per_min"), 1),
    predictionCell(h0, (seconds) => coldPerMinute(items, t, seconds)),
    predictionCell(h0, (seconds) => steadyPerMinute(t, seconds)),
    `${Math.round(medianOf(group, "max_chunk"))} (${Math.max(...chunksRun(items, t, 0).chunks)})`,
    `${medianOf(group, "safety").toFixed(2)} (${endSafety(predictedHops).toFixed(2)})`,
    hopSeconds.toFixed(2),
    medianOf(group, "overhead_s").toFixed(2),
    Math.round(MINUTES_PER_HOUR * perMin),
    Math.round(MINUTES_PER_DAY * perMin),
    Math.round(SECONDS_PER_DAY / hopSeconds)
  ]);
};

const RATED_TITLES = ["t (ms)", "N", "W", "executors", "per min, median (min-max)", "X_rate,cold", "X_N", "per hour", "per day"];

const ratedRow = (group, h0) => {
  const { t, rate } = group[0];
  const items = medianOf(group, "items");
  const perMin = medianOf(group, "per_min");
  return row([
    t,
    rate,
    items,
    Math.round(medianOf(group, "executors")),
    rangeCell(column(group, "per_min"), 1),
    predictionCell(h0, (seconds) => coldRatePerMinute(items, rate, t, seconds)),
    predictionCell(h0, (seconds) => steadyRatePerMinute(rate, t, seconds)),
    Math.round(MINUTES_PER_HOUR * perMin),
    Math.round(MINUTES_PER_DAY * perMin)
  ]);
};

const baselineOverhead = (unrated) => {
  const baseline = unrated.filter((result) => result.t === 0);
  return baseline.length === 0 ? undefined : medianOf(baseline, "overhead_s");
};

const block = (titles, groups, toRow, h0) =>
  groups.length === 0
    ? []
    : [
        tableOf(
          titles,
          groups.map((group) => toRow(group, h0))
        )
      ];

const parseResults = (lines) =>
  lines
    .filter((line) => line.startsWith(`${RESULT_PREFIX} `))
    .map(parseResult)
    .map((result) => ({ rate: 0, ...result }))
    .sort(byTimeThenRate);

const headerOf = ({ date, apiVersion, engine }, results) => {
  const reps = Math.max(...column(results, "rep"));
  return `Measured on a scratch org, ${date} UTC \u00b7 API ${apiVersion} \u00b7 engine ${engine} \u00b7 ${reps} repetitions per point, median (min-max)`;
};

export const summarize = (lines, context) => {
  const results = parseResults(lines);
  if (results.length === 0) {
    return "";
  }
  const unrated = results.filter((result) => result.rate === 0);
  const rated = results.filter((result) => result.rate > 0);
  const overhead = context.h0 ?? baselineOverhead(unrated);
  return [
    headerOf(context, results),
    ...block(
      UNRATED_TITLES,
      groupRows(unrated, (result) => result.t),
      unratedRow,
      overhead
    ),
    ...block(
      RATED_TITLES,
      groupRows(rated, (result) => `${result.t}/${result.rate}`),
      ratedRow,
      overhead
    )
  ].join("\n\n");
};

const USAGE = [
  "usage: cold-model.mjs size <t> <minHops> <targetSeconds>",
  "       cold-model.mjs predict <W> <t> <ratePerMinute>",
  "       cold-model.mjs result key=value ...",
  "       cold-model.mjs summary <date> <apiVersion> <engine> [h0]  (RESULT lines on stdin)"
].join("\n");
const USAGE_EXIT_CODE = 2;
const STDIN_FD = 0;
const RESULT_KEYS = ["t", "rep", "items", "hops_pred", "executors_total", "end_ms", "t0_ms", "max_chunk", "safety", "streak"];

class UsageError extends Error {}

const numbers = (args) => {
  const values = args.map(Number);
  if (args.some((arg, index) => arg.trim() === "" || Number.isNaN(values[index]))) {
    throw new UsageError("non-numeric argument");
  }
  return values;
};

const exactly = (args, count) => {
  if (args.length !== count) {
    throw new UsageError("wrong argument count");
  }
  return numbers(args);
};

const resultInput = (args) => {
  const input = Object.fromEntries(args.map((arg) => arg.split("=")).map(([key, value]) => [key, ...numbers([value ?? ""])]));
  if (RESULT_KEYS.some((key) => input[key] === undefined)) {
    throw new UsageError("missing result key");
  }
  return { rate: 0, ...input };
};

const summaryOutput = (args, readInput) => {
  const [date, apiVersion, engine, ...rest] = args;
  if (engine === undefined || rest.length > 1) {
    throw new UsageError("wrong argument count");
  }
  const [h0] = numbers(rest);
  const summary = summarize(readInput().split("\n"), { date, apiVersion, engine, h0 });
  return summary === "" ? "" : `${summary}\n`;
};

const COMMANDS = {
  size: (args) => `${sizeItems(...exactly(args, 3))}\n`,
  predict: (args) => {
    const [items, t, rate] = exactly(args, 3);
    return `${chunksRun(items, t, rate).chunks.length} ${pollTimeoutSeconds(items, t, rate)}\n`;
  },
  result: (args) => `${formatResult(resultInput(args))}\n`,
  summary: summaryOutput
};

const runCommand = (command, args, readInput) => {
  if (!Object.hasOwn(COMMANDS, command)) {
    throw new UsageError("unknown command");
  }
  return COMMANDS[command](args, readInput);
};

const main = (argv) => {
  try {
    process.stdout.write(runCommand(argv[0], argv.slice(1), () => readFileSync(STDIN_FD, "utf8")));
  } catch (error) {
    if (!(error instanceof UsageError)) {
      throw error;
    }
    process.stderr.write(`${USAGE}\n`);
    process.exitCode = USAGE_EXIT_CODE;
  }
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2));
}
