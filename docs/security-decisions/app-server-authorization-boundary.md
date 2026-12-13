# Security decision: the app server is the authorization boundary (tenant and golfer context)

Status: accepted by the CTO at STD-63 round 1 (2026-12-13), with the conditions below. Applies to `server/` and
`db/migrations/0001` to `0004`.

## Decision

The API server sets `app.tenant_id` and `app.golfer_id` itself, for each request, as the one trusted server-side database
role (`spokane_golf_app`, reached through a plain LOGIN role that is a member of it). Row level security policies, the
pre-auth lookups (`auth_account_for_login`, `auth_resolve_session`) and the finalize functions (`lock_outing_for_finalize`,
`finalize_outing`) all read that context.

**The application server is the authorization boundary.** It decides who the caller is (verified bearer session) and which
tenant it serves (`SPOKANE_TENANT_ID`) before it sets the context. The database then enforces that context on every
statement.

## What row level security does and does not give us here

- It **catches omitted filters and application bugs**: a query that forgets `WHERE golfer_id = ...`, or a request with no
  signed-in golfer, returns no rows and writes nothing.
- It does **not** defend against a compromised database credential, arbitrary SQL injection, or a bug in the code that sets
  the context. Anyone who can run SQL as the app role can `set_config('app.tenant_id', ...)` and
  `set_config('app.golfer_id', ...)` to any tenant or golfer, so RLS then lets them act as that identity. A `SECURITY DEFINER`
  function that reads those settings does not change this: the same role can overwrite them. Likewise
  `auth_account_for_login` can return a chosen tenant's password hash to a caller that chose that tenant.
- Separate per-tenant credentials, or a separate pre-auth role the runtime role cannot assume, would narrow this. They are
  **not required now**. Revisit before any multi-tenant production launch (see `server/README.md`, "CTO decision items").

## Conditions (each one is enforced or tested)

1. **Transaction-local context only.** The context is set with `set_config(..., true)` and the role with `SET LOCAL ROLE`,
   inside the request's own transaction, in one place (`server/src/db.ts`, `withTx`). Nothing sets it at session level.
   Tests: `unit.sqlsafety.test.ts` ("request context is set only inside the request transaction ...") and
   `integration.finalize.test.ts` ("a reused pooled connection carries no tenant, golfer or role from the previous request").
2. **Pool reuse does not leak context.** Proven on a one-connection pool: after COMMIT, after a failed request, and after an
   aborted statement, the same backend reports an empty tenant and golfer and its login role again. Tests: the same pool-reuse
   test and "two alternating tenants and golfers on one pooled connection never see each other's rows".
3. **Parameterized SQL only.** Every value reaches Postgres as a `$n` parameter. The only interpolation allowed into SQL text
   is the fixed schema-name constant `S = "spokane_golf"`. Test: `unit.sqlsafety.test.ts` ("every query is a literal ...").
4. **Restrict the credential.** The server refuses to start as a superuser, a BYPASSRLS role, or a table owner
   (`assertSafeRole`, tested at "startup role check"). The database should listen only to the API host, and the credential
   lives in the deploy secret store, never in the repo, a log or a chat.
5. **The app role cannot write settlements directly** (0004). The only way to store a settlement snapshot, its lines and to
   close an outing is `finalize_outing`, which authorizes first, locks the outing row, and does it in one transaction.

## What this decision does not cover

`finalize_outing` checks structure (one line per player and enabled game, nothing for a non-player, each game sums to zero
cents, snapshot required before `final`). It does not recompute the split arithmetic; the API computes it and the outing's
creator vouches for it, as before.
