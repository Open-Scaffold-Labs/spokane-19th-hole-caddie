// A small local QR Code encoder: byte mode, error correction level M, versions 1 to 10, all 8 masks with the standard
// penalty rule, format information and (from version 7) version information. No network, no library.

/** Error correction codewords per block, level M, versions 1..10. */
const ECC_PER_BLOCK = [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26];
/** Number of error correction blocks, level M, versions 1..10. */
const NUM_BLOCKS = [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5];
/** The two format bits for level M. */
const ECL_M_BITS = 0;
export const MIN_VERSION = 1;
export const MAX_VERSION = 10;

/** @param {number} ver */
function numRawDataModules(ver) {
  let result = (16 * ver + 128) * ver + 64;
  if (ver >= 2) {
    const numAlign = Math.floor(ver / 7) + 2;
    result -= (25 * numAlign - 10) * numAlign - 55;
    if (ver >= 7) result -= 36;
  }
  return result;
}

/** @param {number} ver */
function numDataCodewords(ver) {
  return Math.floor(numRawDataModules(ver) / 8) - ECC_PER_BLOCK[ver] * NUM_BLOCKS[ver];
}

/** Most bytes that fit at level M in this version (byte mode header is 4 mode bits plus the count field). @param {number} ver */
export function byteCapacity(ver) {
  const countBits = ver < 10 ? 8 : 16;
  return Math.floor((numDataCodewords(ver) * 8 - 4 - countBits) / 8);
}

// ---- Reed-Solomon over GF(256), modulus 0x11D -------------------------------------------------------------------------
/** @param {number} x @param {number} y */
function gfMul(x, y) {
  let z = 0;
  for (let i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >>> 7) * 0x11d);
    z ^= ((y >>> i) & 1) * x;
  }
  return z;
}

/** @param {number} degree */
function rsDivisor(degree) {
  const result = new Array(degree).fill(0);
  result[degree - 1] = 1;
  let root = 1;
  for (let i = 0; i < degree; i++) {
    for (let j = 0; j < degree; j++) {
      result[j] = gfMul(result[j], root);
      if (j + 1 < degree) result[j] ^= result[j + 1];
    }
    root = gfMul(root, 0x02);
  }
  return result;
}

/** @param {number[]} data @param {number[]} divisor */
function rsRemainder(data, divisor) {
  const result = new Array(divisor.length).fill(0);
  for (const b of data) {
    const factor = b ^ /** @type {number} */ (result.shift());
    result.push(0);
    divisor.forEach((coef, i) => {
      result[i] ^= gfMul(coef, factor);
    });
  }
  return result;
}

// ---- format and version information ------------------------------------------------------------------------------------
/** The 15 format bits (after the 0x5412 xor) for level M and a mask 0..7. @param {number} mask */
export function formatBits(mask) {
  const data = (ECL_M_BITS << 3) | mask;
  let rem = data;
  for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  return ((data << 10) | rem) ^ 0x5412;
}

/** The 18 version bits for versions 7 and up. @param {number} ver */
export function versionBits(ver) {
  let rem = ver;
  for (let i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
  return (ver << 12) | rem;
}

/** @param {number} x @param {number} i */
const bit = (x, i) => ((x >>> i) & 1) !== 0;

/** @param {number} ver */
function alignmentPositions(ver) {
  if (ver === 1) return [];
  const numAlign = Math.floor(ver / 7) + 2;
  const size = ver * 4 + 17;
  const step = Math.ceil((ver * 4 + 4) / (numAlign * 2 - 2)) * 2;
  const result = [6];
  for (let pos = size - 7; result.length < numAlign; pos -= step) result.splice(1, 0, pos);
  return result;
}

/**
 * The symbol under construction: dark modules plus which modules are function patterns (never masked).
 * @param {number} ver
 */
function newSymbol(ver) {
  const size = ver * 4 + 17;
  const modules = Array.from({ length: size }, () => new Array(size).fill(false));
  const isFunction = Array.from({ length: size }, () => new Array(size).fill(false));
  /** @param {number} x @param {number} y @param {boolean} dark */
  const set = (x, y, dark) => {
    modules[y][x] = dark;
    isFunction[y][x] = true;
  };
  /** @param {number} cx @param {number} cy */
  const finder = (cx, cy) => {
    for (let dy = -4; dy <= 4; dy++) {
      for (let dx = -4; dx <= 4; dx++) {
        const dist = Math.max(Math.abs(dx), Math.abs(dy));
        const x = cx + dx, y = cy + dy;
        if (x >= 0 && x < size && y >= 0 && y < size) set(x, y, dist !== 2 && dist !== 4);
      }
    }
  };
  /** @param {number} cx @param {number} cy */
  const alignment = (cx, cy) => {
    for (let dy = -2; dy <= 2; dy++) for (let dx = -2; dx <= 2; dx++) set(cx + dx, cy + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
  };
  for (let i = 0; i < size; i++) {
    set(6, i, i % 2 === 0);
    set(i, 6, i % 2 === 0);
  }
  finder(3, 3);
  finder(size - 4, 3);
  finder(3, size - 4);
  const pos = alignmentPositions(ver);
  pos.forEach((x, i) => {
    pos.forEach((y, j) => {
      const onFinder = (i === 0 && j === 0) || (i === 0 && j === pos.length - 1) || (i === pos.length - 1 && j === 0);
      if (!onFinder) alignment(x, y);
    });
  });
  const symbol = { size, modules, isFunction, set };
  drawFormat(symbol, 0);
  drawVersion(symbol, ver);
  return symbol;
}

/** @typedef {ReturnType<typeof newSymbol>} Symbol */

/** @param {Symbol} s @param {number} mask */
function drawFormat(s, mask) {
  const bits = formatBits(mask);
  const { size, set } = s;
  for (let i = 0; i <= 5; i++) set(8, i, bit(bits, i));
  set(8, 7, bit(bits, 6));
  set(8, 8, bit(bits, 7));
  set(7, 8, bit(bits, 8));
  for (let i = 9; i < 15; i++) set(14 - i, 8, bit(bits, i));
  for (let i = 0; i < 8; i++) set(size - 1 - i, 8, bit(bits, i));
  for (let i = 8; i < 15; i++) set(8, size - 15 + i, bit(bits, i));
  set(8, size - 8, true);
}

/** @param {Symbol} s @param {number} ver */
function drawVersion(s, ver) {
  if (ver < 7) return;
  const bits = versionBits(ver);
  for (let i = 0; i < 18; i++) {
    const a = s.size - 11 + (i % 3);
    const b = Math.floor(i / 3);
    s.set(a, b, bit(bits, i));
    s.set(b, a, bit(bits, i));
  }
}

/** Data codewords (header, bytes, terminator, padding) for a byte-mode message. @param {Uint8Array} bytes @param {number} ver */
function dataCodewords(bytes, ver) {
  /** @type {number[]} */
  const bits = [];
  /** @param {number} value @param {number} len */
  const put = (value, len) => {
    for (let i = len - 1; i >= 0; i--) bits.push((value >>> i) & 1);
  };
  put(0b0100, 4);
  put(bytes.length, ver < 10 ? 8 : 16);
  for (const b of bytes) put(b, 8);
  const capBits = numDataCodewords(ver) * 8;
  put(0, Math.min(4, capBits - bits.length));
  while (bits.length % 8 !== 0) bits.push(0);
  for (let pad = 0xec; bits.length < capBits; pad ^= 0xec ^ 0x11) put(pad, 8);
  const out = [];
  for (let i = 0; i < bits.length; i += 8) out.push(parseInt(bits.slice(i, i + 8).join(""), 2));
  return out;
}

/** Splits into blocks, adds error correction, and interleaves. @param {number[]} data @param {number} ver */
function withErrorCorrection(data, ver) {
  const numBlocks = NUM_BLOCKS[ver];
  const blockEcc = ECC_PER_BLOCK[ver];
  const rawCodewords = Math.floor(numRawDataModules(ver) / 8);
  const numShort = numBlocks - (rawCodewords % numBlocks);
  const shortLen = Math.floor(rawCodewords / numBlocks);
  const divisor = rsDivisor(blockEcc);
  /** @type {number[][]} */
  const blocks = [];
  for (let i = 0, k = 0; i < numBlocks; i++) {
    const len = shortLen - blockEcc + (i < numShort ? 0 : 1);
    const dat = data.slice(k, k + len);
    k += len;
    const ecc = rsRemainder(dat, divisor);
    if (i < numShort) dat.push(0); // placeholder so every block is the same length while interleaving
    blocks.push(dat.concat(ecc));
  }
  /** @type {number[]} */
  const result = [];
  for (let i = 0; i < blocks[0].length; i++) {
    blocks.forEach((block, j) => {
      // Skip the placeholder in short blocks.
      if (i !== shortLen - blockEcc || j >= numShort) result.push(block[i]);
    });
  }
  return result;
}

/** Zigzag placement of the codeword bits into every module that is not a function pattern. @param {Symbol} s @param {number[]} codewords */
function placeCodewords(s, codewords) {
  let i = 0;
  const total = codewords.length * 8;
  for (let right = s.size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < s.size; vert++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        const upward = ((right + 1) & 2) === 0;
        const y = upward ? s.size - 1 - vert : vert;
        if (!s.isFunction[y][x] && i < total) {
          s.modules[y][x] = bit(codewords[i >>> 3], 7 - (i & 7));
          i++;
        }
      }
    }
  }
}

/** @param {number} mask @param {number} x @param {number} y */
function maskHit(mask, x, y) {
  switch (mask) {
    case 0: return (x + y) % 2 === 0;
    case 1: return y % 2 === 0;
    case 2: return x % 3 === 0;
    case 3: return (x + y) % 3 === 0;
    case 4: return (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0;
    case 5: return ((x * y) % 2) + ((x * y) % 3) === 0;
    case 6: return (((x * y) % 2) + ((x * y) % 3)) % 2 === 0;
    default: return (((x + y) % 2) + ((x * y) % 3)) % 2 === 0;
  }
}

/** XORs a mask over the data modules (applying it twice undoes it). @param {Symbol} s @param {number} mask */
function applyMask(s, mask) {
  for (let y = 0; y < s.size; y++) {
    for (let x = 0; x < s.size; x++) if (!s.isFunction[y][x] && maskHit(mask, x, y)) s.modules[y][x] = !s.modules[y][x];
  }
}

/**
 * The standard four-rule penalty score: runs of 5 or more (3 + extra), 2x2 blocks (3 each), finder-like patterns (40
 * each), and dark/light imbalance (10 per 5% step away from half).
 * @param {boolean[][]} m
 */
export function penaltyScore(m) {
  const size = m.length;
  let score = 0;
  /** @param {boolean[]} line */
  const scoreLine = (line) => {
    let s = 0;
    let run = 1;
    for (let i = 1; i < size; i++) {
      if (line[i] === line[i - 1]) {
        run++;
        if (run === 5) s += 3;
        else if (run > 5) s += 1;
      } else run = 1;
    }
    // Finder-like 1:1:3:1:1 with four light modules on either side, in either direction.
    const pats = [
      [true, false, true, true, true, false, true, false, false, false, false],
      [false, false, false, false, true, false, true, true, true, false, true],
    ];
    for (let i = 0; i + 11 <= size; i++) {
      for (const p of pats) if (p.every((v, k) => line[i + k] === v)) s += 40;
    }
    return s;
  };
  for (let y = 0; y < size; y++) score += scoreLine(m[y]);
  for (let x = 0; x < size; x++) score += scoreLine(m.map((row) => row[x]));
  for (let y = 0; y < size - 1; y++) {
    for (let x = 0; x < size - 1; x++) {
      const c = m[y][x];
      if (c === m[y][x + 1] && c === m[y + 1][x] && c === m[y + 1][x + 1]) score += 3;
    }
  }
  const dark = m.reduce((n, row) => n + row.filter(Boolean).length, 0);
  const total = size * size;
  score += (Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10;
  return score;
}

/**
 * Encodes text as a QR Code symbol (UTF-8 bytes, byte mode, level M).
 * @param {string} text
 * @param {{ version?: number, mask?: number }} [opts] force a version (1..10) and/or mask (0..7); otherwise the smallest
 *   version that fits and the lowest-penalty mask are used
 * @returns {{ version: number, mask: number, size: number, modules: boolean[][] }}
 */
export function encodeQr(text, opts = {}) {
  const bytes = new TextEncoder().encode(text);
  let version = opts.version;
  if (version === undefined) {
    version = MIN_VERSION;
    while (version <= MAX_VERSION && byteCapacity(version) < bytes.length) version++;
  }
  if (!Number.isInteger(version) || version < MIN_VERSION || version > MAX_VERSION) throw new RangeError("QR version must be 1 to 10");
  if (bytes.length > byteCapacity(version)) throw new RangeError(`That text is too long for a version ${version} QR code`);
  if (opts.mask !== undefined && !(Number.isInteger(opts.mask) && opts.mask >= 0 && opts.mask <= 7)) throw new RangeError("QR mask must be 0 to 7");
  const s = newSymbol(version);
  placeCodewords(s, withErrorCorrection(dataCodewords(bytes, version), version));
  let mask = opts.mask;
  if (mask === undefined) {
    let best = Infinity;
    for (let m = 0; m < 8; m++) {
      applyMask(s, m);
      drawFormat(s, m);
      const p = penaltyScore(s.modules);
      if (p < best) {
        best = p;
        mask = m;
      }
      applyMask(s, m);
    }
  }
  const chosen = /** @type {number} */ (mask);
  applyMask(s, chosen);
  drawFormat(s, chosen);
  return { version, mask: chosen, size: s.size, modules: s.modules };
}

/**
 * One SVG path covering every dark module (a horizontal run per row), in module units, with a quiet zone.
 * @param {boolean[][]} modules
 * @param {number} [border] quiet-zone width in modules (the standard asks for 4)
 */
export function qrPath(modules, border = 4) {
  let d = "";
  modules.forEach((row, y) => {
    for (let x = 0; x < row.length; x++) {
      if (!row[x]) continue;
      let end = x;
      while (end + 1 < row.length && row[end + 1]) end++;
      d += `M${x + border},${y + border}h${end - x + 1}v1h-${end - x + 1}z`;
      x = end;
    }
  });
  return { d, viewBox: `0 0 ${modules.length + border * 2} ${modules.length + border * 2}` };
}
