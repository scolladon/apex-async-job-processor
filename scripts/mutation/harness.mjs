import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const USAGE_EXIT = 2;
const PAYLOAD_PATTERN = /<script id="mutation-report-data" type="application\/json">([\s\S]*?)<\/script>/;
const SURVIVING_STATUSES = new Set(["Survived", "NoCoverage"]);
const REPLACEMENT_MAX = 90;
const SOURCE_MAX = 110;
const MESSAGE_MAX = 200;
const IS_TEST = "@IsTest";
const USAGE = `Usage: harness.mjs survivors <report.html> | score <plugin.json> | parity <conf> <TestA,TestB>
       | untest <file.cls> <method>... | failing <test-run.json>`;

export const parseReport = (html) => {
  const match = html.match(PAYLOAD_PATTERN);
  if (!match) {
    throw new Error("mutation-report-data payload not found in the report");
  }
  return JSON.parse(match[1]);
};

const survivorLine = (file, lines, mutant) => {
  const line = mutant.location.start.line;
  const replacement = (mutant.replacement ?? mutant.description ?? "").slice(0, REPLACEMENT_MAX);
  const source = lines[line - 1].trim().slice(0, SOURCE_MAX);
  return `${file.split("/").pop()}:${line} [${mutant.status}] ${mutant.mutatorName}: ${replacement} | ${source}`;
};

export const survivorLines = (report) =>
  Object.entries(report.files).flatMap(([file, content]) => {
    const lines = content.source.split("\n");
    return content.mutants.filter((m) => SURVIVING_STATUSES.has(m.status)).map((m) => survivorLine(file, lines, m));
  });

export const scoreOf = (json) => {
  const score = json?.result?.score;
  if (typeof score === "number") {
    return { score, message: null };
  }
  return { score: null, message: json?.message ?? "no score in the plugin output" };
};

const parityEntry = (line, number) => {
  const [spec] = line.split("#");
  const match = spec.trim().match(/^(\w+)\.(\w+)$/);
  if (!match) {
    throw new Error(`parity-gaps line ${number} is malformed: ${line}`);
  }
  return { testClass: match[1], method: match[2] };
};

export const parityMethods = (confText, testClasses) => {
  const result = {};
  confText.split("\n").forEach((line, index) => {
    if (line.split("#")[0].trim() === "") {
      return;
    }
    const { testClass, method } = parityEntry(line, index + 1);
    if (testClasses.includes(testClass)) {
      result[testClass] = [...(result[testClass] ?? []), method];
    }
  });
  return result;
};

const untestOne = (lines, method) => {
  const index = lines.findIndex((l) => l.includes(`static void ${method}(`));
  if (index < 1 || lines[index - 1].trim() !== IS_TEST) {
    throw new Error(`${method} is missing or not annotated with ${IS_TEST}`);
  }
  return lines.filter((_, i) => i !== index - 1);
};

export const untest = (source, methods) => methods.reduce(untestOne, source.split("\n")).join("\n");

const testsOf = (json) => {
  const tests = json.result?.tests;
  if (!tests) {
    throw new Error(`${json.name}: ${json.message}`);
  }
  return tests;
};

export const failingMethods = (json) =>
  testsOf(json)
    .filter((t) => t.Outcome !== "Pass")
    .map((t) => `${t.MethodName} | ${(t.Message ?? "").slice(0, MESSAGE_MAX)}`);

const readJson = (file) => JSON.parse(readFileSync(file, "utf8"));

const parityCommand = ([conf, tests]) => {
  const byClass = parityMethods(readFileSync(conf, "utf8"), tests.split(","));
  return Object.entries(byClass).flatMap(([testClass, methods]) => methods.map((m) => `${testClass} ${m}`));
};

const scoreCommand = ([file]) => {
  const { score, message } = scoreOf(readJson(file));
  if (score === null) {
    throw new Error(message);
  }
  return [String(score)];
};

const untestCommand = ([file, ...methods]) => {
  writeFileSync(file, untest(readFileSync(file, "utf8"), methods));
  return [];
};

const COMMANDS = {
  survivors: ([file]) => survivorLines(parseReport(readFileSync(file, "utf8"))),
  score: scoreCommand,
  parity: parityCommand,
  untest: untestCommand,
  failing: ([file]) => failingMethods(readJson(file))
};

const main = (argv) => {
  const [command, ...args] = argv;
  if (!Object.hasOwn(COMMANDS, command) || args.length === 0) {
    console.error(USAGE);
    return USAGE_EXIT;
  }
  try {
    COMMANDS[command](args).forEach((line) => console.log(line));
    return 0;
  } catch (error) {
    console.error(error.message);
    return 1;
  }
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  process.exitCode = main(process.argv.slice(2));
}
