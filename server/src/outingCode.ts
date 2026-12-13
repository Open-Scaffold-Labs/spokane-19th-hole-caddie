import { randomInt } from "node:crypto";

// Mirrors Games/OutingCode.swift: alphabet with no look-alike characters (no 0, O, 1, I or L), length 6.
export const OUTING_CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
export const OUTING_CODE_LENGTH = 6;
const OUTING_CODE_RE = /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/;

/**
 * Same cleaning as the Swift initializer: upper-case, keep only letters and digits, 4 to 8 ASCII characters.
 * Returns null when it is not a usable code. (Swift accepts 4 to 8 characters on the phone; the server then also needs
 * the real 6-character alphabet, see normalizeOutingCode.)
 */
export function cleanOutingCode(raw: string): string | null {
  const cleaned = [...raw.toUpperCase()].filter((c) => /\p{L}|\p{N}/u.test(c)).join("");
  if (cleaned.length < 4 || cleaned.length > 8 || !/^[A-Z0-9]+$/.test(cleaned)) return null;
  return cleaned;
}

/** A code the server can look up: cleaned like Swift, then exactly 6 characters from the alphabet. */
export function normalizeOutingCode(raw: string): string | null {
  const cleaned = cleanOutingCode(raw);
  return cleaned !== null && OUTING_CODE_RE.test(cleaned) ? cleaned : null;
}

export function generateOutingCode(pick: (max: number) => number = (max) => randomInt(max)): string {
  let out = "";
  for (let i = 0; i < OUTING_CODE_LENGTH; i++) out += OUTING_CODE_ALPHABET.charAt(pick(OUTING_CODE_ALPHABET.length));
  return out;
}
