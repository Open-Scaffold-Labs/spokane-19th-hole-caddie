import { badRequest } from "./errors.ts";

// Hand-written strict validation: every write route rejects unknown keys (the equivalent of a strict schema), wrong
// types and out-of-range numbers with a plain-language message.

export type Body = Record<string, unknown>;

export function expectObject(value: unknown, what = "The request"): Body {
  if (value === null || typeof value !== "object" || Array.isArray(value)) throw badRequest(`${what} must be a JSON object.`);
  return value as Body;
}

/** Rejects any key not in `allowed`. */
export function strictKeys(body: Body, allowed: readonly string[]): void {
  for (const key of Object.keys(body)) {
    if (!allowed.includes(key)) throw badRequest(`The field "${key}" is not allowed here.`);
  }
}

export function requireString(body: Body, key: string, label: string, min: number, max: number): string {
  const value = body[key];
  if (typeof value !== "string") throw badRequest(`${label} is required.`);
  return checkLength(value, label, min, max);
}

export function optionalString(body: Body, key: string, label: string, max: number): string | undefined {
  const value = body[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw badRequest(`${label} must be text.`);
  const trimmed = value.trim();
  if (trimmed === "") return undefined;
  return checkLength(trimmed, label, 1, max);
}

function checkLength(value: string, label: string, min: number, max: number): string {
  const trimmed = value.trim();
  if (trimmed.length < min) throw badRequest(min <= 1 ? `${label} is required.` : `${label} must be at least ${min} characters.`);
  if (trimmed.length > max) throw badRequest(`${label} must be at most ${max} characters.`);
  return trimmed;
}

/** Integers only: 4.5, "4", NaN and Infinity are all rejected. */
export function requireInt(body: Body, key: string, label: string, min: number, max: number, rangeMessage?: string): number {
  const value = body[key];
  if (typeof value !== "number" || !Number.isInteger(value)) throw badRequest(`${label} must be a whole number.`);
  if (value < min || value > max) throw badRequest(rangeMessage ?? `${label} must be from ${min} to ${max}.`);
  return value;
}

export function optionalBool(body: Body, key: string, label: string): boolean | undefined {
  const value = body[key];
  if (value === undefined) return undefined;
  if (typeof value !== "boolean") throw badRequest(`${label} must be true or false.`);
  return value;
}

export function oneOf<T extends string>(value: unknown, allowed: readonly T[], message: string): T {
  if (typeof value !== "string" || !(allowed as readonly string[]).includes(value)) throw badRequest(message);
  return value as T;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID.test(value);
}

// Same shape as the database CHECK on golfer_accounts.email.
const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
export function normalizeEmail(value: unknown): string {
  if (typeof value !== "string") throw badRequest("Enter your email address.");
  const email = value.trim().toLowerCase();
  if (email.length < 3 || email.length > 254 || !EMAIL.test(email)) throw badRequest("Enter a valid email address.");
  return email;
}
