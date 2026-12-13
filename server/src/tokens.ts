import { createHash, randomBytes } from "node:crypto";

// Opaque bearer tokens: 32 random bytes, base64url on the wire. Only the SHA-256 of the token is stored.
export function newSessionToken(): string {
  return randomBytes(32).toString("base64url");
}

export function hashToken(token: string): Buffer {
  return createHash("sha256").update(token, "utf8").digest();
}

/** True for a string that could be a token we issued (43 base64url characters). Anything else is rejected early. */
export function looksLikeToken(value: string): boolean {
  return /^[A-Za-z0-9_-]{43}$/.test(value);
}
