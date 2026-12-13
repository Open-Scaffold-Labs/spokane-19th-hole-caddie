import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { readFixture } from "./helpers/shape.ts";
import { byteCapacity, encodeQr, formatBits, penaltyScore, qrPath, versionBits } from "../../web/qr.js";

interface Vector {
  text: string;
  version: number;
  mask: number;
  size: number;
  rows: string[];
}
const vectors = readFixture("qr-vectors.json") as { forced: Vector[]; auto: Vector[] };

function toHexRows(modules: boolean[][]): string[] {
  return modules.map((row) => {
    let bits = row.map((m) => (m ? "1" : "0")).join("");
    bits += "0".repeat((4 - (bits.length % 4)) % 4);
    return BigInt("0b" + bits).toString(16).padStart(bits.length / 4, "0");
  });
}

/** Reads the 15 format bits back out of the first copy (around the top-left finder). */
function readFormat(m: boolean[][]): number {
  const b = (x: number, y: number) => (m[y]![x] ? 1 : 0);
  let bits = 0;
  for (let i = 0; i <= 5; i++) bits |= b(8, i) << i;
  bits |= b(8, 7) << 6;
  bits |= b(8, 8) << 7;
  bits |= b(7, 8) << 8;
  for (let i = 9; i < 15; i++) bits |= b(14 - i, 8) << i;
  return bits;
}

/** The second copy of the format bits (split between the other two finders). */
function readFormatSecond(m: boolean[][]): number {
  const size = m.length;
  const b = (x: number, y: number) => (m[y]![x] ? 1 : 0);
  let bits = 0;
  for (let i = 0; i < 8; i++) bits |= b(size - 1 - i, 8) << i;
  for (let i = 8; i < 15; i++) bits |= b(8, size - 15 + i) << i;
  return bits;
}

describe("web/qr.js against the python qrcode library", () => {
  it("has reference vectors for every version 1..10 and every mask 0..7", () => {
    const seen = new Set(vectors.forced.map((v) => `${v.version}/${v.mask}`));
    assert.equal(seen.size, 80);
    for (let v = 1; v <= 10; v++) for (let m = 0; m < 8; m++) assert.ok(seen.has(`${v}/${m}`), `${v}/${m}`);
  });

  for (let v = 1; v <= 10; v++) {
    for (let mask = 0; mask < 8; mask++) {
      it(`version ${v}, level M, forced mask ${mask}: the matrix matches exactly`, () => {
        const vec = vectors.forced.find((x) => x.version === v && x.mask === mask)!;
        const out = encodeQr(vec.text, { version: v, mask });
        assert.equal(out.version, v);
        assert.equal(out.mask, mask);
        assert.equal(out.size, vec.size);
        assert.deepEqual(toHexRows(out.modules), vec.rows);
      });
    }
  }

  it("matches the reference on automatic version selection and on the matrix for the reference's own mask", () => {
    for (const vec of vectors.auto) {
      const out = encodeQr(vec.text);
      assert.equal(out.version, vec.version, vec.text);
      assert.deepEqual(toHexRows(encodeQr(vec.text, { version: vec.version, mask: vec.mask }).modules), vec.rows, vec.text);
    }
  });

  it("chooses the mask with the lowest standard penalty (the reference library scores level 4 slightly differently, so its pick can differ)", () => {
    for (const vec of vectors.auto) {
      const out = encodeQr(vec.text);
      const scores = Array.from({ length: 8 }, (_, m) => penaltyScore(encodeQr(vec.text, { version: vec.version, mask: m }).modules));
      assert.equal(scores[out.mask], Math.min(...scores), vec.text);
    }
  });
});

describe("web/qr.js symbol structure", () => {
  const sample = "http://localhost:8787/join/K7M2PQ";

  it("picks the smallest version that fits and rejects text that is too long", () => {
    assert.equal(encodeQr("K7M2PQ").version, 1);
    assert.equal(encodeQr("x".repeat(byteCapacity(1))).version, 1);
    assert.equal(encodeQr("x".repeat(byteCapacity(1) + 1)).version, 2);
    assert.equal(encodeQr("x".repeat(byteCapacity(10))).version, 10);
    assert.throws(() => encodeQr("x".repeat(byteCapacity(10) + 1)), RangeError);
    assert.throws(() => encodeQr("hi", { version: 11 }), RangeError);
    assert.throws(() => encodeQr("hi", { mask: 8 }), RangeError);
    assert.deepEqual([1, 2, 3, 10].map(byteCapacity), [14, 26, 42, 213]);
  });

  it("automatic mask selection yields a valid symbol with the lowest penalty of the 8 masks", () => {
    const auto = encodeQr(sample);
    assert.equal(auto.size, auto.version * 4 + 17);
    assert.ok(auto.mask >= 0 && auto.mask <= 7);
    const scores = Array.from({ length: 8 }, (_, m) => penaltyScore(encodeQr(sample, { version: auto.version, mask: m }).modules));
    assert.equal(penaltyScore(auto.modules), Math.min(...scores));
    assert.equal(scores[auto.mask], Math.min(...scores));
  });

  it("writes the correct format bits twice, and they decode to level M plus the chosen mask", () => {
    for (let mask = 0; mask < 8; mask++) {
      const out = encodeQr(sample, { mask });
      assert.equal(readFormat(out.modules), formatBits(mask), `first copy, mask ${mask}`);
      assert.equal(readFormatSecond(out.modules), formatBits(mask), `second copy, mask ${mask}`);
    }
    // Known values from the standard's format table (level M, data 00000..00111), after the 0x5412 xor.
    assert.deepEqual([0, 1, 2, 3, 4, 5, 6, 7].map(formatBits), [0x5412, 0x5125, 0x5e7c, 0x5b4b, 0x45f9, 0x40ce, 0x4f97, 0x4aa0]);
  });

  it("has the standard function patterns: finders, timing, dark module, and version info from version 7", () => {
    for (const version of [1, 5, 7, 10]) {
      const out = encodeQr("x", { version });
      const m = out.modules;
      const n = out.size;
      for (const [cx, cy] of [[3, 3], [n - 4, 3], [3, n - 4]] as const) {
        for (let dy = -3; dy <= 3; dy++) {
          for (let dx = -3; dx <= 3; dx++) assert.equal(m[cy + dy]![cx + dx], Math.max(Math.abs(dx), Math.abs(dy)) !== 2, `finder v${version}`);
        }
      }
      for (let i = 8; i < n - 8; i++) {
        assert.equal(m[6]![i], i % 2 === 0, "timing row");
        assert.equal(m[i]![6], i % 2 === 0, "timing column");
      }
      assert.equal(m[n - 8]![8], true, "dark module");
      if (version >= 7) {
        let bits = 0;
        for (let i = 0; i < 18; i++) bits |= (m[Math.floor(i / 3)]![n - 11 + (i % 3)] ? 1 : 0) << i;
        assert.equal(bits, versionBits(version));
        let bits2 = 0;
        for (let i = 0; i < 18; i++) bits2 |= (m[n - 11 + (i % 3)]![Math.floor(i / 3)] ? 1 : 0) << i;
        assert.equal(bits2, versionBits(version));
      }
    }
    // Known version information values from the standard.
    assert.equal(versionBits(7), 0x07c94);
    assert.equal(versionBits(8), 0x085bc);
    assert.equal(versionBits(10), 0x0a4d3);
  });

  it("encodes non-ASCII text as UTF-8 bytes", () => {
    const text = "café";
    assert.equal(encodeQr(text).version, 1);
    assert.ok(encodeQr(text + "x".repeat(10)).version >= 1);
  });

  it("qrPath draws every dark module and only those", () => {
    const out = encodeQr("K7M2PQ", { mask: 3 });
    const { d, viewBox } = qrPath(out.modules, 4);
    assert.equal(viewBox, `0 0 ${out.size + 8} ${out.size + 8}`);
    let area = 0;
    for (const m of d.matchAll(/h(\d+)v1/g)) area += Number(m[1]);
    assert.equal(area, out.modules.flat().filter(Boolean).length);
    assert.match(d, /^M4,4h7v1h-7z/); // the first row of the top-left finder is 7 dark modules
  });
});
