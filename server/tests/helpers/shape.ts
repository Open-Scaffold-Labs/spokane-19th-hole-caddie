import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

export const FIXTURES = resolve(import.meta.dirname, "../fixtures");

export function readFixture(name: string): any {
  return JSON.parse(readFileSync(resolve(FIXTURES, name), "utf8"));
}

/** Writes a fixture when UPDATE_FIXTURES=1 (the Swift tests read the same files). */
export function writeFixtureIfRequested(name: string, value: unknown): void {
  if (process.env.UPDATE_FIXTURES === "1") writeFileSync(resolve(FIXTURES, name), JSON.stringify(value, null, 2) + "\n");
}

/** The structure of a JSON value with every leaf replaced by its type. Arrays are described by their first element. */
export function shapeOf(value: unknown): unknown {
  if (Array.isArray(value)) return value.length === 0 ? [] : [shapeOf(value[0])];
  if (value !== null && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map((k) => [k, shapeOf((value as Record<string, unknown>)[k])]));
  }
  return value === null ? "null" : typeof value;
}

/** Same structure, treating an empty array as matching any array (a fresh outing has no scores or games yet). */
export function sameShape(actual: unknown, expected: unknown): boolean {
  if (Array.isArray(actual) || Array.isArray(expected)) {
    if (!Array.isArray(actual) || !Array.isArray(expected)) return false;
    return actual.length === 0 || expected.length === 0 || sameShape(actual[0], expected[0]);
  }
  if (actual !== null && typeof actual === "object") {
    if (expected === null || typeof expected !== "object") return false;
    const a = Object.keys(actual).sort();
    const e = Object.keys(expected).sort();
    return a.length === e.length && a.every((k, i) => k === e[i] && sameShape((actual as any)[k], (expected as any)[k]));
  }
  return typeof actual === typeof expected && (actual === null) === (expected === null);
}
