// The 19th Hole web client. Vanilla ES modules, same-origin /api/v1 only, no queued writes, no innerHTML for server text (every
// string from the server, including player names, goes in as text).
import {
  canEnterScore, draftsFromGames, reconcileGameDrafts, reconcileRefusedSave, resolveGameConflicts, formatCents, formatToPar, gameLabel, gamesRequest, GAMES, joinLink, looksLikeEmail, MIN_PASSWORD,
  createOutingRequestGuard, createViewClock, gameStatusLine, gamesFormPlan, nameMap, normalizeOutingCode, routeFromPath, SCORING_BASIS_LABEL, scoreGrid, spacedCode, statusWords, transferSentences,
} from "./lib.js";
import { encodeQr, qrPath } from "./qr.js";

const TOKEN_KEY = "spokane19th.token";
const POLL_MS = 15000;
const OFFLINE_MESSAGE = "You're offline. Reconnect and try again; nothing was saved.";

const state = {
  token: localStorage.getItem(TOKEN_KEY),
  me: null,
  pendingCode: null,
  code: null,
  view: null,
  courses: null,
  busy: false,
  gamesDirty: false,
  drafts: null,
  draftBase: null, // the server's game values the drafts started from, to spot changes made by someone else
  conflicts: [],
  draftVersion: undefined, // the games version the drafts are based on; sent with a save so the server can refuse a stale one
  latestGames: null, // the newest games the server is known to hold: { games, version }, from a poll or a refused save
};
let outingParts = null;
let pollTimer = null;
const viewClock = createViewClock();
const outingGuard = createOutingRequestGuard();

function outingTicket() {
  return state.code ? outingGuard.current(state.code) : null;
}

function canApplyOutingResponse(ticket, response) {
  return outingGuard.accepts(ticket, state.code, response?.outingCode)
    && response?.data?.outing?.code === ticket?.code;
}

class ApiError extends Error {
  constructor(status, code, message, games, gamesVersion) {
    super(message);
    this.status = status;
    this.code = code;
    this.games = games;
    this.gamesVersion = gamesVersion;
  }
}

// ---- small DOM helpers ----------------------------------------------------------------------------------------------
const $ = (id) => document.getElementById(id);
function h(tag, props = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === null || v === false) continue;
    if (k === "class") el.className = v;
    else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (v === true) el.setAttribute(k, "");
    else el.setAttribute(k, String(v));
  }
  for (const kid of kids.flat()) if (kid !== undefined && kid !== null && kid !== false) el.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
  return el;
}
function fill(el, ...kids) {
  el.replaceChildren(...kids.flat().filter((k) => k !== undefined && k !== null && k !== false).map((k) => (k instanceof Node ? k : document.createTextNode(String(k)))));
}

function notify(message, good = false) {
  const n = $("notice");
  n.textContent = message;
  n.className = good ? "notice good" : "notice";
  n.hidden = false;
}
function clearNotice() {
  $("notice").hidden = true;
}
function setOnline(on) {
  $("offline").hidden = on;
}

// ---- API ------------------------------------------------------------------------------------------------------------
async function api(method, path, body, { auth = true } = {}) {
  const headers = { accept: "application/json" };
  if (body !== undefined) headers["content-type"] = "application/json";
  if (auth && state.token) headers.authorization = `Bearer ${state.token}`;
  let res;
  try {
    res = await fetch(`/api/v1${path}`, { method, headers, cache: "no-store", ...(body !== undefined ? { body: JSON.stringify(body) } : {}) });
  } catch {
    setOnline(false);
    throw new ApiError(0, "offline", OFFLINE_MESSAGE);
  }
  setOnline(true);
  let json = null;
  try {
    json = await res.json();
  } catch {
    /* not JSON */
  }
  if (!res.ok) {
    const e = json && json.error;
    const err = new ApiError(res.status, (e && e.code) || "error", (e && e.message) || "Something went wrong. Please try again.", e && e.games, e && e.gamesVersion);
    if (res.status === 401 && auth && state.token) sessionEnded();
    throw err;
  }
  return json;
}

function saveToken(token) {
  state.token = token;
  localStorage.setItem(TOKEN_KEY, token);
}
function clearSession() {
  state.token = null;
  state.me = null;
  localStorage.removeItem(TOKEN_KEY);
  stopPolling();
  outingGuard.invalidate();
  state.view = null;
  state.code = null;
}
function sessionEnded() {
  clearSession();
  showAuth("Your sign-in ended. Sign in again to keep going.");
}

// ---- screens --------------------------------------------------------------------------------------------------------
function screen(...kids) {
  clearNotice();
  stopPolling();
  outingParts = null;
  fill($("app"), ...kids);
  $("signout").hidden = !state.me;
  $("app").focus({ preventScroll: true });
  window.scrollTo(0, 0);
}

function showOffline() {
  screen(h("section", { class: "sheet" }, h("h2", {}, "You're offline"),
    h("p", {}, "The 19th Hole needs a connection to load outings and save scores. Reconnect, then try again."),
    h("div", { class: "row" }, h("button", { type: "button", class: "btn btn-primary", onclick: () => boot() }, "Try again"))));
}

function showAuth(message) {
  let mode = "login";
  const wrap = h("div");
  const draw = () => {
    const register = mode === "register";
    const err = h("p", { class: "error-text", role: "alert", hidden: true });
    const field = (id, label, type, extra = {}, hint) =>
      h("div", { class: "field" }, h("label", { for: id }, label), h("input", { id, name: id, type, ...extra }), hint ? h("p", { class: "hint" }, hint) : null);
    const form = h("form", { class: "sheet", novalidate: true, onsubmit: (e) => submit(e) },
      h("div", { class: "tabs", role: "tablist" },
        h("button", { type: "button", class: "tab", role: "tab", "aria-selected": String(!register), onclick: () => { mode = "login"; draw(); } }, "Sign in"),
        h("button", { type: "button", class: "tab", role: "tab", "aria-selected": String(register), onclick: () => { mode = "register"; draw(); } }, "Create account")),
      register ? field("name", "Your name", "text", { autocomplete: "name", maxlength: 40 }, "This is the name your playing partners see.") : null,
      field("email", "Email", "email", { autocomplete: "email", inputmode: "email", autocapitalize: "none" }),
      field("password", "Password", "password", { autocomplete: register ? "new-password" : "current-password" }, register ? `At least ${MIN_PASSWORD} characters.` : null),
      register ? field("coursePassID", "Spokane Course Pass ID (optional)", "text", { autocomplete: "off", maxlength: 24 }, "Saved with your account. It is not checked against anything.") : null,
      err,
      h("button", { type: "submit", class: "btn btn-primary", id: "auth-submit" }, register ? "Create account" : "Sign in"));
    async function submit(e) {
      e.preventDefault();
      const v = (id) => form.querySelector(`#${id}`)?.value ?? "";
      const fail = (m) => {
        err.textContent = m;
        err.hidden = false;
      };
      if (!looksLikeEmail(v("email"))) return fail("Enter your email address.");
      if (register && v("name").trim() === "") return fail("Enter your name.");
      if (register && v("password").length < MIN_PASSWORD) return fail(`Choose a password of at least ${MIN_PASSWORD} characters.`);
      if (!register && v("password") === "") return fail("Enter your password.");
      const body = register
        ? { name: v("name").trim(), email: v("email").trim(), password: v("password"), ...(v("coursePassID").trim() ? { coursePassID: v("coursePassID").trim() } : {}) }
        : { email: v("email").trim(), password: v("password") };
      const button = form.querySelector("#auth-submit");
      button.disabled = true;
      try {
        const r = await api("POST", register ? "/auth/register" : "/auth/login", body, { auth: false });
        saveToken(r.data.token);
        state.me = (await api("GET", "/auth/me")).data;
        clearNotice();
        await route();
      } catch (ex) {
        button.disabled = false;
        fail(ex.message);
      }
    }
    fill(wrap, form);
  };
  draw();
  const joining = state.pendingCode;
  screen(h("section", { class: "hero sheet" }, h("h1", {}, "Join your group"),
    h("p", { class: "quiet" }, joining ? `You are joining outing ${spacedCode(joining)}. Sign in or create a Spokane golfer pass account and we will take you straight there.` : "Sign in with your Spokane golfer pass account to join or start an outing.")), wrap);
  if (message) notify(message);
}

async function showHome(message) {
  history.replaceState(null, "", "/");
  outingGuard.invalidate();
  const codeInput = h("input", { id: "join-code", class: "code-input", type: "text", autocomplete: "off", autocapitalize: "characters", autocorrect: "off", spellcheck: "false", maxlength: 12, placeholder: "K7M 2PQ" });
  const joinErr = h("p", { class: "error-text", role: "alert", hidden: true });
  const courseSelect = h("select", { id: "course" });
  const courseNote = h("p", { class: "hint" }, "Loading the four City of Spokane courses...");
  const startBtn = h("button", { type: "submit", class: "btn btn-primary", disabled: true }, "Start outing");
  const join = h("form", { class: "sheet", novalidate: true, onsubmit: async (e) => {
    e.preventDefault();
    const code = normalizeOutingCode(codeInput.value);
    if (!code) {
      joinErr.textContent = "Outing codes are 6 letters and numbers, like K7M 2PQ. Check the code and try again.";
      joinErr.hidden = false;
      return;
    }
    joinErr.hidden = true;
    await enterOuting(code);
  } },
  h("h2", {}, "Join an outing"),
  h("div", { class: "field" }, h("label", { for: "join-code" }, "Outing code"), codeInput, h("p", { class: "hint" }, "Ask the person who started the outing, or scan their QR code.")),
  joinErr, h("button", { type: "submit", class: "btn btn-primary" }, "Join outing"));
  const create = h("form", { class: "sheet", onsubmit: async (e) => {
    e.preventDefault();
    startBtn.disabled = true;
    try {
      const r = await api("POST", "/outings", { courseSlug: courseSelect.value });
      await openOuting(r.data, r.outingCode);
    } catch (ex) {
      startBtn.disabled = false;
      notify(ex.message);
    }
  } },
  h("h2", {}, "Start an outing"),
  h("div", { class: "field" }, h("label", { for: "course" }, "Course"), courseSelect, courseNote), startBtn);
  screen(h("section", { class: "hero sheet" }, h("h1", {}, `Hello, ${state.me?.name ?? "golfer"}`),
    h("p", { class: "quiet" }, "Join a group with an outing code, or start one on a City of Spokane course.")),
  h("div", { class: "cols" }, join, create));
  if (message) notify(message);
  try {
    if (!state.courses) state.courses = (await api("GET", "/courses", undefined, { auth: false })).data.courses;
    fill(courseSelect, state.courses.map((c) => h("option", { value: c.slug }, `${c.displayName} (par ${c.par}, ${c.yards} yards)`)));
    fill(courseNote, "Only the four City of Spokane municipal courses.");
    startBtn.disabled = false;
  } catch (ex) {
    fill(courseNote, ex.message);
  }
}

// ---- outing ---------------------------------------------------------------------------------------------------------
async function enterOuting(code) {
  screen(h("p", { class: "quiet" }, "Joining the outing..."));
  try {
    const r = await api("POST", `/outings/${code}/join`);
    state.pendingCode = null;
    await openOuting(r.data, r.outingCode);
  } catch (ex) {
    if (ex.code === "offline") return showOffline();
    state.pendingCode = null;
    await showHome(ex.message);
  }
}

async function openOuting(view, code) {
  outingGuard.open(code);
  state.code = code;
  state.view = view;
  state.gamesDirty = false;
  resetDrafts(view.games);
  if (location.pathname !== `/join/${code}`) history.pushState(null, "", `/join/${code}`);
  buildOuting();
  updateOuting();
  startPolling();
}

function section(title, ...kids) {
  return h("section", { class: "sheet" }, title ? h("h2", {}, title) : null, ...kids);
}

function buildOuting() {
  const parts = {
    banner: h("section", { class: "sheet hero" }),
    board: section("Leaderboard"),
    card: section("Scorecard"),
    games: section("19th Hole games"),
    settle: section("Settle the tab"),
    share: section("Invite your group"),
    finish: h("section", { class: "sheet" }),
  };
  screen(
    h("div", { class: "row" }, h("button", { type: "button", class: "btn btn-quiet", onclick: () => { history.pushState(null, "", "/"); route(); } }, "Back to home")),
    h("div", { class: "cols" }, h("div", { class: "col" }, parts.banner, parts.board, parts.card), h("div", { class: "col" }, parts.games, parts.settle, parts.share, parts.finish)));
  outingParts = parts; // after screen(), which clears it
}

function updateOuting() {
  const view = state.view;
  const parts = outingParts;
  if (!view || !parts) return;
  const final = view.outing.status === "final";
  const gamesLocked = final || view.outing.gamesLocked === true;
  const iAmCreator = view.outing.createdByGolferId === state.me.golferId;
  const names = nameMap(view.players);

  fill(parts.banner, h("h1", {}, view.outing.courseName),
    h("div", { class: "meta" }, h("span", { class: "label" }, "Outing code"), h("span", { class: "code-big" }, spacedCode(state.code)),
      h("span", { class: final ? "pill" : "pill open" }, final ? "Finished" : "Open")),
    h("p", { class: "quiet" }, `${view.players.length} ${view.players.length === 1 ? "golfer" : "golfers"}: ${view.players.map((p) => p.name).join(", ")}`));

  // Leaderboard
  const rows = view.leaderboard.map((r) => h("tr", {}, h("td", {}, `${r.isTied ? "T" : ""}${r.rank}`), h("td", {}, r.name), h("td", { class: "num" }, r.thru),
    h("td", { class: "num" }, r.thru ? r.grossStrokes : "-"), h("td", { class: "num" }, r.thru ? formatToPar(r.toPar) : "-")));
  fill(parts.board, h("h2", {}, "Leaderboard"), h("p", { class: "quiet small" }, SCORING_BASIS_LABEL),
    h("div", { class: "scroll" }, h("table", { class: "board" }, h("thead", {}, h("tr", {}, h("th", {}, "Pos"), h("th", {}, "Golfer"), h("th", { class: "num" }, "Thru"), h("th", { class: "num" }, "Gross"), h("th", { class: "num" }, "To par"))), h("tbody", {}, rows))));

  // Scorecard
  const grid = scoreGrid(view.scores);
  const sum = (id, from, to) => {
    let total = 0;
    let n = 0;
    for (let hole = from; hole <= to; hole++) {
      const s = grid.get(id)?.get(hole);
      if (s !== undefined) {
        total += s;
        n++;
      }
    }
    return n ? String(total) : "-";
  };
  const cell = (p, hole) => {
    const s = grid.get(p.golferId)?.get(hole);
    if (!final && canEnterScore(state.me.golferId, view.outing.createdByGolferId, p.golferId)) {
      return h("td", {}, h("button", { type: "button", class: s === undefined ? "cell empty" : "cell", "aria-label": `${p.name}, hole ${hole}${s === undefined ? ", no score yet" : `, ${s} strokes`}`, onclick: () => openScoreSheet(p, hole, s) }, s === undefined ? "-" : String(s)));
    }
    return h("td", {}, h("span", { class: "cell-static" }, s === undefined ? "-" : String(s)));
  };
  const subRow = (label, from, to) => h("tr", { class: "sub" }, h("td", {}, label), view.players.map((p) => h("td", {}, sum(p.golferId, from, to))));
  const body = [];
  for (let hole = 1; hole <= 18; hole++) {
    body.push(h("tr", {}, h("th", { scope: "row" }, String(hole)), view.players.map((p) => cell(p, hole))));
    if (hole === 9) body.push(subRow("Out", 1, 9));
    if (hole === 18) body.push(subRow("In", 10, 18), subRow("Total", 1, 18));
  }
  fill(parts.card, h("h2", {}, "Scorecard"),
    h("p", { class: "quiet small" }, final ? "This outing is finished, so scores are locked." : iAmCreator ? "Tap a score to enter or change it. As the person who started the outing you can enter for anyone." : "Tap one of your scores to enter or change it."),
    h("div", { class: "scroll" }, h("table", { class: "card" }, h("thead", {}, h("tr", {}, h("th", {}, "Hole"), view.players.map((p) => h("th", { class: "player", scope: "col", title: p.name }, p.name)))), h("tbody", {}, body))));

  updateGames({ final, locked: gamesLocked, editable: !gamesLocked && iAmCreator });

  // Settle the tab
  const settlement = view.settlement;
  const nets = settlement.netCents.map((n) => h("li", {}, h("span", {}, names.get(n.golferId) ?? "A golfer"), h("span", { class: n.netCents > 0 ? "pos" : n.netCents < 0 ? "neg" : "" }, formatCents(n.netCents, { sign: true }))));
  const sentences = transferSentences(settlement.transfers, names);
  fill(parts.settle, h("h2", {}, "Settle the tab"), h("p", { class: "quiet small" }, SCORING_BASIS_LABEL),
    settlement.fromSnapshot ? h("p", { class: "quiet" }, "These are the final amounts, saved when the outing finished.") : null,
    h("ul", { class: "nets" }, nets),
    h("h3", {}, "Who pays whom"),
    sentences.length ? h("ul", { class: "transfers" }, sentences.map((s) => h("li", {}, s))) : h("p", { class: "quiet" }, "Nobody owes anything right now."));

  updateShare();

  fill(parts.finish);
  parts.finish.hidden = final || !iAmCreator;
  if (!final && iAmCreator) {
    fill(parts.finish, h("h2", {}, "Finish the outing"), h("p", { class: "quiet" }, "Locks the scores and games and saves the tab. Only you can do this."),
      h("div", { class: "row" }, h("button", { type: "button", class: "btn btn-primary", onclick: () => finishOuting([]) }, "Finish outing")));
  }
}

/** Updates the drafts in place: the form's input handlers hold on to the draft objects. */
function adoptDrafts(next) {
  for (const g of GAMES) Object.assign(state.drafts[g.kind], next[g.kind]);
}

function resetDrafts(games) {
  state.drafts = draftsFromGames(games);
  state.draftBase = draftsFromGames(games);
  state.conflicts = [];
  state.latestGames = { games: state.view.games, version: state.view.gamesVersion };
  state.draftVersion = state.view.gamesVersion;
}

/** Puts the draft values into the inputs that are on screen, leaving a field alone when it already shows the value. */
function syncGameInputs() {
  const form = outingParts.games;
  for (const g of GAMES) {
    const d = state.drafts[g.kind];
    for (const input of form.querySelectorAll(`[data-game="${g.kind}"]`)) {
      const field = input.dataset.field;
      if (input.type === "checkbox") {
        if (input.checked !== d[field]) input.checked = d[field];
      } else if (input.value !== d[field]) {
        input.value = d[field];
      }
    }
  }
}

/** Shows what someone else changed in a game the golfer has unsaved edits for, and asks which values to keep. */
function renderConflicts() {
  const box = outingParts.games.querySelector("[data-conflicts]");
  if (!box) return;
  if (!state.conflicts.length) {
    box.hidden = true;
    box.replaceChildren();
    return;
  }
  const choose = (choice) => {
    const r = resolveGameConflicts(state.draftBase, state.drafts, draftsFromGames(state.latestGames.games), choice);
    adoptDrafts(r.drafts);
    state.draftBase = r.base;
    state.draftVersion = state.latestGames.version; // the golfer has now seen, and chosen against, these settings
    state.conflicts = [];
    syncGameInputs();
    renderConflicts();
  };
  box.hidden = false;
  box.replaceChildren(
    h("p", { class: "error-text", role: "alert" }, "Someone changed the stakes while you were editing. Choose which values to keep before saving."),
    h("ul", {}, state.conflicts.map((c) => h("li", {}, c.sentence))),
    h("div", { class: "row" },
      h("button", { type: "button", class: "btn btn-secondary", onclick: () => choose("mine") }, "Keep my edits"),
      h("button", { type: "button", class: "btn btn-primary", onclick: () => choose("theirs") }, "Use theirs")));
}

function updateGames(control) {
  const parts = outingParts;
  const plan = gamesFormPlan({ final: control.final, locked: control.locked, dirty: state.gamesDirty, focused: parts.games.contains(document.activeElement) });
  if (plan.action === "keep-edits") {
    // Keep what a golfer is typing, but show what the server says about each game and what someone else changed.
    state.latestGames = { games: state.view.games, version: state.view.gamesVersion };
    const r = reconcileGameDrafts(state.draftBase, state.drafts, draftsFromGames(state.view.games));
    adoptDrafts(r.drafts);
    state.draftBase = r.base;
    state.conflicts = r.conflicts;
    if (!r.conflicts.length) state.draftVersion = state.view.gamesVersion;
    syncGameInputs();
    renderConflicts();
    for (const g of GAMES) {
      const line = gameStatusLine(state.view.settlement.games.find((x) => x.gameKind === g.kind), state.drafts[g.kind].enabled);
      const el = parts.games.querySelector(`[data-status="${g.kind}"]`);
      if (el) {
        el.className = line.className;
        el.textContent = line.text;
      }
    }
    return;
  }
  if (plan.action === "discard-edits") {
    state.gamesDirty = false;
    notify(control.final
      ? "This outing was finished, so the games are locked. Your unsaved changes to the games were not saved."
      : "The first score locked the games. Your unsaved changes to the games were not saved.");
  }
  resetDrafts(state.view.games);
  drawGames(control);
}

function drawGames(control) {
  const parts = outingParts;
  const view = state.view;
  const disabled = !control.editable;
  const err = h("p", { class: "error-text", role: "alert", hidden: true });
  const dirty = () => { state.gamesDirty = true; };
  const items = GAMES.map((g) => {
    const d = state.drafts[g.kind];
    const st = view.settlement.games.find((x) => x.gameKind === g.kind);
    const line = gameStatusLine(st, d.enabled);
    const stakeId = `stake-${g.kind}`;
    const stake = h("input", { id: stakeId, class: "stake", type: "text", inputmode: "decimal", autocomplete: "off", "data-game": g.kind, "data-field": "stake", value: d.stake, placeholder: "0", disabled, oninput: (e) => { d.stake = e.target.value; e.target.removeAttribute("aria-invalid"); dirty(); } });
    return h("div", { class: "game" },
      h("label", { class: "toggle" }, h("input", { type: "checkbox", role: "switch", "data-game": g.kind, "data-field": "enabled", checked: d.enabled, disabled, onchange: (e) => { d.enabled = e.target.checked; dirty(); } }), g.label),
      h("p", { class: "quiet small" }, g.blurb),
      h("div", { class: "game-fields" },
        h("div", { class: "field" }, h("label", { for: stakeId }, "Stake in dollars"), h("div", { class: "stake-wrap" }, h("span", {}, "$"), stake)),
        g.kind === "skins" ? h("label", { class: "check" }, h("input", { type: "checkbox", "data-game": g.kind, "data-field": "skinsCarryover", checked: d.skinsCarryover, disabled, onchange: (e) => { d.skinsCarryover = e.target.checked; dirty(); } }), "Carryover") : null,
        g.kind === "nassau" ? h("label", { class: "check" }, h("input", { type: "checkbox", "data-game": g.kind, "data-field": "nassauAutoPress", checked: d.nassauAutoPress, disabled, onchange: (e) => { d.nassauAutoPress = e.target.checked; dirty(); } }), "Auto-press") : null),
      h("p", { class: line.className, "data-status": g.kind }, line.text));
  });
  const save = h("button", { type: "submit", class: "btn btn-primary", disabled: control.final }, "Save games");
  const form = h("form", { class: "games", novalidate: true, onsubmit: async (e) => {
    e.preventDefault();
    if (state.conflicts.length) {
      err.textContent = "Someone changed the stakes. Choose Keep my edits or Use theirs first.";
      err.hidden = false;
      return;
    }
    const req = gamesRequest(state.drafts, state.draftVersion);
    if (!req.ok) {
      err.textContent = req.message;
      err.hidden = false;
      form.querySelector(`#stake-${req.kind}`)?.setAttribute("aria-invalid", "true");
      form.querySelector(`#stake-${req.kind}`)?.focus();
      return;
    }
    err.hidden = true;
    save.disabled = true;
    const code = state.code;
    const ticket = outingTicket();
    try {
      const r = await api("PUT", `/outings/${code}/games`, req.body);
      if (!canApplyOutingResponse(ticket, r)) return;
      state.gamesDirty = false;
      applyWrite(r.data);
      resetDrafts(state.view.games);
      drawGames(control); // the form kept focus, so applyView left it alone; show what the server now holds
      notify("Games saved.", true);
    } catch (ex) {
      if (!outingGuard.isCurrent(ticket, state.code)) return;
      save.disabled = false;
      if (ex.status === 409 && ex.code === "games_locked") {
        viewClock.wrote();
        if (Array.isArray(ex.games)) {
          state.view = {
            ...state.view,
            outing: { ...state.view.outing, gamesLocked: true },
            games: ex.games,
            ...(ex.gamesVersion ? { gamesVersion: ex.gamesVersion } : {}),
          };
          resetDrafts(state.view.games);
        }
        state.gamesDirty = false;
        drawGames({ final: control.final, locked: true, editable: false });
        err.textContent = ex.message;
        err.hidden = false;
        return;
      }
      if (ex.status === 409 && ex.code === "games_changed" && Array.isArray(ex.games)) {
        // Someone saved after the settings this draft is based on. Nothing was saved; show the same choice a poll would.
        viewClock.wrote(); // a poll that started before this refusal holds older games than the golfer has now seen
        state.latestGames = { games: ex.games, version: ex.gamesVersion };
        const r = reconcileRefusedSave(state.draftBase, state.drafts, ex.games, ex.gamesVersion);
        adoptDrafts(r.drafts);
        state.draftBase = r.base;
        state.conflicts = r.conflicts;
        state.draftVersion = r.version;
        syncGameInputs();
        renderConflicts();
        err.textContent = r.conflicts.length
          ? "Someone changed the stakes. Nothing was saved. Choose Keep my edits or Use theirs first."
          : "Someone else saved changes to the games at the same moment. Nothing was saved. Check the values and save again.";
        err.hidden = false;
        return;
      }
      err.textContent = ex.message;
      err.hidden = false;
    }
  } }, h("div", { "data-conflicts": "", class: "conflicts", hidden: true }), items, err, h("div", { class: "row" }, save));
  const creatorName = view.players.find((p) => p.golferId === view.outing.createdByGolferId)?.name ?? "the person who started the outing";
  const rule = control.final
    ? "This outing is finished, so the games and scores are locked."
    : control.locked
      ? "Games locked when the first score was posted. The terms stay visible here."
      : control.editable
        ? "Set the games before the first score. The first score locks them."
        : `Only ${creatorName} can change the games, and only before the first score.`;
  fill(parts.games, h("h2", {}, "19th Hole games"), h("p", { class: "quiet small" }, `${SCORING_BASIS_LABEL}. Stakes are in dollars, up to $1,000 each.`), h("p", { class: control.locked || control.final ? "quiet small" : "hint" }, rule), form);
  renderConflicts();
}

function updateShare() {
  const parts = outingParts;
  const link = joinLink(location.origin, state.code);
  const input = h("input", { id: "share-link", class: "link-input", type: "text", readonly: true, value: link, "aria-label": "Join link", onfocus: (e) => e.target.select() });
  const msg = h("p", { class: "hint", role: "status" });
  const copy = h("button", { type: "button", class: "btn btn-secondary", onclick: async () => {
    try {
      await navigator.clipboard.writeText(link);
      msg.textContent = "Link copied.";
    } catch {
      input.focus();
      input.select();
      msg.textContent = "Press and hold the link to copy it.";
    }
  } }, "Copy link");
  const buttons = [copy];
  if (typeof navigator.share === "function") {
    buttons.push(h("button", { type: "button", class: "btn btn-primary", onclick: () => navigator.share({ title: "Spokane 19th Hole", text: `Join my outing at ${state.view.outing.courseName}`, url: link }).catch(() => undefined) }, "Share"));
  }
  fill(parts.share, h("h2", {}, "Invite your group"), h("p", { class: "quiet" }, "Friends can scan this code or open the link on any phone. No app to install."),
    qrSvg(link), h("div", { class: "field" }, h("label", { for: "share-link" }, "Join link"), input), h("div", { class: "row" }, buttons), msg);
}

function qrSvg(text) {
  const { modules } = encodeQr(text);
  const { d, viewBox } = qrPath(modules, 4);
  // The only innerHTML in the client: markup made here from numbers and path commands, never from server text. The HTML
  // parser puts <svg> in the right namespace by itself.
  const holder = document.createElement("div");
  holder.innerHTML = `<svg class="qr" viewBox="${viewBox}" role="img" aria-label="QR code that opens the join link" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="#ffffff"/><path d="${d}" fill="#1a1a1a"/></svg>`;
  return holder.firstElementChild;
}

// ---- writes ---------------------------------------------------------------------------------------------------------
function applyWrite(view) {
  viewClock.wrote(); // a poll that started before this write now holds older data than the golfer has seen
  applyView(view);
}

function applyView(view) {
  state.view = view;
  updateOuting();
}

function openScoreSheet(player, hole, current) {
  const dlg = $("score-dialog");
  $("score-title").textContent = `${player.name}, hole ${hole}`;
  const grid = $("stroke-grid");
  fill(grid, Array.from({ length: 20 }, (_, i) => i + 1).map((n) => h("button", { type: "button", class: "btn", "aria-pressed": String(n === current), onclick: async () => {
    dlg.close();
    if (n === current) return;
    const code = state.code;
    const ticket = outingTicket();
    try {
      const r = await api("PUT", `/outings/${code}/scores`, { hole, strokes: n, golferId: player.golferId });
      if (!canApplyOutingResponse(ticket, r)) return;
      clearNotice();
      applyWrite(r.data);
    } catch (ex) {
      if (outingGuard.isCurrent(ticket, state.code)) notify(ex.message);
    }
  } }, String(n))));
  const clear = $("score-clear");
  clear.hidden = current === undefined;
  clear.onclick = async () => {
    dlg.close();
    const yes = await confirmDialog({
      title: `Clear ${player.name}'s hole ${hole}?`,
      body: h("p", {}, "The score stops counting right away. The change is recorded in the outing's score history."),
      ok: "Clear score",
    });
    if (!yes) return;
    const code = state.code;
    const ticket = outingTicket();
    try {
      const r = await api("DELETE", `/outings/${code}/scores`, { hole, golferId: player.golferId });
      if (!canApplyOutingResponse(ticket, r)) return;
      clearNotice();
      applyWrite(r.data);
      notify("Score cleared.", true);
    } catch (ex) {
      if (outingGuard.isCurrent(ticket, state.code)) notify(ex.message);
    }
  };
  dlg.showModal();
  grid.querySelector('[aria-pressed="true"]')?.focus();
}

function confirmDialog({ title, body, ok }) {
  return new Promise((resolve) => {
    const dlg = $("confirm-dialog");
    $("confirm-title").textContent = title;
    fill($("confirm-body"), body);
    $("confirm-ok").textContent = ok;
    const done = (yes) => {
      $("confirm-ok").onclick = null;
      $("confirm-cancel").onclick = null;
      dlg.onclose = null;
      if (dlg.open) dlg.close();
      resolve(yes);
    };
    $("confirm-ok").onclick = () => done(true);
    $("confirm-cancel").onclick = () => done(false);
    dlg.onclose = () => done(false);
    dlg.showModal();
  });
}

async function finishOuting(voidGames) {
  if (!voidGames.length && !(await confirmDialog({ title: "Finish this outing?", body: h("p", {}, "Scores and games lock and the tab is saved. This cannot be undone."), ok: "Finish outing" }))) return;
  const code = state.code;
  const ticket = outingTicket();
  try {
    const r = await api("POST", `/outings/${code}/finalize`, voidGames.length ? { voidGames } : {});
    if (!canApplyOutingResponse(ticket, r)) return;
    clearNotice();
    applyWrite(r.data);
    notify("The outing is finished and the tab is saved.", true);
  } catch (ex) {
    if (!outingGuard.isCurrent(ticket, state.code)) return;
    if (ex.code === "unresolved_games" && Array.isArray(ex.games) && ex.games.length) {
      const list = h("ul", { class: "transfers" }, ex.games.map((g) => h("li", {}, `${gameLabel(g.gameKind)}: ${statusWords(g.status)}${g.message ? `. ${g.message}` : ""}`)));
      const yes = await confirmDialog({ title: "Some games are not finished", body: [h("p", {}, "These games cannot settle yet:"), list, h("p", {}, "You can go back and finish them, or void them. A voided game pays nothing.")], ok: "Void them and finish" });
      if (yes) await finishOuting(ex.games.map((g) => g.gameKind));
      return;
    }
    notify(ex.message);
  }
}

// ---- polling --------------------------------------------------------------------------------------------------------
async function refresh() {
  if (!state.code || !outingParts) return;
  const code = state.code;
  const ticket = viewClock.begin();
  const outing = outingTicket();
  try {
    const r = await api("GET", `/outings/${code}`);
    if (viewClock.isCurrent(ticket) && outingParts && canApplyOutingResponse(outing, r)) applyView(r.data);
  } catch (ex) {
    if (outingGuard.isCurrent(outing, state.code) && ex.code !== "offline" && ex.status !== 401) notify(ex.message);
  }
}
function startPolling() {
  stopPolling();
  pollTimer = setInterval(() => {
    if (document.visibilityState === "visible") refresh();
  }, POLL_MS);
}
function stopPolling() {
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = null;
}

// ---- start up -------------------------------------------------------------------------------------------------------
async function route() {
  const r = routeFromPath(location.pathname);
  if (!state.token || !state.me) return showAuth();
  if (r.kind === "join") {
    if (r.code) return enterOuting(r.code);
    return showHome("That link does not contain a valid outing code. Check it, or type the code below.");
  }
  return showHome();
}

async function boot() {
  const r = routeFromPath(location.pathname);
  if (r.kind === "join" && r.code) state.pendingCode = r.code;
  if (state.token) {
    try {
      state.me = (await api("GET", "/auth/me")).data;
    } catch (ex) {
      if (ex.status === 401) return;
      return showOffline();
    }
  }
  await route();
}

$("signout").addEventListener("click", async () => {
  let reached = true;
  try {
    await api("POST", "/auth/logout");
  } catch (ex) {
    reached = ex.status === 401;
  }
  clearSession();
  history.replaceState(null, "", "/");
  showAuth(reached ? "You are signed out." : "You are signed out on this phone. We could not reach the server to end the session there; it will expire on its own.");
});
$("brand").addEventListener("click", (e) => {
  if (!state.me) return;
  e.preventDefault();
  history.pushState(null, "", "/");
  route();
});
$("score-cancel").addEventListener("click", () => $("score-dialog").close());
window.addEventListener("popstate", () => route());
window.addEventListener("online", () => {
  setOnline(true);
  if (outingParts) refresh();
});
window.addEventListener("offline", () => setOnline(false));
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") refresh();
});
if (!navigator.onLine) setOnline(false);
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => undefined);
boot();
