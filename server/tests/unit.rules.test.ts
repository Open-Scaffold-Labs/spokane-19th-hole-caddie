import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { isSpokaneCourseSlug, SPOKANE_COURSE_SLUGS } from "../src/courses.ts";
import { cleanOutingCode, generateOutingCode, normalizeOutingCode, OUTING_CODE_ALPHABET } from "../src/outingCode.ts";
import { grossLeaderboard } from "../src/leaderboard.ts";
import { expectObject, isUuid, normalizeEmail, requireInt, strictKeys } from "../src/validate.ts";
import { ApiError } from "../src/errors.ts";

describe("Spokane course allowlist", () => {
  it("is exactly the four City municipal courses", () => {
    assert.deepEqual([...SPOKANE_COURSE_SLUGS], ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"]);
  });

  it("accepts each of the four", () => {
    for (const slug of SPOKANE_COURSE_SLUGS) assert.equal(isSpokaneCourseSlug(slug), true);
  });

  it("rejects everything else: other courses, case, spaces, aliases, non-strings", () => {
    for (const bad of ["manito", "Downriver", " downriver", "downriver ", "indianCanyon", "creek", "", "the-creek-at-qualchan", null, undefined, 4, {}]) {
      assert.equal(isSpokaneCourseSlug(bad), false, String(bad));
    }
  });
});

describe("outing codes (same rules as OutingCode.swift)", () => {
  it("cleans case, spaces and dashes like the Swift initializer", () => {
    assert.equal(cleanOutingCode("spk-4f7k "), "SPK4F7K");
    assert.equal(cleanOutingCode("abcd"), "ABCD");
  });

  it("rejects too short, too long and non-ASCII like the Swift tests", () => {
    for (const bad of ["abc", "abcdefghi", "ab cd é", ""]) assert.equal(cleanOutingCode(bad), null, bad);
  });

  it("generates codes of 6 characters from the no-look-alike alphabet", () => {
    assert.equal(OUTING_CODE_ALPHABET, "23456789ABCDEFGHJKMNPQRSTUVWXYZ");
    for (let i = 0; i < 500; i++) {
      const code = generateOutingCode();
      assert.equal(code.length, 6);
      assert.match(code, /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/);
      assert.equal(/[01OIL]/.test(code), false);
      assert.equal(normalizeOutingCode(code), code);
    }
  });

  it("uses every alphabet character given a deterministic picker", () => {
    let i = 0;
    const seen = new Set<string>();
    for (let n = 0; n < 6; n++) for (const c of generateOutingCode(() => i++ % OUTING_CODE_ALPHABET.length)) seen.add(c);
    assert.equal(seen.size, OUTING_CODE_ALPHABET.length);
  });

  it("normalizes what a golfer types, and refuses codes the database would refuse", () => {
    assert.equal(normalizeOutingCode(" abc-234 "), "ABC234");
    assert.equal(normalizeOutingCode("abc 234"), "ABC234");
    for (const bad of ["ABC10O", "ABC23", "ABC2345", "ABCDEI", "ABC_23", "ÁBC234"]) assert.equal(normalizeOutingCode(bad), null, bad);
  });
});

describe("request validation helpers", () => {
  it("normalizes email like the database CHECK", () => {
    assert.equal(normalizeEmail("  Golfer@Example.ORG "), "golfer@example.org");
    for (const bad of ["", "nope", "a@b", "a b@c.d", "@x.y", 5, null]) assert.throws(() => normalizeEmail(bad), ApiError);
  });

  it("accepts only whole numbers in range", () => {
    const body = (v: unknown) => ({ strokes: v });
    assert.equal(requireInt(body(20), "strokes", "Strokes", 1, 20), 20);
    for (const bad of [0, 21, 4.5, "4", NaN, Infinity, null, undefined]) assert.throws(() => requireInt(body(bad), "strokes", "Strokes", 1, 20), ApiError);
  });

  it("rejects unknown keys and non-objects (strict bodies)", () => {
    assert.throws(() => strictKeys({ a: 1, extra: 2 }, ["a"]), /"extra" is not allowed/);
    for (const bad of [null, [], "x", 3]) assert.throws(() => expectObject(bad), ApiError);
  });

  it("recognizes UUIDs", () => {
    assert.equal(isUuid("829bfee1-c64a-53c9-89b4-8a7d8513adef"), true);
    assert.equal(isUuid("829BFEE1-C64A-53C9-89B4-8A7D8513ADEF"), false);
    assert.equal(isUuid("nope"), false);
  });
});

describe("gross leaderboard", () => {
  const players = [{ golferId: "a", name: "Ana" }, { golferId: "b", name: "Ben" }, { golferId: "c", name: "Cal" }];
  const pars = { 1: 4, 2: 3, 3: 5 };

  it("ranks by gross to par over holes with a published par, then holes played, then name", () => {
    const board = grossLeaderboard(players, { a: { 1: 5, 2: 3 }, b: { 1: 4, 2: 4, 3: 5 }, c: { 1: 3 } }, pars);
    assert.deepEqual(board.map((r) => [r.golferId, r.toPar, r.thru, r.rank, r.isTied]), [
      ["c", -1, 1, 1, false], ["b", 1, 3, 2, false], ["a", 1, 2, 3, false],
    ]);
  });

  it("ties share a rank; a hole with no published par adds strokes but no to-par", () => {
    const board = grossLeaderboard(players, { a: { 1: 4, 9: 7 }, b: { 1: 4, 9: 3 }, c: {} }, pars);
    assert.deepEqual(board.map((r) => [r.golferId, r.rank, r.isTied, r.grossStrokes, r.toPar]), [
      ["a", 1, true, 11, 0], ["b", 1, true, 7, 0], ["c", 3, false, 0, 0],
    ]);
  });
});
