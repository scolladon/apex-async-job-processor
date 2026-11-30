#!/usr/bin/env node
// Offline stand-in for the sf CLI: reads env only, never reaches a network or an org.
import fs from "node:fs";
import path from "node:path";

const DEFAULT_SLEEP_SECONDS = 3;
const MS_PER_SECOND = 1000;
const KEY_PATTERN = /'THROUGHPUT_PROBE ([A-Z0-9_]+) /g;
const CLASSES_DIR = "force-app/main/default/classes";
const FAKE_USER_ID = "005000000000001AAA";
const DEFAULT_VALUES = {
  ORIGINAL: "true",
  START: "1764500000000",
  WATCHERS: "0",
  LIVE: "0",
  LEASE: "false",
  REQUESTS: "0",
  DISABLED: "done",
  REQUESTS_DELETED: "0",
  BUSY: "0",
  ABORTED: "0",
  DESCRIPTION_DELETED: "0",
  RESTORED: "true",
  COLD: "-1 0 0.74",
  T0: "1764500000000",
  PROBE_ROWS: "0",
  NOT_READY: "0",
  QUEUED: "1",
  END: "1764500003000",
  MAX_CHUNK: "9",
  SAFETY: "0.79",
  STREAK: "2",
  EXECUTORS: "4"
};

const argv = process.argv.slice(2);
const line = argv.join(" ");
const failOn = (process.env.STUB_FAIL_ON ?? "").split(",").filter(Boolean);

const log = (text) => {
  if (process.env.STUB_LOG) {
    fs.appendFileSync(process.env.STUB_LOG, text + "\n");
  }
};

const json = (result) => {
  console.log(JSON.stringify({ result }));
};

const sleepSeconds = (seconds) => {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, seconds * MS_PER_SECOND);
};

const failsOn = (needle) => failOn.includes(needle);

const exitWhenFailing = (needle) => {
  if (failsOn(needle)) {
    console.error(`sf-stub: ${needle} failed`);
    process.exit(1);
  }
};

const classFiles = () => {
  const dir = path.join(process.cwd(), CLASSES_DIR);
  return fs.existsSync(dir) ? fs.readdirSync(dir).sort() : [];
};

const sourceKeys = (source) => [...source.matchAll(KEY_PATTERN)].map((match) => match[1]);

const valueOf = (key) => {
  const value = process.env[`STUB_${key}`] ?? DEFAULT_VALUES[key];
  if (value === undefined) {
    console.error(`sf-stub: no value for ${key}`);
    process.exit(3);
  }
  return value;
};

const apexRun = () => {
  const file = argv[argv.indexOf("-f") + 1];
  const source = fs.readFileSync(file, "utf8");
  const keys = sourceKeys(source);
  log(`apex run KEYS=${keys.join(",")}`);
  for (const sourceLine of source.split("\n")) {
    console.log(`Execute Anonymous: ${sourceLine}`);
  }
  for (const key of keys) {
    exitWhenFailing(key);
    if (process.env.STUB_SLEEP_ON === key) {
      sleepSeconds(Number(process.env.STUB_SLEEP_SECONDS ?? DEFAULT_SLEEP_SECONDS));
    }
    console.log(`12:00:00.0 (1)|USER_DEBUG|[1]|ERROR|THROUGHPUT_PROBE ${key} ${valueOf(key)}`);
  }
};

const dataQuery = () => {
  if (!line.includes("FROM Organization")) {
    json({
      totalSize: Number(process.env.STUB_PERMSET_ASSIGNED ?? 1),
      records: []
    });
    return;
  }
  const production = process.env.STUB_ORG === "production";
  json({
    records: [
      {
        IsSandbox: !production,
        TrialExpirationDate: production ? null : "2026-12-30"
      }
    ]
  });
};

const deployStart = () => {
  log(`${line} files=${classFiles().join(",")}`);
  exitWhenFailing("deploy");
};

const logged = (action) => () => {
  log(line);
  action();
};

const handlers = [
  ["apex run", apexRun],
  ["data query", logged(dataQuery)],
  ["org display user", logged(() => json({ id: FAKE_USER_ID }))],
  ["org display", logged(() => json({ apiVersion: process.env.STUB_API_VERSION ?? "66.0" }))],
  ["org assign permset", logged(() => exitWhenFailing("permset"))],
  ["project delete source", logged(() => exitWhenFailing("delete"))],
  ["project deploy start", deployStart]
];

const handler = handlers.find(([prefix]) => line.startsWith(prefix));
if (!handler) {
  log(line);
  console.error(`sf-stub: unsupported call: ${line}`);
  process.exit(3);
}
handler[1]();
