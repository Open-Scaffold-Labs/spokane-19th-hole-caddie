// Pure helpers for the 19th Hole web client. No DOM, no network, no floating point money.

export const MAX_STAKE_CENTS = 100_000;
export const SCORING_BASIS_LABEL = "Gross (stroke index pending)";
export const MIN_PASSWORD = 10;

/** @typedef {"nassau" | "skins" | "matchPlay" | "stableford" | "bestBall" | "wolf"} GameKind */

/** The six games in the order the 19th Hole shows them. */
export const GAMES = /** @type {{ kind: GameKind, label: string, blurb: string }[]} */ ([
  { kind: "nassau", label: "Nassau", blurb: "Front nine, back nine and overall, with optional auto-press." },
  { kind: "skins", label: "Skins", blurb: "Win a hole outright to take the skin; ties can carry over." },
  { kind: "matchPlay", label: "Match Play", blurb: "Hole-by-hole match between two golfers." },
  { kind: "stableford", label: "Stableford", blurb: "Points per hole against par." },
  { kind: "bestBall", label: "Best Ball", blurb: "Two-person teams, best score on each hole." },
  { kind: "wolf", label: "Wolf", blurb: "Rotating wolf picks a partner or goes alone." },
]);

/** @param {string} kind */
export function gameLabel(kind) {
  return GAMES.find((g) => g.kind === kind)?.label ?? kind;
}

/** @param {string} status */
export function statusWords(status) {
  switch (status) {
    case "settled": return "Settled";
    case "inProgress": return "Not finished";
    case "needsSetup": return "Needs setup";
    case "voided": return "Voided";
    default: return status;
  }
}

/**
 * Typed dollars to integer cents by reading the digits as a string. Nothing here is a float.
 * Accepts "12", "12.5", "12.50", ".5", "$1,000" and "1,000.00". Rejects negatives, letters, more than two decimals and
 * anything over the stake cap. An empty string is not a number; callers decide what empty means.
 * @param {string} text
 * @returns {{ ok: true, cents: number } | { ok: false, message: string }}
 */
export function parseDollarsToCents(text) {
  const bad = { ok: /** @type {const} */ (false), message: "Enter a stake like 5 or 5.50, from $0 to $1,000." };
  if (typeof text !== "string") return bad;
  let t = text.trim();
  if (t.startsWith("$")) t = t.slice(1).trim();
  if (t.includes(",")) {
    // Commas are accepted only as proper thousands separators: 1,000 or 12,345.60.
    if (!/^\d{1,3}(,\d{3})+(\.\d{1,2})?$/.test(t)) return bad;
    t = t.replaceAll(",", "");
  }
  const m = /^(\d*)(?:\.(\d{1,2}))?$/.exec(t);
  if (!m || (m[1] === "" && m[2] === undefined)) return bad;
  const whole = (m[1] ?? "").replace(/^0+(?=\d)/, "") || "0";
  if (whole.length > 6) return bad;
  const frac = (m[2] ?? "").padEnd(2, "0");
  const cents = Number(whole + frac);
  if (!Number.isSafeInteger(cents) || cents > MAX_STAKE_CENTS) return bad;
  return { ok: true, cents };
}

/**
 * Integer cents to "$12.50". With sign: "+$4.00" or "-$4.00" (zero stays "$0.00").
 * @param {number} cents
 * @param {{ sign?: boolean }} [opts]
 */
export function formatCents(cents, opts = {}) {
  if (!Number.isSafeInteger(cents)) throw new TypeError("cents must be a whole number");
  const abs = Math.abs(cents);
  const dollars = String(Math.floor(abs / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  const text = `$${dollars}.${String(abs % 100).padStart(2, "0")}`;
  if (cents < 0) return `-${text}`;
  return opts.sign && cents > 0 ? `+${text}` : text;
}

/** Stake cents back to what goes in the text box: 550 -> "5.50", 500 -> "5", 0 -> "". @param {number} cents */
export function centsToInput(cents) {
  if (cents === 0) return "";
  const text = formatCents(cents).slice(1).replaceAll(",", "");
  return text.endsWith(".00") ? text.slice(0, -3) : text;
}

/** @param {number} toPar */
export function formatToPar(toPar) {
  if (toPar === 0) return "E";
  return toPar > 0 ? `+${toPar}` : String(toPar);
}

// ---- outing codes (mirrors server/src/outingCode.ts) ----------------------------------------------------------------
const CODE_RE = /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/;

/** Upper-case, keep letters and digits, 4 to 8 ASCII characters; null if that is not possible. @param {string} raw */
export function cleanOutingCode(raw) {
  const cleaned = [...String(raw).toUpperCase()].filter((c) => /\p{L}|\p{N}/u.test(c)).join("");
  if (cleaned.length < 4 || cleaned.length > 8 || !/^[A-Z0-9]+$/.test(cleaned)) return null;
  return cleaned;
}

/** A code the server can look up: cleaned, then exactly 6 characters from the outing-code alphabet. @param {string} raw */
export function normalizeOutingCode(raw) {
  const cleaned = cleanOutingCode(raw);
  return cleaned !== null && CODE_RE.test(cleaned) ? cleaned : null;
}

/**
 * Reads a page path. "/join/abc-234" is a join link; the code is null when it is not a usable code.
 * @param {string} pathname
 * @returns {{ kind: "home" } | { kind: "join", code: string | null }}
 */
export function routeFromPath(pathname) {
  const m = /^\/join\/([A-Za-z0-9-]{1,16})\/?$/.exec(pathname);
  return m ? { kind: "join", code: normalizeOutingCode(m[1] ?? "") } : { kind: "home" };
}

/** @param {string} origin @param {string} code */
export function joinLink(origin, code) {
  return `${origin}/join/${code}`;
}

/** Shows a code as "K7M 2PQ" so it is easy to read aloud. @param {string} code */
export function spacedCode(code) {
  return code.length === 6 ? `${code.slice(0, 3)} ${code.slice(3)}` : code;
}

// ---- account forms -------------------------------------------------------------------------------------------------
/** @param {string} email */
export function looksLikeEmail(email) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim());
}

// ---- reading an outing view ----------------------------------------------------------------------------------------
/**
 * @typedef {{ golferId: string, name: string }} Player
 * @typedef {{ golferId: string, hole: number, strokes: number }} Score
 */

/** @param {Score[]} scores @returns {Map<string, Map<number, number>>} */
export function scoreGrid(scores) {
  /** @type {Map<string, Map<number, number>>} */
  const grid = new Map();
  for (const s of scores) {
    let row = grid.get(s.golferId);
    if (!row) grid.set(s.golferId, (row = new Map()));
    row.set(s.hole, s.strokes);
  }
  return grid;
}

/** @param {Player[]} players @returns {Map<string, string>} */
export function nameMap(players) {
  return new Map(players.map((p) => [p.golferId, p.name]));
}

/**
 * "Ana pays Ben $4.00" for each transfer in the settle-the-tab list.
 * @param {{ from: string, to: string, cents: number }[]} transfers
 * @param {Map<string, string>} names
 */
export function transferSentences(transfers, names) {
  return transfers.map((t) => `${names.get(t.from) ?? "A golfer"} pays ${names.get(t.to) ?? "a golfer"} ${formatCents(t.cents)}`);
}

/** Who can enter a score for whom: your own card, or anyone's if you started the outing. @param {string} me @param {string} creator @param {string} target */
export function canEnterScore(me, creator, target) {
  return me === target || me === creator;
}

// ---- the games form ------------------------------------------------------------------------------------------------
/**
 * @typedef {{ enabled: boolean, stake: string, skinsCarryover: boolean, nassauAutoPress: boolean }} GameDraft
 */

/** Form values from the games the server already has. @param {{ gameKind: string, stakeCents: number, enabled: boolean, skinsCarryover: boolean, nassauAutoPress: boolean }[]} games @returns {Record<string, GameDraft>} */
export function draftsFromGames(games) {
  /** @type {Record<string, GameDraft>} */
  const out = {};
  for (const g of GAMES) {
    const have = games.find((x) => x.gameKind === g.kind);
    out[g.kind] = have
      ? { enabled: have.enabled, stake: centsToInput(have.stakeCents), skinsCarryover: have.skinsCarryover, nassauAutoPress: have.nassauAutoPress }
      : { enabled: false, stake: "", skinsCarryover: true, nassauAutoPress: false };
  }
  return out;
}

/**
 * The PUT /games body from the form, or a plain message for the first stake that is not a valid amount.
 * A blank stake is $0.
 * [baseVersion] (the view's gamesVersion the draft is based on) is required and always sent, so the server can refuse the
 * save if someone else changed the games since. Without one the request is not built (the server would answer 400).
 * @param {Record<string, GameDraft>} drafts
 * @param {string} [baseVersion]
 * @returns {{ ok: true, body: { games: object[], baseVersion: string } } | { ok: false, message: string, kind: string }}
 */
export function gamesRequest(drafts, baseVersion) {
  if (typeof baseVersion !== "string" || baseVersion === "") {
    return { ok: false, message: "These games need a refresh before they can be saved. Reload the outing and try again.", kind: "version" };
  }
  const games = [];
  for (const g of GAMES) {
    const d = drafts[g.kind];
    if (!d) continue;
    const text = d.stake.trim();
    let stakeCents = 0;
    if (text !== "") {
      const parsed = parseDollarsToCents(text);
      if (!parsed.ok) return { ok: false, message: `${g.label}: ${parsed.message}`, kind: g.kind };
      stakeCents = parsed.cents;
    }
    /** @type {Record<string, unknown>} */
    const entry = { gameKind: g.kind, stakeCents, enabled: d.enabled };
    if (g.kind === "skins") entry.skinsCarryover = d.skinsCarryover;
    if (g.kind === "nassau") entry.nassauAutoPress = d.nassauAutoPress;
    games.push(entry);
  }
  return { ok: true, body: { games, baseVersion } };
}

// ---- someone else changed the stakes -------------------------------------------------------------------------------
/** The form fields that belong to each game, with the words used for them. */
const GAME_FIELDS = [
  { field: "enabled", label: "on or off", kinds: null },
  { field: "stake", label: "stake", kinds: null },
  { field: "skinsCarryover", label: "carryover", kinds: ["skins"] },
  { field: "nassauAutoPress", label: "auto-press", kinds: ["nassau"] },
];

/** Same value for the golfer's purposes: stakes compare as integer cents when both parse, everything else exactly. @param {string} field @param {unknown} a @param {unknown} b */
function sameDraftValue(field, a, b) {
  if (field !== "stake") return a === b;
  const x = parseDollarsToCents(String(a).trim() === "" ? "0" : String(a));
  const y = parseDollarsToCents(String(b).trim() === "" ? "0" : String(b));
  return x.ok && y.ok ? x.cents === y.cents : String(a).trim() === String(b).trim();
}

/** @param {string} field @param {unknown} v */
function draftValueWords(field, v) {
  if (field === "stake") return `$${String(v).trim() === "" ? "0" : String(v).trim()}`;
  return v ? "on" : "off";
}

/**
 * @typedef {{ kind: string, game: string, field: string, fieldLabel: string, mine: unknown, theirs: unknown, sentence: string }} DraftConflict
 */

/**
 * Compares the golfer's draft with what the server now holds, against the server values the draft started from ("base").
 * A field the golfer did not touch quietly takes the new server value. A field both sides changed to different values is
 * a conflict: the draft keeps the golfer's value, the base stays old so the conflict persists, and the golfer must choose.
 * Does not change its inputs.
 * @param {Record<string, GameDraft>} base @param {Record<string, GameDraft>} drafts @param {Record<string, GameDraft>} server
 * @returns {{ drafts: Record<string, GameDraft>, base: Record<string, GameDraft>, conflicts: DraftConflict[] }}
 */
export function reconcileGameDrafts(base, drafts, server) {
  /** @type {Record<string, any>} */
  const nextDrafts = {};
  /** @type {Record<string, any>} */
  const nextBase = {};
  /** @type {DraftConflict[]} */
  const conflicts = [];
  for (const g of GAMES) {
    nextDrafts[g.kind] = { ...drafts[g.kind] };
    nextBase[g.kind] = { ...base[g.kind] };
    for (const f of GAME_FIELDS) {
      if (f.kinds && !f.kinds.includes(g.kind)) continue;
      const b = /** @type {any} */ (base[g.kind])[f.field];
      const d = /** @type {any} */ (drafts[g.kind])[f.field];
      const sv = /** @type {any} */ (server[g.kind])[f.field];
      if (sameDraftValue(f.field, sv, b)) continue; // the server has not moved on this field
      if (sameDraftValue(f.field, d, b)) {
        nextDrafts[g.kind][f.field] = sv; // the golfer has not touched it
        nextBase[g.kind][f.field] = sv;
      } else if (sameDraftValue(f.field, d, sv)) {
        nextBase[g.kind][f.field] = sv; // both arrived at the same value
      } else {
        conflicts.push({
          kind: g.kind, game: g.label, field: f.field, fieldLabel: f.label, mine: d, theirs: sv,
          sentence: `${g.label}, ${f.label}: you have ${draftValueWords(f.field, d)}, now ${draftValueWords(f.field, sv)}.`,
        });
      }
    }
  }
  return { drafts: nextDrafts, base: nextBase, conflicts };
}

/**
 * The server refused a save (409 games_changed) because the games changed after the draft's base. Compares the draft with
 * the games the refusal carried, exactly as a poll would, so the golfer sees the same "Someone changed the stakes" choice.
 * Whatever the outcome, the base now holds what the server has, so the next save is based on it only once no conflict is
 * left. [version] is the version to send with that next save.
 * @param {Record<string, GameDraft>} base @param {Record<string, GameDraft>} drafts
 * @param {{ gameKind: string, stakeCents: number, enabled: boolean, skinsCarryover: boolean, nassauAutoPress: boolean }[]} games
 * @param {string | undefined} version
 */
export function reconcileRefusedSave(base, drafts, games, version) {
  const r = reconcileGameDrafts(base, drafts, draftsFromGames(games));
  return { ...r, version: r.conflicts.length ? undefined : version };
}

/**
 * The golfer's explicit answer to a conflict. "theirs" takes the server value for each conflicting field; "mine" keeps the
 * draft value and records that the server's newer value was seen, so the draft may then be saved over it.
 * @param {Record<string, GameDraft>} base @param {Record<string, GameDraft>} drafts @param {Record<string, GameDraft>} server @param {"mine" | "theirs"} choice
 */
export function resolveGameConflicts(base, drafts, server, choice) {
  const r = reconcileGameDrafts(base, drafts, server);
  for (const c of r.conflicts) {
    if (choice === "theirs") /** @type {any} */ (r.drafts[c.kind])[c.field] = c.theirs;
    /** @type {any} */ (r.base[c.kind])[c.field] = c.theirs;
  }
  return { drafts: r.drafts, base: r.base, conflicts: /** @type {DraftConflict[]} */ ([]) };
}

// ---- keeping the view fresh ----------------------------------------------------------------------------------------
/**
 * Orders reads against writes so an older answer never replaces a newer one. A read takes a ticket when it starts. Any
 * newer read, or any write the golfer's own phone has applied since, makes that ticket stale and its answer is dropped.
 * @returns {{ begin: () => number, wrote: () => void, isCurrent: (ticket: number) => boolean }}
 */
export function createViewClock() {
  let reads = 0;
  let writes = 0;
  /** @type {Map<number, number>} */
  const writesAtStart = new Map();
  return {
    begin() {
      const ticket = ++reads;
      writesAtStart.set(ticket, writes);
      writesAtStart.delete(ticket - 64); // old tickets can no longer be current; keep the map small
      return ticket;
    },
    wrote() {
      writes++;
    },
    isCurrent(ticket) {
      return ticket === reads && writesAtStart.get(ticket) === writes;
    },
  };
}

/**
 * Binds an asynchronous outing request to the outing that was open when it started. Opening another outing, going home,
 * or signing out invalidates every older request, so a delayed answer cannot redraw one outing while later edits target
 * another. The response's own code must agree too: the ticket alone cannot catch a wrong response body.
 * @returns {{
 *   open: (code: string) => { code: string, generation: number },
 *   current: (code: string) => { code: string, generation: number },
 *   invalidate: () => void,
 *   isCurrent: (ticket: { code: string, generation: number } | null, activeCode: string | null) => boolean,
 *   accepts: (ticket: { code: string, generation: number } | null, activeCode: string | null, responseCode: string | undefined) => boolean
 * }}
 */
export function createOutingRequestGuard() {
  let generation = 0;
  return {
    open(code) {
      generation += 1;
      return { code, generation };
    },
    current(code) {
      return { code, generation };
    },
    invalidate() {
      generation += 1;
    },
    isCurrent(ticket, activeCode) {
      return ticket !== null && ticket.generation === generation && activeCode === ticket.code;
    },
    accepts(ticket, activeCode, responseCode) {
      return ticket !== null && ticket.generation === generation && activeCode === ticket.code && responseCode === ticket.code;
    },
  };
}

/**
 * What the games form does when a fresh view arrives.
 * "redraw": nothing to protect. "keep-edits": open, unlocked outing and the golfer is mid-edit, so leave the inputs and
 * refresh only the status lines. "discard-edits": the outing finished or the first score locked the games, so the form
 * locks and unsaved edits are dropped (and said so).
 * @param {{ final: boolean, locked?: boolean, dirty: boolean, focused: boolean }} s
 * @returns {{ action: "redraw" | "keep-edits" | "discard-edits" }}
 */
export function gamesFormPlan({ final, locked = false, dirty, focused }) {
  if (final || locked) return { action: dirty ? "discard-edits" : "redraw" };
  return { action: dirty || focused ? "keep-edits" : "redraw" };
}

/** The status line under a game: its CSS class and words. @param {{ status: string, message?: string } | undefined} st @param {boolean} enabled */
export function gameStatusLine(st, enabled) {
  if (st) return { className: `status ${st.status}`, text: `${statusWords(st.status)}${st.message ? `. ${st.message}` : ""}` };
  return { className: "quiet small", text: enabled ? "Save to start this game." : "Off" };
}
