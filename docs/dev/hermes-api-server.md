# Hermes API Server — wire reference

The server-side contract this client codes against: endpoints, request/response
shapes, error envelopes, streaming framing, and observed behavior. Captured here
so future sessions don't re-fetch and re-probe.

**Scope vs. `DESIGN.md`.** This file describes **what the server does on the
wire**. `DESIGN.md` describes **how the client wraps it** (resource methods,
entity classes, return values). Wire facts live *here* and are cross-referenced
from `DESIGN.md`; don't duplicate them back.

**Sources & confidence.** Unless a statement is marked **(unverified)** or
**(source-derived)**, it was confirmed by live probing of the `hermes-test`
profile via `toys gateway`. **(source-derived)** means it was read from the
gateway source (`gateway/platforms/api_server*.py`, `cron/`, `approval/`) but
not exercised live.
- Published docs: <https://hermes-agent.nousresearch.com/docs/user-guide/features/api-server> (snapshot 2026-05-20; thin — endpoints + prose, almost no field schemas).
- **Last full reverification: 2026-12-06** against Hermes Agent **v0.23.6**
  (`hermes-test` running `claude-sonnet-5-5` via the `anthropic` provider). The
  previous verification (2026-05-25) predates a large server refactor: the
  **session-authority** path now handles every `/v1/runs` call, chat/Responses
  idempotency is durable, and the approval protocol changed. Anything carried
  over from the old reference has been re-checked.
- The **sessions, session chat, skills, toolsets and model options** sections
  were captured on **2026-12-17**, also against v0.23.6.
- **Updated for Hermes Agent v1.0.8 on 2026-12-21** (`hermes-test` running
  `claude-sonnet-5-6`). The v0.23.6 → v1.0.8 changes were read from a source
  diff of the API-server modules (`gateway/platforms/api_server*.py`); the
  approval, cron and session-storage code behind them was only checked where it
  reaches the wire. The changes were then probed live, apart from those still
  marked **(v1.0, source-derived)**. The older material was spot-checked, not
  fully reverified: discovery, health, error envelopes, job schedules, session
  CRUD, and one trivial turn per create endpoint. See Changes in v1.0.
- **Prior-context fields are verified by token accounting**, not content recall:
  the gateway's persistent memory leaks facts across runs regardless of chaining,
  so "did it remember X?" is unreliable; a loaded context instead shows up as a
  rise in `usage.input_tokens` over the trivial-run baseline (~15540 on this
  profile as of 2026-12-06 — profile/model-specific, so compare deltas, not
  absolutes).

### Changes in v1.0

What changed on the wire between v0.23.6 and v1.0.8. No
route, field or event was found to be removed, and the capabilities, models,
health, skills and toolsets handlers are identical, so `/v1/capabilities`
**advertises none of this**. The sections named here hold the details.

| Area | Change |
|------|--------|
| Sessions › Messages | New `GET /api/sessions/{id}/messages/{message_id}`; new `tool_preview_chars` and `before_cursor` params; `has_more` / `next_cursor` on latest-order pages; `content_truncated` / `content_bytes` / `content_chars` on shortened rows. |
| Session chat stream | `tool.*` events carry `tool_call_id`. |
| Chat stream | A client disconnect now stops the turn, so its `Idempotency-Key` then replays a cancelled result. |
| Chat, Responses | `input_audio` content parts on user messages, when the model takes audio natively. (`/v1/runs` doesn't check the model.) |
| Approvals | Prompts carry `created_at` / `deadline_at`, plus `remaining_s` in the run poll. A gated command in a turn nobody can answer resolves at once from `approvals.unattended_mode` (default `deny`). |
| Model selection | `persistent` reasoning effort. |
| Jobs | `last_run_silent`; offset-less timestamps use the job's `timezone`. |
| Model options | More per-model `capabilities` keys, `usage` shapes, `aliases` on built-in rows, and `reauth_required` rows. |
| Session key header | `X-Hermes-Session-Key` → `403` unless the request used `API_SERVER_KEY`. |

---

## Server basics

### Overview & enabling

The API server exposes hermes-agent as an **OpenAI-compatible HTTP endpoint**:
any frontend that speaks the OpenAI format can use it as a backend. Listens on
`http://127.0.0.1:8642` by default. Enable it in the profile's `.env` /
`config.yaml`:

```
API_SERVER_ENABLED=true
API_SERVER_KEY=<at least 16 chars, not a placeholder>
API_SERVER_CORS_ORIGINS=http://localhost:3000  # optional
```

The agent runs **server-side**: per `/v1/capabilities`, the runtime is
`server_agent` mode with `tool_execution: server` — the server builds a
server-side Hermes agent and executes tools on the API-server host. So
`chat`/`responses`/`runs` make real LLM calls (latency, cost); discovery and
health are cheap and offline-friendly.

### One gateway per host (operational)

As of v0.23, Hermes runs **one gateway per host**, launched from the `default`
profile, which serves other profiles via multiplexing under a `/p/<profile>/`
path prefix (`gateway.multiplex_profiles`; every route is mirrored there).
`hermes -p <non-default-profile> gateway run` **refuses to start** ("Profile
'hermes-test' does not get a gateway of its own") unless given **`--force`**,
which starts a standalone gateway serving only that profile. `toys gateway start
--force` passes it through. A standalone gateway also refuses if another gateway
already owns the host.

### Authentication

- Bearer token via `Authorization: Bearer <token>`; configured server-side as
  `API_SERVER_KEY`.
- **The key is mandatory, even on loopback** (source-derived): the server
  refuses to start without one, or with a placeholder or one shorter than 16
  chars (fatal, non-retryable `api_server_key_invalid`). So every reachable
  server requires auth, and `/v1/capabilities` reports `auth.required: true`.
- Missing/invalid token → `401` with `type: "gateway_auth_error"`, `code:
  "gateway_auth_failed"` (see Error model). The old `invalid_api_key` code is gone.

### Configuration variables (server-side env)

These are server settings, not client config, but they pin the defaults the
client must match (port 8642, bearer auth, advertised model name). Values in
`config.yaml` under `platforms.api_server` take precedence over the env vars
(source-derived).

| Variable | Default | Purpose |
|----------|---------|---------|
| `API_SERVER_ENABLED` | false | Enable the server |
| `API_SERVER_PORT` | 8642 | HTTP port |
| `API_SERVER_HOST` | 127.0.0.1 | Bind address |
| `API_SERVER_KEY` | (none — required) | Bearer token (≥ 16 chars) |
| `API_SERVER_CORS_ORIGINS` | (none) | Browser origin allowlist (`*` accepted) |
| `API_SERVER_MODEL_NAME` | (profile name) | Advertised model name |

Other server knobs that affect the wire (config.yaml, source-derived):
`model_routes` (extra advertised model aliases), `direct_model_requests`
(default false; honor a bare `model`), `tool_progress_events` (default true),
`gateway.api_server.max_concurrent_runs`.

---

## Cross-cutting conventions

### Error model

Non-2xx responses carry **three different envelope shapes** depending on which
layer rejected the request. A client error-mapper must tolerate all three and
**key the error class off HTTP status, not the body**.

**1. `/v1` application errors — nested OpenAI-style JSON.**

```json
{ "error": { "message": "…", "type": "invalid_request_error", "param": null, "code": null } }
```

`message` and `type` are always present. `param` and `code` are present (often
`null`) on most errors but **omitted** on some 400s (e.g. chat's "Missing or
invalid 'messages' field", Responses' "Invalid JSON in request body"). Treat them
as best-effort. Observed cases:

| Status | `type` / `code` | Trigger |
|--------|-----------------|---------|
| `401` | `gateway_auth_error` / `gateway_auth_failed` | Missing or wrong bearer token: `"Invalid gateway API key (API_SERVER_KEY)"`. **No `param` key.** Same envelope on `/api/jobs`. |
| `400` | `invalid_request_error` / `null`/absent | Body validation, e.g. `"Missing 'input' field"`, `"'input' must be a string or array"`, `"Missing or invalid 'messages' field"`, `"Invalid JSON in request body"`, `"Cannot use both 'conversation' and 'previous_response_id'"`, `"'conversation_history' must be an array of message objects"`, `"conversation_history[0] must have 'role' and 'content' fields"`, `"No user message found in input"` (source-derived). |
| `404` | `null` | `GET`/`DELETE /v1/responses/{bad}`: `"Response not found: …"`. |
| `404` | `null` | `POST /v1/responses` with an unknown `previous_response_id`: `"Previous response not found: …"`. |
| `404` | `run_not_found` | Unknown or evicted run on any `/v1/runs/{id}*` route: `"Run not found: …"`. Existence is checked **before** the body. |
| `400` | `invalid_params` | Run approval/clarify with a malformed body or bad `choice` (message is also `"invalid_params"`). |
| `409` | `stale_generation`, `approval_not_pending`, `unknown_execution`, `admission_conflict`, … | Run-control and admission refusals. **Message equals the code.** |
| `409` | `admission_conflict` | Chat/Responses `Idempotency-Key` reused with a different payload. A **streaming chat** conflict is in-band instead (a `200` stream ending in an error chunk; see Idempotency-Key). |
| `409` | `unknown_execution` | Also: a Responses `Idempotency-Key` whose first attempt has an unknown outcome, e.g. after a gateway restart (source-derived). |
| `409` | `idempotency_key_conflict` | `/v1/runs` `Idempotency-Key` reused with a different payload: `"Idempotency-Key was already used with a different request payload"`. |
| `400` | `invalid_idempotency_key` | `/v1/runs` only: `Idempotency-Key` not 1–255 visible ASCII chars. |

Other statuses and codes (source-derived): `413 body_too_large`; `429
rate_limit_exceeded` with `Retry-After: 1` (concurrent-run cap); `503
gateway_draining`, `config_backend_unavailable`, `storage_unavailable`,
`runtime_draining`, `chain_moved` (with `Retry-After`), and `admission_queued`
(with `x-should-retry: false`); `502` (`server_error` / `agent_incomplete`) when
a non-streaming chat turn fails hard (see Chat Completions › Partial and failed
turns).

The **`/api/sessions*`** handlers use this nested envelope too (not the flat
Jobs shape), with a non-null, specific `code` (`session_not_found`,
`session_exists`, `invalid_title`, …; full table in Sessions › Errors). So do
`/v1/skills`, `/v1/toolsets` and `/api/model/options`, whose one error is a
`500` (Model options' `500` is typed `invalid_request_error`, a server quirk).

**`Retry-After` values** (source-derived, `gateway/platforms/api_server*.py`).
Every one of these refuses the request **before admitting it**:

| Status / code | `Retry-After` | Where |
|---------------|---------------|-------|
| `503 gateway_draining` | `1` | Any admitting route while the gateway drains. |
| `429 rate_limit_exceeded` | `1` | Concurrent-run cap. |
| `503 runtime_draining` / `storage_unavailable` / `chain_moved` | `1` | Session-authority store refusals (every 503 from that path except `admission_queued`). |
| `503 profile_parked` | `30` | A delivery routed to a parked profile (platform event dispatch). Envelope `type: "server_error"`. |
| `503` `"gateway unreachable; retry"` / `"hermes is paused (ESTOP)"` | `60` | The cron fire path (`/api/cron/fire`), while the gateway is still starting or is ESTOP-paused. Flat `{error, job_id}` body. |
| `503 admission_queued` | none (`x-should-retry: false`) | Accepted and queued for the next owner, so **not** retryable. |

**2. Jobs business errors — FLAT string JSON.** The `/api/jobs` handlers return
a bare-string envelope — **no `type`/`code`/`param`**:

```json
{ "error": "Job not found" }
```

| Status | Body | Trigger |
|--------|------|---------|
| `400` | `"Invalid job ID format"` | id not 12 hex chars. |
| `404` | `"Job not found"` | well-formed but unknown id (GET / run / etc.). |
| `400` | `"Name is required"` | create with no `name` (validated **first**). |
| `400` | `"Schedule is required"` | create with `name` but no `schedule`. |
| `400` | `"Cron job has nothing to run: the prompt is blank and no script or skill(s) are set. …"` | create (or an update that would empty the payload) with no `prompt` and no skills. A create needs a `prompt` or `skills` (observed 2026-12-16; source: `cron/jobs.py`). |
| `400` | `"Invalid schedule '…'. Use:\n  - Interval: …"` | unparseable `schedule` on create **or PATCH**. Was `500` before v0.23. The message lists the accepted syntaxes. |
| `400` | `"Name must be ≤ 200 characters"`, `"Prompt must be ≤ 5000 characters"`, `"Repeat must be a positive integer"`, `"No valid fields to update"`, `"<Field> must be a string"` | Further validation (source-derived). |
| `500` | redacted exception text | e.g. `/run` on a completed job (source-derived). |

> Jobs **auth** (`401`) is enforced above the jobs handler, so it uses the
> **nested** `gateway_auth_failed` envelope, not the flat shape.

So message extraction must accept **either** a nested `error.message` **or** a
flat string `error`.

**3. Router/framework errors — bare text, not JSON.**

- `404: Not Found` — unrouted path.
- `405: Method Not Allowed` — wrong method on a real route.

Parse defensively and fall back to the raw body for these.

### Streaming transport (SSE framing)

All streaming is Server-Sent Events, but the four streaming endpoints frame
events **differently**, so the client's stream parser must branch by endpoint:

| Endpoint | SSE `event:` line? | Type carried in | Other lines | Terminator |
|----------|--------------------|-----------------|-------------|------------|
| Chat completions | No, except named Hermes frames (`hermes.tool.progress`, `approval.request`; source-derived: `hermes.status`) | n/a — frames are `chat.completion.chunk` objects | `: keepalive` comments (source-derived) | literal `data: [DONE]` |
| Responses | **Yes** — `event: <type>` on every frame (new in v0.23) | also a `type` field in each `data:` payload (+ 0-based `sequence_number`) | `: keepalive` comments (source-derived) | none — stream ends after the terminal event |
| Runs events | No | an `"event"` string field in each `data:` payload | **`id: <seq>`** on every frame; `: open` first, `: stream closed` last, `: keepalive` | none — stream ends after the terminal frame |
| Session chat | **Yes** — `event: <name>` on every frame | the `event:` line only (not repeated in the payload, except on `approval.request`) | 1-based `seq` and `ts` in every payload, **no `id:` lines**; `: keepalive` (source-derived) | **`event: done`** frame, always last |

Per-endpoint event catalogs are in each endpoint's section below.

### Idempotency-Key

`Idempotency-Key` request header for safe retries. Behavior changed
substantially in v0.23: it is now **durable** and honored on **runs** too.

- **Validation:** `/v1/runs` requires 1–255 visible ASCII chars, else `400
  invalid_idempotency_key`. Chat and Responses have no such check: both accepted
  a key with a space in it and ran the turn (all observed on v1.0.8).
- **Scope:** keys are namespaced per (profile, server API key) and per route
  (source-derived), so the same key on chat and on Responses does not collide.

**Chat completions** (`POST /v1/chat/completions`):
- Same key + same payload → **cached result**, no model call (~6 ms vs ~1.5 s).
  The `id` (`chatcmpl-…`) and `created` are **regenerated** on the replay, and
  there is **no replay header**, so a caller cannot detect a cache hit.
- Same key + different payload → **`409 admission_conflict`**. It is no longer
  last-write-wins.
- **Streaming honors the key too** (verified 2026-12-14). Under the session
  authority the key becomes the turn's durable admission id (`request_id`) on
  both paths, so streaming and non-streaming **share one record**:
  - Same key on a repeat stream → a **replayed SSE stream**, no model call
    (~0.2 s vs ~2.5 s). It is a normal-looking stream: a role chunk, **one**
    content chunk with the whole final text (source-derived: a replay fires no
    deltas, so the writer emits the stored final text once), and the final
    chunk with `finish_reason` and the original `usage`, then `[DONE]`. The
    replay emits no `hermes.tool.progress` frames (source-derived). As on the
    non-streaming path, the replay gets a **fresh `id`/`created`** and carries
    no replay header.
  - **Cross-mode replays work both ways:** a non-streaming request replays a
    key first used by a stream (7 ms), and a stream replays a key first used
    non-streaming. Transport mode is **not** part of the identity.
  - **A dropped stream spends its key** (v1.0, observed). The drop cancels the
    turn (see Disconnecting stops the turn), and the same key then replays that
    cancelled result in both modes, with no model call: `200`, empty content
    (for a drop during a tool call),
    `finish_reason: "cancelled"`, the `usage` spent so far, and `hermes:
    {completed: false, partial: false, failed: false, error: null, error_code:
    "agent_error"}`. To run the turn again, send a **new key**. If the turn
    finished before the server noticed the drop, the key replays its normal
    result; if the same key arrives while the turn is still running, it joins
    the turn, which is then not stopped (both source-derived).
  - Same key + different payload on a **stream** is **not a 409**. The stream
    opens with `200` (the admission happens inside it), sends the role chunk,
    and then a final chunk with `finish_reason: "error"`, zero `usage`,
    `error: {"message": "admission_conflict", "type": "AuthorityRefusal"}`, and
    `hermes: {completed: true, partial: false, failed: true, error:
    "admission_conflict", error_code: "agent_error"}`, then `[DONE]`.
- The `stream`-inclusive fingerprint list in the source (`model, provider,
  model_options, messages, tools, tool_choice, stream,
  hermes_notification_category`) applies only to the pre-session-authority
  in-memory cache, which v0.23 does not use. Under the authority, the identity
  is the admission payload (messages, settings, relay `metadata`; source-derived).

**Responses** (`POST /v1/responses`):
- Same key + same payload → the **identical stored response** (same `id`, same
  `created_at`) with no model call (~3 ms). Streaming and non-streaming **share
  one record**: a streaming request with a key already used non-streaming
  replays the recorded response as SSE frames (same id).
- Same key + different payload → **`409 admission_conflict`**, on streams
  too: the key is checked **before** the SSE response opens (source-derived),
  unlike Chat.
- Same key while the first attempt is **still running** → the retry **joins that
  turn** and returns its result (observed on v1.0.8; v0.23.6 has the same code).
- Same key after a **dropped stream** → the **full answer**, whether the turn is
  still running or has finished, with no second run (observed on v1.0.8, stream
  to stream). It keeps the response id and replaces the stored `incomplete` body
  with the `completed` one. The retried stream had only `response.created` and
  `response.completed`, with no deltas.
- Same key when the first attempt's outcome is **unknown** (e.g. the gateway
  restarted mid-turn) → **`409 unknown_execution`**. The server never re-runs a
  request that may already have executed (source-derived).
- A keyed response's `message` output item carries an `id` (`msg_…`); unkeyed
  ones don't (see Representation differences).
- A key stays spent even after the response is deleted or evicted
  (source-derived). Fingerprint fields: `input, instructions,
  previous_response_id, conversation, conversation_history, model, provider,
  model_options, tools`, plus `truncation` if sent.
- Still no replay header or body marker.

**Runs** (`POST /v1/runs`) — advertised as `features.runs_idempotency:
{supported: true, durable: true, retention_seconds: 86400}`:
- Same key + same body → **`202`** with the **original** `run_id`, its
  **current** status, `"replayed": true`, and response header
  **`Idempotency-Replayed: true`**. This is the one endpoint with a replay signal.
- Same key + different body → **`409 idempotency_key_conflict`**.
- Stored in sqlite (`runs_idempotency.db`), so it survives restarts; retention
  24 h. A key whose admission was refused is forgotten (source-derived).

**Jobs:** every `/api/jobs` mutation ignores the header (source-derived).

**Session chat** (`POST /api/sessions/{id}/chat[/stream]`): **ignores the
header.** The same key and body sent twice ran two model turns. Neither handler
reads it; the admission id is a random UUID (sync) or the stream's `run_id`
(source-derived). The session CRUD routes ignore it too (source-derived).

### Session & memory headers

Two optional request headers, advertised in `/v1/capabilities`
(`session_continuity_header` / `session_key_header`). Both are **independent**.

| Header | Meaning |
|--------|---------|
| `X-Hermes-Session-Id` | Continues an existing short-term transcript. On chat, history is loaded from `state.db` for that id instead of from the request body. |
| `X-Hermes-Session-Key` | Stable per-channel identifier that names a **conversation** and scopes **long-term memory** across transcripts. Max **256** chars. |

Validation (source-derived): control chars (`\r`/`\n`/`\0`) → `400` (`"Invalid
session ID"` / `"Invalid session key"`); over-length → `400` (`"Session ID too
long"` / `"Session key too long"`). A session key also needs a request
authenticated with `API_SERVER_KEY` itself, else `403` (`"X-Hermes-Session-Key
requires API key authentication (API_SERVER_KEY)."`). Only a room-member grant
on `/v1/runs` can reach that, so a bearer-key client never sees it (v1.0,
source-derived).

Request/response behavior:

- **`POST /v1/chat/completions`** honors **both** on the request. With no
  `X-Hermes-Session-Id`, the server derives a stable id `api-<16 hex>` from a
  fingerprint of (system prompt + first user message), so consecutive turns of
  one frontend conversation map to one session.
- **`POST /v1/responses`** chains via `previous_response_id`/`conversation`.
  `X-Hermes-Session-Id` has no request-side effect, but **`X-Hermes-Session-Key`
  is now honored** — it selects or binds the declared conversation's session
  (source-derived).
- **`POST /v1/runs`**: an `X-Hermes-Session-Key` selects that conversation's
  session when no `session_id` is given, and is echoed on the response
  (source-derived).
- **`POST /api/sessions/{id}/chat[/stream]`**: the path id is the session, so
  `X-Hermes-Session-Id` is ignored (source-derived). `X-Hermes-Session-Key` is
  validated and echoed, and passed to the agent for memory scope, but does
  **not** select or bind a session (echo verified; the rest source-derived).
- **Chat and Responses** return the headers on the response (including SSE):
  `X-Hermes-Session-Id` is **always present** (server-generated when none was
  sent; a UUID or `response-<hex>` on Responses); `X-Hermes-Session-Key` comes
  back **only when one was sent**. Header-name casing varies (`X-Hermes-Session-ID`
  on SSE responses), so match case-insensitively.
- **`GET /v1/responses/{id}`** returns **neither**.

The id in `X-Hermes-Session-Id`, a run's `session_id`, and a Responses chain's
session are all rows of one sessions table, the same rows `/api/sessions*`
manages. See Sessions › Sessions and the other surfaces.

### Security & CORS headers

- Security response headers on every response: `X-Content-Type-Options:
  nosniff`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY`,
  `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`,
  `Strict-Transport-Security: max-age=31536000; includeSubDomains`,
  `Permissions-Policy: camera=(), microphone=(), geolocation=()`,
  `X-XSS-Protection: 0`.
- CORS is **disabled by default** (`features.cors: false`); origins must be
  explicitly allowlisted (`API_SERVER_CORS_ORIGINS`). Source-derived details:
  allowed request headers are `Authorization, Content-Type, Idempotency-Key,
  X-Hermes-Session-Id` (**not** `X-Hermes-Session-Key`); allowed methods `GET,
  POST, DELETE, OPTIONS` (no `PATCH`, so a browser can't preflight
  `PATCH /api/sessions/{id}`); preflight `Access-Control-Max-Age: 600`;
  a disallowed `Origin` gets `403` on any request.

---

## Endpoints

### Discovery — `GET /v1/models`, `GET /v1/capabilities`

Cheap, offline-friendly (no LLM call).

**`GET /v1/models`** — lists the agent as a model; `id` is the profile name
(overridable via `API_SERVER_MODEL_NAME`):

```json
{
  "object": "list",
  "data": [
    { "id": "hermes-test", "object": "model", "created": 1796608716,
      "owned_by": "hermes", "permission": [], "root": "hermes-test", "parent": null }
  ]
}
```

Never paginated. With no `model_routes` configured it is exactly one entry. Each
configured `model_routes` alias adds an entry with `root` = the resolved model
and `parent` = the primary id (source-derived). `permission` is a **literal empty
`[]`** (never populated). The `logprobs: []` arrays in chat/Responses output are
likewise hardcoded empty (the server reads no `logprobs`/`top_logprobs` param).

**`GET /v1/capabilities`** — machine-readable feature description. The `endpoints`
map and `features` flags are the authoritative source for what this server
build supports. Observed body (v0.23.6):

```json
{
  "object": "hermes.api_server.capabilities",
  "platform": "hermes-agent",
  "model": "hermes-test",
  "auth": { "type": "bearer", "required": true },
  "runtime": {
    "mode": "server_agent",
    "tool_execution": "server",
    "split_runtime": false,
    "description": "…tools execute on the API-server host…"
  },
  "features": {
    "chat_completions": true,
    "chat_completions_streaming": true,
    "responses_api": true,
    "responses_streaming": true,
    "run_submission": true,
    "runs_idempotency": { "supported": true, "durable": true, "retention_seconds": 86400 },
    "run_status": true,
    "run_events_sse": true,
    "run_stop": true,
    "run_steer": true,
    "run_approval_response": true,
    "tool_progress_events": true,
    "approval_events": true,
    "session_resources": true,
    "model_options": true,
    "session_chat": true,
    "session_chat_streaming": true,
    "session_fork": true,
    "session_model_lock": true,
    "reasoning_streaming": true,
    "admin_config_rw": false,
    "jobs_admin": false,
    "memory_write_api": false,
    "skills_api": true,
    "audio_api": false,
    "realtime_voice": false,
    "session_continuity_header": "X-Hermes-Session-Id",
    "session_key_header": "X-Hermes-Session-Key",
    "run_unknown_resolution": true,
    "cors": false
  },
  "endpoints": {
    "health":                 { "method": "GET",    "path": "/health" },
    "health_detailed":        { "method": "GET",    "path": "/health/detailed" },
    "models":                 { "method": "GET",    "path": "/v1/models" },
    "model_options":          { "method": "GET",    "path": "/api/model/options" },
    "chat_completions":       { "method": "POST",   "path": "/v1/chat/completions" },
    "responses":              { "method": "POST",   "path": "/v1/responses" },
    "runs":                   { "method": "POST",   "path": "/v1/runs" },
    "run_status":             { "method": "GET",    "path": "/v1/runs/{run_id}" },
    "run_events":             { "method": "GET",    "path": "/v1/runs/{run_id}/events" },
    "run_approval":           { "method": "POST",   "path": "/v1/runs/{run_id}/approval" },
    "run_steer":              { "method": "POST",   "path": "/v1/runs/{run_id}/steer" },
    "run_unknown_resolution": { "method": "POST",   "path": "/v1/runs/{run_id}/resolve-unknown" },
    "run_stop":               { "method": "POST",   "path": "/v1/runs/{run_id}/stop" },
    "skills":                 { "method": "GET",    "path": "/v1/skills" },
    "toolsets":               { "method": "GET",    "path": "/v1/toolsets" },
    "sessions":               { "method": "GET",    "path": "/api/sessions" },
    "session_create":         { "method": "POST",   "path": "/api/sessions" },
    "session":                { "method": "GET",    "path": "/api/sessions/{session_id}" },
    "session_update":         { "method": "PATCH",  "path": "/api/sessions/{session_id}" },
    "session_delete":         { "method": "DELETE", "path": "/api/sessions/{session_id}" },
    "session_messages":       { "method": "GET",    "path": "/api/sessions/{session_id}/messages" },
    "session_fork":           { "method": "POST",   "path": "/api/sessions/{session_id}/fork" },
    "session_chat":           { "method": "POST",   "path": "/api/sessions/{session_id}/chat" },
    "session_chat_stream":    { "method": "POST",   "path": "/api/sessions/{session_id}/chat/stream" },
    "session_model_lock":     { "method": "POST",   "path": "/api/sessions/{session_id}/model" }
  }
}
```

Notes:
- **Jobs are still not listed** in `endpoints`. `features.jobs_admin: false`
  notwithstanding, `/api/jobs` works with the API key (see Jobs API).
- `POST /v1/runs/{run_id}/clarify` exists but is **not** advertised.
- `GET /v1/health` is an undocumented alias of `/health`.
- `endpoints.toolsets` has **no matching `features.*` flag**; every other new
  group has one (`skills_api`, `model_options`, `session_*`). All these flags
  are static `true` (source-derived).
- `/v1/room-members/*` and `/api/cron/fire` exist but are **not** advertised,
  and are not client surface (see Behavior notes).

### Skills, toolsets & model options — `GET /v1/skills`, `GET /v1/toolsets`, `GET /api/model/options`

Three read-only inventories, all cheap (no LLM call). Common to all three:

- **GET only**; any other method gets the bare-text `405: Method Not Allowed`.
- Bearer auth required; a bad or missing key gets the usual `401
  gateway_auth_failed` envelope.
- **Never paginated**, and **unknown query parameters are ignored**
  (`/v1/skills?category=apple&limit=1` still returned all 58 skills). None of
  them accepts filter, paging or sort parameters (source-derived).
- Mirrored under `/p/<profile>/` like every route (source-derived).

| Endpoint | Feature flag | `endpoints` key |
|----------|--------------|-----------------|
| `GET /v1/skills` | `skills_api` | `skills` |
| `GET /v1/toolsets` | **none** | `toolsets` |
| `GET /api/model/options` | `model_options` | `model_options` |

#### `GET /v1/skills`

No parameters.

```json
{
  "object": "list",
  "data": [
    { "name": "apple-notes", "description": "Manage Apple Notes via memo CLI: create, search, edit.", "category": "apple" },
    { "name": "claude-code", "description": "Delegate coding to Claude Code CLI (features, PRs).", "category": "autonomous-ai-agents" }
  ]
}
```

Each entry has **exactly** these three keys (58 entries, ~7.5 KB on `hermes-test`):

| Field | Type | Notes |
|-------|------|-------|
| `name` | string | The name `skill_view` accepts: the frontmatter `name`, else the directory name, capped at 64 chars. For a same-tier duplicate it is the relative path instead (source-derived). |
| `description` | string | Frontmatter `description`, else the first non-heading body line, else `""`. Truncated to 1024 chars with a `...` suffix. Never `null` (source-derived). |
| `category` | string\|null | Key always present. The first path segment under the skills dir (`skills/<category>/<skill>/SKILL.md`), or `null` for a skill directly under the skills dir (source-derived; every live entry had a string). |

Sorted by `(category or "", name)`. **Disabled skills are omitted**, as are
skills hidden by platform/environment frontmatter gates and shadowed
duplicates. The result is cached in-process for up to 30 s (source-derived).

Error: `500 {"error": {"message": "Failed to enumerate skills", "type":
"server_error", "param": null, "code": null}}` (source-derived).

#### `GET /v1/toolsets`

No parameters.

```json
{
  "object": "list",
  "platform": "api_server",
  "data": [
    { "name": "web", "label": "🔍 Web Search & Scraping", "description": "web_search, web_extract",
      "enabled": true, "configured": true, "tools": ["web_extract", "web_search"] },
    { "name": "stt", "label": "🎙️ Speech-to-Text",
      "description": "voice transcription (gateway voice messages + voice mode)",
      "enabled": false, "configured": true, "tools": [] }
  ]
}
```

All six entry keys are present on every entry (27 entries, ~8.9 KB on
`hermes-test`). `platform` is hard-coded `"api_server"`.

| Field | Type | Notes |
|-------|------|-------|
| `name` | string | The stable toolset key (`web`, `terminal`, `skills`, …). |
| `label` | string | Display text with a **leading emoji**, sometimes a double space. |
| `description` | string | Short human text, often a tool list. |
| `enabled` | boolean | On for the **api_server platform** (`platform_toolsets.api_server`, else the platform default) (source-derived). |
| `configured` | boolean | The toolset's required credentials are present (source-derived). **Independent of `enabled`**: a toolset can be enabled but unconfigured. |
| `tools` | array of string | Sorted, deduplicated tool names. **May be `[]`** (`stt`, `context_engine`). |

Order: the built-in toolsets in a fixed order, then plugin toolsets. MCP-server
toolsets are **not** listed. Config is re-read on every call (source-derived).

Error: `500` "Failed to enumerate toolsets", same envelope as skills
(source-derived).

#### `GET /api/model/options`

The model-picker inventory the dashboard and TUI use: every provider the gateway
can route to, with its models, auth state and per-model capability hints. Note
the `/api` prefix. Its docstring says it exists "so external clients can sync to
the configured provider catalog instead of scraping /v1/models"
(source-derived).

**Query parameters.** Both use the gateway's bool coercion: case-insensitive
`1/true/yes/on` and `0/false/no/off`; **any other value silently means the
default** (no `400`).

| Param | Default | Effect |
|-------|---------|--------|
| `include_unconfigured` | **`true`** | Adds an empty "setup skeleton" row (`source: "canonical"`, `models: []`, `authenticated: false`) for every known provider that isn't configured. On `hermes-test`: 51 rows with it (49 skeletons, ~20 KB), 2 rows without it (~3 KB). |
| `refresh` | `false` | `false` reads caches (provider catalogs from disk, pricing in-process) and warms stale entries in the background, so **a second call can return more** (`usage` appeared only on the second call). `true` probes custom endpoints and fetches pricing live: slower (~470 ms vs ~95 ms) but no LLM call (mechanics source-derived). |

**Response.** Note: no `object` key, unlike the `/v1` lists.

```json
{ "providers": [ … ], "model": "claude-sonnet-5-5", "provider": "anthropic" }
```

| Field | Type | Notes |
|-------|------|-------|
| `providers` | array | Provider rows: known providers in a fixed canonical order, then custom/user rows last. |
| `model` | string | The profile's configured default model, or `""` if unset (source-derived). **Not** the `/v1/models` id. |
| `provider` | string | The configured provider id, or `""` (source-derived). For a custom provider this is the canonical `custom:<key>` spelling, which may differ from the row's `slug`; match it through the row's `aliases` (source-derived). |

**Provider row.** Ten keys are **always present** (every row in every probe);
the rest depend on the kind of row.

| Field | Type | Presence | Notes |
|-------|------|----------|-------|
| `slug` | string | always | Provider id (`anthropic`, `openrouter`, `custom:my-endpoint`). The value a request's `provider` field takes. |
| `name` | string | always | Display name. |
| `is_current` | boolean | always | The configured provider. |
| `is_user_defined` | boolean | always | `true` for user-configured custom endpoints. |
| `models` | array of string | always | Model ids offered by this provider; `[]` for skeletons. |
| `total_models` | integer | always | Count before any cap (source-derived). |
| `source` | string | always | Seen: `canonical` (skeleton), `hermes` (built-in catalog), `user-config` (custom endpoint). Source-derived also: `model-config`, `configured-current` (current provider lost its credentials), `local-runtime` (slug `llamacpp`), `virtual` (Mixture-of-Agents `moa`). **Open-ended.** |
| `authenticated` | boolean | always | `false` for skeletons, `configured-current` and, since v1.0, `reauth_required` rows. |
| `capabilities` | object | always | `{<model_id>: {fast: bool, reasoning: bool}}`, one entry per id in `models`; `{}` when none. Optional extra per-model keys (source-derived): `ultrafast`, `daybreak`, `can_disable_reasoning`; since v1.0 also `context_window` (int, only for models with an extended window), `persistent_reasoning` (`true` or absent) and `reasoning_efforts` (array of effort names, always including `"none"`; absent when none are declared, meaning no known restriction). `reasoning` defaults to `true` when the catalog is silent, except that since v1.0 every `moa` model reports `fast` and `reasoning` as `false` (source-derived). |
| `featured_models` | array of string | always | A shortlist for multi-lab aggregators; `[]` everywhere live. |
| `auth_type` | string | skeleton, `configured-current`, `local-runtime`, `virtual` | `api_key`, `oauth_device_code`, `oauth_external`, `vertex`, `aws_sdk`, `local`, `virtual`, …. |
| `key_env` | string | skeleton, `configured-current` | Env var to set, or `""` for non-key auth. |
| `warning` | string\|null | skeleton, `configured-current`, `virtual`, some `nous`, `reauth_required` | Human hint, e.g. `"paste FIREWORKS_API_KEY to activate"`. |
| `api_url` | string | user endpoint | The endpoint's base URL. **Exposes internal network addresses** to any key holder. |
| `native_catalog_empty` | boolean | user endpoint | The endpoint's `/models` came back empty (source-derived). |
| `reauth_required` | boolean | since v1.0, a provider whose login expired | `true`, with `source: "hermes"`, `authenticated: false`, `models: []` and a `warning` saying so. |
| `reauth_email` | string | beside `reauth_required`, when known | **An account email address**, visible to any key holder (source-derived). |
| `aliases` | array of string | user-defined; since v1.0 also built-in rows that have any | Every accepted spelling of the provider id, sorted. |
| `usage` | object | optional | Cached subscription usage: `{windows: [{label, used_percent, resets_at, scope}]}`, or `{accounts: [{id, label, windows, state, resets_at}]}` for pools (shape source-derived). v1.0 adds (source-derived): `last_known: {windows, as_of, expires_at, reason, retry_at}` beside an empty `windows` when the latest refresh failed; `{on_demand: true}` with **no `windows`** for providers read only on request (a pool of two or more accounts gets `accounts` instead, with empty `windows` and no `on_demand`); and `model_shares: [{model_id, percent}]`, `unavailable: true` and display settings for some plugin providers. |
| `limit` | object | optional | Rate-limited credential pool: `{scope: "account", resets_at}` or `{scope: "models", models: {<id>: <ISO-8601>}}` (source-derived). |
| `pricing` | object | optional | `{<model_id>: {input, output, cache, free, …}}`, per-Mtok strings (source-derived). |
| `plan_usage`, `free_tier`, `pricing_pending`, `unavailable_models`, `usage_multipliers`, … | various | `nous` row only | Nous Portal plan details (source-derived; not seen live). |

```json
{
  "slug": "anthropic", "name": "Anthropic", "is_current": true, "is_user_defined": false,
  "models": ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "…"], "total_models": 17,
  "source": "hermes", "authenticated": true,
  "capabilities": { "claude-sonnet-5-5": { "fast": false, "reasoning": true }, "…": {} },
  "featured_models": [],
  "usage": { "windows": [ { "label": "Current week", "used_percent": 0.0,
                            "resets_at": "2026-12-24T17:00:00+00:00", "scope": "account" } ] }
}
```

Error: `500 {"error": {"message": "Failed to list model options.", "type":
"invalid_request_error", "param": null, "code": "model_options_failed"}}`
(source-derived). The `type` is wrong for a `500`; key on status or `code`.

**Model options vs. `GET /v1/models`.** They share **no ids**. `/v1/models`
lists the **agent** (its id is the profile name) plus any `model_routes`
aliases. Model options lists the **upstream** providers and their real model
ids, and never shows the profile name. The only link is that options'
top-level `model`/`provider` is the default the `/v1/models` primary id stands
for. Use `/v1/models` for OpenAI-compatible discovery and to pick a route
alias; use model options to build a picker. A picked entry maps onto a chat,
Responses or runs request as `provider: <row.slug>, model: <row.models[i]>`,
with `capabilities[model].fast` / `.reasoning` gating `model_options.fast` /
`.reasoning` (source-derived; an explicit `provider` is always honored, while a
bare `model` on the OpenAI-compatible endpoints needs `direct_model_requests`).

### Health — `GET /health`, `GET /health/detailed`

At the **root**, not under `/v1` (`/v1/health` also works). Cheap,
offline-friendly.

**Auth differs between the two** (verified 2026-12-14 by the integration
inventory; the gateway source docstring says "Bearer auth"): `GET /health` needs
**no** key, while `GET /health/detailed` **requires** the Bearer key and
answers `401 gateway_auth_failed` without it. Before v0.23 both were open.

```json
// GET /health
{ "status": "ok", "platform": "hermes-agent", "version": "0.23.6" }
```

`GET /health/detailed` is now much richer. Abridged:

```json
{
  "status": "ok",
  "readiness": {
    "status": "ok",
    "checks": {
      "state_db": { "status": "ok" }, "session_store": { "status": "ok" },
      "config": { "status": "ok" }, "model": { "status": "ok" },
      "disk": { "status": "ok", "used_percent": 80.0, "free_bytes": 398054875136 },
      "gateway": { "status": "ok", "state": "running", "connected_platforms": 1, "platforms": 1 },
      "background_queues": { "status": "ok", "active_api_runs": 0, "process_completions": 0, "active_delegations": 0 }
    }
  },
  "platform": "hermes-agent",
  "version": "0.23.6",
  "gateway_state": "running",
  "platforms": {
    "api_server": {
      "state": "connected", "error_code": null, "error_message": null,
      "updated_at": "2026-12-07T01:58:28.760938+00:00",
      "writer_pid": 76816, "writer_start_time": 179660870565,
      "needs_attention": false, "retrying_since": null,
      "listener_base": "http://127.0.0.1:10099",
      "metrics": { "host": "127.0.0.1", "port": 10099, "active_runs": 0, "stored_runs": 0,
                   "last_request_at": null, "last_heartbeat": "…",
                   "metrics_today": { "day": "2026-12-07", "requests": 0, "messages": 0,
                                      "tokens": 0, "latency_p95_ms": null } }
    }
  },
  "api_server": { "…": "same object as platforms.api_server.metrics" },
  "metrics_today": { "…": "…" },
  "last_heartbeat": "2026-12-07T01:58:36.578973+00:00",
  "active_agents": 0,
  "gateway_busy": false,
  "gateway_drainable": true,
  "exit_reason": null,
  "updated_at": "2026-12-07T01:58:30.249297+00:00",
  "pid": 76816
}
```

The fields the old reference listed (`status`, `platform`, `gateway_state`,
`platforms.api_server.{state,error_code,error_message,updated_at}`,
`active_agents`, `exit_reason`, `updated_at`, `pid`) are all still present.

### Chat Completions — `POST /v1/chat/completions`

Standard OpenAI Chat Completions; **stateless** by default (opt-in continuity via
the session headers above).

**Request fields:**

| Field | Type | Req? | Notes |
|-------|------|------|-------|
| `messages` | array | required | OpenAI messages. Inline images via `image_url` content parts (`http(s)` or `data:image/…` base64 URLs). Inline audio via `input_audio` parts (see Audio input). |
| `stream` | boolean | optional | `true` → SSE (see below). Default false. |
| `model` | string | optional | **No longer purely cosmetic** (source-derived): a `model_routes` alias selects that route; a bare model name is honored only with `direct_model_requests`; otherwise ignored. |
| `provider` | string | optional | New (source-derived). Selects a configured provider for the turn. |
| `model_options` | object | optional | New (source-derived). `reasoning`, `reasoning_effort`, `service_tier`, `fast`. Efforts: `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`, `ultra`, and since v1.0 `persistent` (a long-running mode of GPT-6.3 Astra on OpenAI routes). An unknown effort is ignored, not refused. |
| `metadata` | object | optional | New (source-derived). Passed through as relay metadata. |
| `tools` / `tool_choice` | — | optional | Accepted (part of the idempotency fingerprint); tools execute server-side regardless. |
| `n` | int | optional | **Ignored** — the server always returns a single `choices[0]` (source-confirmed 2026-12-06: never read). |

Honors `Idempotency-Key` (streaming and non-streaming; see Idempotency-Key) and the session headers.

**Audio input** (v1.0; Chat and Responses. The refusals were seen live; an
accepted clip is source-derived, as the test model takes no audio). A **user** message
may carry inline audio, as either `{type: "input_audio", input_audio: {data,
format}}` (base64 `data`; `format` is `wav` or `mp3`) or `{type: "input_audio",
audio_url: "data:audio/…;base64,…"}`. It is accepted only when the model that
will run the turn takes audio natively; otherwise the request gets the same
`400 unsupported_content_type` as before v1.0. So does another format or a
`file_id`; bad or empty base64 is `400 invalid_content_part`. Stored Responses
history doesn't keep the clip: a chained turn sees the text `"[audio omitted:
not kept after the request settled]"` in its place.

Other routes differ (both observed on v1.0.8, on a model without audio).
**Session chat** always refuses audio with the same `400`. **`/v1/runs` doesn't
check**: it answered `202`, the run ended `completed`, and the reply said the
model couldn't hear the clip. In `/messages` that user row reads `"[audio
omitted: not kept in saved history]"`.

**Non-streaming response** — standard `chat.completion`, **always one choice**.
`usage` uses `prompt_tokens`/`completion_tokens` (**contrast** the Responses API).
`id` is `chatcmpl-` + 29 hex chars.

```json
{
  "id": "chatcmpl-f4d209ac4b5d46cf9f4bed0666d16",
  "object": "chat.completion",
  "created": 1796609118,
  "model": "hermes-test",
  "choices": [
    { "index": 0, "message": { "role": "assistant", "content": "hello" }, "finish_reason": "stop" }
  ],
  "usage": { "prompt_tokens": 15540, "completion_tokens": 4, "total_tokens": 15544 }
}
```

`finish_reason` ∈ `stop | length | error | cancelled` (source-derived).

**Reasoning** (source-derived): `message.reasoning_content` is the turn's
reasoning parts joined with `"\n\n"`. The key is **omitted** when the turn had
no reasoning. Streaming sends it as `delta.reasoning_content` chunks instead.

#### Partial and failed turns (source-derived)

A non-streaming turn that doesn't finish cleanly takes one of two shapes:

- **Hard fail** (no text, and the turn failed or is partial) → **`502`**:

  ```json
  { "error": { "message": "…", "type": "server_error", "code": "agent_incomplete",
               "hermes": { "completed": false, "partial": false, "failed": true } } }
  ```

  `message` is empty when presentation is muted. `X-Hermes-Completed: false` and
  `X-Hermes-Partial` are set.
- **Soft partial** (some text) → **`200`**, with `finish_reason` `length`
  (truncation or budget exhausted), `error`, or `cancelled`, and a top-level
  `hermes: {completed, partial, failed, error, error_code}`. `error_code` ∈
  `agent_error | output_truncated | iteration_budget_exhausted`; `error` may be
  an empty string. `X-Hermes-Completed` / `X-Hermes-Partial` / `X-Hermes-Error`
  are set (`X-Hermes-Error` is capped at 200 characters).

The `X-Hermes-*` result headers appear **only** on these two non-streaming
shapes, **never on streams**.

**Streaming** — **unnamed** SSE frames whose `data:` is a `chat.completion.chunk`.
First chunk carries `delta.role`, subsequent chunks `delta.content`, the final
chunk has an empty `delta`, `finish_reason: "stop"`, and a `usage` block. All
chunks share one stable `id`. Terminates with a literal `data: [DONE]`.
Source-derived: `delta.reasoning_content` chunks may appear. When
`finish_reason != "stop"`, the final chunk carries `hermes` (the shape above),
plus `error: {message, type}` when there is an error message. That `type` is
the **exception class name** or `"agent_error"`. A mid-stream crash sends a bare
`finish_reason: "error"` chunk (no `error`, no `hermes`) and then `[DONE]`.

**Disconnecting stops the turn** (v1.0). When the client drops a chat stream,
the server applies the same stop as `POST /v1/runs/{id}/stop` to that turn.
Before, the admitted turn kept running to the end (source-derived).

- **It isn't immediate.** The server notices only when a write to the closed
  connection fails, and an idle stream is written to every 10 s (the
  `: keepalive` comment). A turn dropped during a `sleep 10` tool call was
  interrupted about 9 s later: the tool ended with exit code 130 and no further
  model call was made.
- A turn that another request is still observing (such as a second stream sent
  with the same `Idempotency-Key`) carries on (source-derived).
- **Only Chat does this.** The same drop on a **Responses** stream left the turn
  running: it made its next model call and finished, although the server logged
  the disconnect and the stored response stayed `status: "incomplete"` with only
  the `function_call` item and zero `usage`. (A keyed call can be repeated to
  get the full answer; see Idempotency-Key.) Text streamed before the drop is
  kept, and a named `conversation` points at the incomplete response, since the
  name moves when the stream opens (both source-derived). A dropped **session
  chat** stream also ran to the end, and its full reply is in `/messages`.

- **`hermes.tool.progress`** — a **named** frame (`event: hermes.tool.progress`)
  surfacing server-side tool execution so it doesn't pollute assistant text.
  Interleaved **between** the role chunk and the content chunks. It has **no
  `type` and no `sequence_number`**. Each tool call emits **two** frames keyed by
  a `toolCallId` (the provider's tool-call id — `toolu_…` with an Anthropic
  model, `call_…` with others): a `status: "running"` frame `{ tool, emoji,
  label, toolCallId, status }` and a `status: "completed"` frame `{ tool,
  toolCallId, status }` (no `emoji`/`label`). Example running frame: `{ "tool":
  "terminal", "emoji": "💻", "label": "date", "toolCallId": "toolu_01RC…",
  "status": "running" }`. `status` is **lifecycle only**, not success/failure.
  These frames are **not** `chat.completion.chunk`s. Tools whose name starts with
  `_` are suppressed, and the frames can be disabled by config (source-derived).
- **`hermes.status`** — named frame `{ kind, text }` (source-derived). No
  `type`, no `sequence_number`. `kind` is free-form (`lifecycle`, `compacted`,
  …). Situational: provider wait, compaction, fallback.
- **`approval.request`** — a named frame (`event: approval.request`) surfacing a
  gated command mid-turn (verified 2026-12-14, deny path). The gateway
  **rewrites** the prompt dict before it reaches the chat stream: `kind` is
  dropped, `prompt_id` is renamed **`request_id`**, `choices` is recomputed, and
  `allow_session` / `allow_permanent` are added. `execution_generation`,
  `command`, `description`, and `timeout_s` / `edit` (when present) are kept, as
  are v1.0's `created_at` / `deadline_at` (see Approval; the example predates
  them). The envelope adds `event`, `run_id` (the **`chatcmpl-…` id**),
  `timestamp`, and `session_id`. There is **no `seq`**. Observed (key order as
  sent; values elided):

  ```json
  { "execution_generation": 1, "command": "…", "description": "…",
    "request_id": "90b6…", "allow_session": true, "allow_permanent": true,
    "event": "approval.request", "run_id": "chatcmpl-…", "timestamp": …,
    "session_id": "…", "choices": ["once", "session", "always", "deny"] }
  ```

  So it is **not** the Runs `approval.request` / `pending_controls` dict (which
  keep `kind` and `prompt_id`). **Answer** it while the turn is live with
  `POST /v1/runs/{chatcmpl-id}/approval` and exactly the Runs body `{request_id,
  execution_generation, choice}` → `{run_id, status: "resolved", prompt_id}`.
  The turn then continues and ends normally (`finish_reason: "stop"`,
  `[DONE]`). **After the turn ends**, the same POST answers **`409` code
  `not_found`** (the chatcmpl→admission alias is gone), **not**
  `approval_not_pending`. Non-streaming chat has no approval hook.
  **Turns nobody can answer** (v1.0): only `/v1/runs`, streaming chat and
  streaming session chat surface approvals. On the others (non-streaming chat,
  Responses, sync session chat) a gated command resolves at once from the
  server's `approvals.unattended_mode`, which defaults to `deny`. All of them,
  streamed Responses included, were seen to refuse the command and end normally
  in about 3–4 s, with a tool result of `status: "blocked"`, `exit_code: -1`
  and an `error` starting `"BLOCKED: Command flagged as dangerous"`.
  Source-derived: an attached interactive viewer that can approve is asked
  instead; and before v1.0 such a turn could wait out the whole approval timeout.
- **Polling a live chat turn** (verified 2026-12-14): while a streaming chat
  turn is live, `GET /v1/runs/{chatcmpl-id}` returns a full run poll
  (`status: "waiting_for_approval"`, `admission_id`, `execution_generation`, and
  `pending_controls` holding the Runs-style prompt dict with `kind` and
  `prompt_id`). After the turn it returns a sparse record (`status:
  "completed"`, `session_id`, `last_event`, timestamps).

### Responses API — `POST` / `GET` / `DELETE` `/v1/responses`

OpenAI Responses API with **server-side conversation persistence**.

**`POST /v1/responses`** request fields:

| Field | Type | Req? | Notes |
|-------|------|------|-------|
| `input` | string \| array | required | A string, or an array of strings / `{role, content}` objects. Inline images via `input_image` content parts, inline audio via `input_audio` (see Chat › Audio input). The last input message is the new user turn; earlier ones become history. No user message → `400 "No user message found in input"` (source-derived). |
| `instructions` | string | optional | System directive layered over the agent prompt. Carried forward from the previous response when omitted on a chained turn. |
| `previous_response_id` | string | optional | Chains to a stored response (loads its context; verified by token accounting). **Unknown id → `404`** `"Previous response not found: …"` (contrast Runs, which silently ignores). |
| `conversation` | string | optional | Names a conversation; resolves to its latest response id (no error if new). **Mutually exclusive** with `previous_response_id` → `400` `"Cannot use both 'conversation' and 'previous_response_id'"`. |
| `conversation_history` | array | optional | Explicit OpenAI-style history for stateless clients. Validated: non-array → `400 "'conversation_history' must be an array of message objects"`; entry without `role`+`content` → `400 "conversation_history[i] must have 'role' and 'content' fields"`. **Takes precedence over** `previous_response_id`/`conversation`. |
| `store` | boolean | optional | Whether to persist the response for later GET / chaining. **Default `true`.** |
| `truncation` | string | optional | `"auto"` caps `conversation_history` to the last 100 messages (compaction summaries are kept; source-derived). |
| `stream` | boolean | optional | `true` → SSE (see below). Default false. |
| `model` / `provider` / `model_options` / `metadata` | | optional | As for Chat (source-derived). |

Honors `Idempotency-Key` (streaming and non-streaming; see Idempotency-Key).

**Non-streaming response / `GET /v1/responses/{id}`** — same shape. `usage` uses
`input_tokens`/`output_tokens` (**contrast** Chat). `id` is `resp_` + 28 hex chars.

```json
{
  "id": "resp_f5e5dacb388445e7ad6d36dd43ac",
  "object": "response",
  "status": "completed",
  "created_at": 1796609122,
  "model": "hermes-test",
  "output": [
    { "type": "message", "role": "assistant",
      "content": [ { "type": "output_text", "text": "hello" } ] }
  ],
  "usage": { "input_tokens": 15540, "output_tokens": 4, "total_tokens": 15544 }
}
```

Source-derived: `status` ∈ `completed | failed | incomplete | cancelled`; a
`failed` response carries `error: {code: "agent_error", message}`. Because
`response.created` is persisted first, a GET during a streaming turn can return
`status: "in_progress"`.

**`DELETE /v1/responses/{id}`** → a small confirmation object (not the response):

```json
{ "id": "resp_f5e5dacb388445e7ad6d36dd43ac", "object": "response", "deleted": true }
```

A later GET or DELETE of a deleted/unknown id → `404` `"Response not found: …"`.

> **Stored responses are capped** at 100 per profile (SQLite, LRU eviction);
> older responses may no longer be retrievable. Evicting a response also drops
> its conversation mapping (source-derived).

**Streaming** — every frame has an **`event: <type>`** line (new in v0.23) and
repeats the name in the payload's `type` field, with a monotonic 0-based
`sequence_number`. **No `[DONE]` sentinel** — the stream ends after the terminal
event (`response.completed`; source-derived alternatives `response.failed`,
`response.incomplete`, `response.cancelled`). Order for a simple text turn:
`response.created` (0) → `response.output_item.added` (1) →
`response.output_text.delta` (2, one per delta) → `response.output_text.done` (3)
→ `response.output_item.done` (4) → `response.completed` (5, terminal).

- `response.created` carries the `response` object with `id` (`resp_…`, used for
  `previous_response_id`), `status: "in_progress"`, `model`, `created_at`, empty
  `output: []`.
- Delta events thread an `item_id` (`msg_…`), `output_index`, `content_index`.
  `…output_text.delta` carries the incremental `delta` string; `…output_text.done`
  carries the assembled `text`. (Both carry a `logprobs` array, **hardcoded
  empty**.) Deltas are batched (~50 ms; source-derived).
- `response.output_item.added` / `.done` nest the item under an **`item`** key
  (`{ id, type, status, role, content }`) alongside `output_index` — `added` is
  `in_progress` with empty `content`, `done` is `completed` with the assembled
  `content`.
- **`response.completed` carries the full final `response`** — complete `output`
  array and a `usage` block. A stream aggregator can take the final object
  straight from this event.
- **Tool-executing turn:** uses the **same** `output_item.added`/`.done` events —
  **no `hermes.tool.progress`** and **no separate function-call event types**.
  Each tool call/result is an ordinary output item with its own `output_index`: a
  `function_call` item (`{ id: fc_…, type, status, name, call_id, arguments }`)
  then a `function_call_output` item (`{ id: fco_…, type, call_id, output, status
  }`), per tool, then the final `message` item — all echoed in
  `response.completed.output`. `call_id` is the provider's tool-call id
  (`toolu_…` here). The `arguments` JSON string arrives **whole** in the `added`
  event (no argument-delta streaming). `status` is lifecycle-only.
- **Reasoning** (source-derived): one `reasoning` output item per thinking
  burst, `{ id: "rs_…", type: "reasoning", status, summary: [{ type:
  "summary_text", text }] }`. Streamed as `response.output_item.added` →
  `response.reasoning_summary_part.added` →
  `response.reasoning_summary_text.delta` (one per delta) →
  `response.reasoning_summary_text.done` →
  `response.reasoning_summary_part.done` → `response.output_item.done`. These
  events carry `item_id`, `output_index`, and `summary_index` (always `0`), plus
  `delta` (text delta), `text` (text done), or `part: { type: "summary_text",
  text }` (part added/done). Reasoning items also appear in **non-streaming**
  output.
- **Commentary** (source-derived): a mid-turn `message` item with `"phase":
  "commentary"`. It appears **only when streaming** (in the item events and in
  `response.completed.output`), and the server keeps it out of the final answer
  text.
- **`hermes.status`** (source-derived): a named event `{ kind, text }`, as on
  Chat. Even here it has **no `type` and no `sequence_number`**.
- **Representation differences** (same logical data, different shape by how the
  response was produced) — verified 2026-12-06:

  | Where | `function_call_output.output` | item `id` / `status` |
  |-------|-------------------------------|----------------------|
  | Per-item streaming events | array of parts `[{ type: "input_text", text }]` | present |
  | Streamed `response.completed.output` (unkeyed) | array of parts | **absent** |
  | `GET` of a response that was **streamed** | array of parts | **absent** |
  | **Non-streaming** POST body (and its `GET`) | **raw JSON string** | **present** on `function_call` / `function_call_output` (`status: "completed"`); absent on the final `message` |
  | Any response created with an `Idempotency-Key` | per the non-streaming form (source-derived for streams) | `message` item also gets an `id` |

  So a client must accept both `output` forms and treat item `id`/`status` as
  optional everywhere.

### Runs API — `POST /v1/runs` (+ status / events / stop / approval / …)

A streaming-friendly alternative for long-form, multi-step agent execution:
create a run, then subscribe to its progress stream. Clients can
**attach/detach without losing state** — the run keeps executing server-side.

In v0.23 every run goes through the gateway's **session authority**: runs are
durable "admissions" in `state.db`, with an `admission_id` and an
`execution_generation`. Much of this section changed as a result.

Run feature flags (`/v1/capabilities`): `run_submission`, `runs_idempotency`,
`run_status`, `run_events_sse`, `run_stop`, `run_steer`,
`run_approval_response`, `run_unknown_resolution`, `tool_progress_events`,
`approval_events`.

Endpoints:

- **POST `/v1/runs`** — create; returns `202 Accepted`.
- **GET `/v1/runs/{run_id}`** — poll state.
- **GET `/v1/runs/{run_id}/events`** — SSE progress stream.
- **POST `/v1/runs/{run_id}/stop`** — cooperative interrupt.
- **POST `/v1/runs/{run_id}/approval`** — answer a pending tool approval.
- **POST `/v1/runs/{run_id}/clarify`** — answer a pending clarify question (not advertised; source-derived).
- **POST `/v1/runs/{run_id}/steer`** — inject guidance into a running run (source-derived).
- **POST `/v1/runs/{run_id}/resolve-unknown`** — settle a run whose admission was lost on restart (source-derived).

`run_id` is `run_` + 32 lowercase hex chars (no dashes), e.g.
`run_4cf204c0a92e4ca0b4b7c1ad8c24e119`. Unknown/evicted id on any of these →
`404 run_not_found` (checked before the body).

A session-chat stream's `run_id` is also a run here: poll and approval work,
but `/events` is `404` (see Session chat).

#### Create request (POST `/v1/runs`)

| Field | Type | Req? | Notes |
|-------|------|------|-------|
| `input` | string \| array | required | The user prompt. An array of messages is accepted: the last item's `content` is the prompt, and earlier items become history with only their `text` parts kept (source-derived). Missing → `400 "Missing 'input' field"`. |
| `instructions` | string | optional | System directive over the agent prompt. Inherited from a `previous_response_id` chain when absent. |
| `conversation_history` | array | optional | OpenAI-style messages, loaded into context. **Validated:** non-array → `400 "'conversation_history' must be an array of message objects"`; entry without `role`+`content` → `400 "conversation_history[i] must have 'role' and 'content' fields"`. Takes priority over `previous_response_id`. |
| `previous_response_id` | string | optional | Loads a stored `/v1/responses` context. **Unknown id is silently ignored** (source-derived; contrast Responses, which `404`s). |
| `session_id` | string | optional | Selects the session. Resolution order (source-derived): body `session_id` → the chained response's session → the `X-Hermes-Session-Key` conversation → the `run_id`. A selected existing session's stored history is loaded. |
| `model` / `provider` / `model_options` | | optional | Now accepted (source-derived), as for Chat. `author` (object) is also accepted, else `400 invalid_author`. |

Honors `Idempotency-Key` (see Idempotency-Key). Hitting the concurrent-run cap →
`429 rate_limit_exceeded`, `Retry-After: 1` (source-derived).

Create response (`202`):

```json
{ "run_id": "run_4cf204c0a92e4ca0b4b7c1ad8c24e119", "status": "started", "replayed": false }
```

`replayed` is **new**: `true` (with `Idempotency-Replayed: true` and the run's
*current* `status`, e.g. `"running"`) on an idempotent replay.

#### Poll response (GET `/v1/runs/{run_id}`)

The poll is now a projection of the durable admission. Completed run:

```json
{
  "object": "hermes.run",
  "model": "hermes-test",
  "runtime": { "provider": "", "model": "", "route_source": "global" },
  "created_at": 1796609147.5735528,
  "pending_controls": [],
  "run_id": "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
  "status": "completed",
  "session_id": "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
  "admission_id": "5353b849525949098cbb247f9c0aef71",
  "execution_generation": 1,
  "output": "hello",
  "usage": { "input_tokens": 15540, "output_tokens": 4, "total_tokens": 15544 }
}
```

- **Removed:** `updated_at` and `last_event`. There is no `error` field on a
  failed run either.
- **New:** `runtime` (sometimes absent), `admission_id`, `execution_generation`,
  `pending_controls` (array; see Approval), and while a tool is active
  `progress_at` (epoch float) and `tool` (tool name).
- `created_at` / `progress_at`: **epoch seconds as floats** (contrast Jobs'
  ISO-8601).
- **`output` and `usage` are now always present.** While running: `output: ""`,
  `usage: {}`. Cancelled: `output: ""` but `usage` **populated** with the tokens
  spent so far. Failed: `output` holds a **user-facing failure message** (e.g.
  `"Anthropic rejected your API key, so the model can't be reached. …\n\nProvider
  said: HTTP 401: invalid x-api-key"`) and `usage` is all zeros.
  Don't infer the outcome from `output`; use `status`.

#### Status lifecycle

- **Non-terminal:** `queued` (the record's initial state; the create response
  still says `started`), `running`, `waiting_for_approval`, `stopping`, and
  `unknown` (admission lost on restart, awaiting `resolve-unknown`;
  source-derived).
- **Terminal:** `completed`, `cancelled` (after `stop`), `failed`, and
  `interrupted` (gateway shutdown/restart; source-derived).
- A turn that ends `partial` or not `completed` (e.g. iteration budget exhausted)
  is now **`failed`** (source-derived).
- Retention (source-derived): status is read from the durable admission row, so
  it outlives the in-memory record (3600 s). Event buffers are swept 300 s after
  creation unless a subscriber is attached.

#### Events stream (GET `/v1/runs/{run_id}/events`)

Framing: no `event:` line and no `[DONE]`; the type lives in an `"event"` field.
**New:** each frame has an `id: <seq>` SSE line and a matching `seq` field, the
stream opens with a `: open` comment and closes with `: stream closed`, and idle
periods carry `: keepalive`. Every frame carries `event`, `run_id`, `timestamp`
(epoch float), and `seq`. Raw example:

```
: open

id: 0
data: {"event": "tool.started", "run_id": "run_…", "timestamp": 1796609197.65, "tool": "terminal", "preview": "sleep 10", "tool_call_id": "toolu_01Hv…", "seq": 0}

id: 1
…

: stream closed
```

Subscribing *after* creation **replays from the first event**; there is **no
`run.started`** frame. **Resume** is new: send `Last-Event-ID: <seq>` or
`?last_seq=<seq>` to get only events **after** that seq (verified with
`?last_seq=1` → stream began at `id: 2`). The backlog holds 1000 events; if the
requested point has rolled off, a `replay.truncated` event `{oldest_retained_seq,
requested_seq?}` is sent first (source-derived).

Resume and lifetime details (source-derived, `gateway/platforms/api_server*.py`):

- `Last-Event-ID` **takes precedence** over `?last_seq=` when both are sent. A
  non-integer value is treated as "from the start", and values below `-1` are
  clamped to `-1`.
- `replay.truncated` is written **without** an `id:` line and **without** a
  `seq` field. `requested_seq` is present only when the caller sent a position.
- **Slow subscribers:** past 256 queued events the server closes the stream
  **without** `: stream closed`.
- **Buffer expiry:** with no subscriber attached, the event buffer is swept
  300 s after the run was created (sweep interval 60 s). After that the events
  endpoint returns `404` while the poll (`GET /v1/runs/{id}`) still works.
- On a normal end, the terminal `run.*` event **precedes** `: stream closed`.

| `event` | Extra fields | Meaning |
|---------|--------------|---------|
| `tool.started` | `tool` (e.g. `terminal`), `preview` (e.g. `date`), `tool_call_id` | Tool invocation begins. |
| `tool.completed` | `tool`, `duration`, `error` (boolean), `tool_call_id`, `preview` | Tool finished. `error` is the **result** signal: a failing command, a **denied** approval, or an interrupted tool give `error: true`. **`duration` is always `0` and `preview` always `""`** on the current gateway (the authority path doesn't pass them). |
| `message.delta` | `delta` (chunk) | Incremental assistant text. |
| `message.interim` | `text`, `already_streamed` (boolean) | Mid-turn assistant commentary beside tool calls; the final answer still arrives on `run.completed` (source-derived, v0.23.6 `gateway/platforms/api_server_runs.py`). |
| `run.completed` | `output`, `usage`, `runtime`, `completed` (true), `partial`, `interrupted`; optional `turn_exit_reason`, `pending_steer` | Terminal (success). `pending_steer` (string or null; source-derived) is undelivered steer text for the client to replay. It is added only when set, on **every** terminal `run.*` event and terminal poll. |
| `run.cancelled` | `completed`, `partial`, `interrupted`, `turn_exit_reason` (e.g. `"interrupted_by_user"`) | Terminal, after `stop`. No `output`/`usage` in the event. |
| `run.failed` | `error` (string, e.g. `"HTTP 401: invalid x-api-key"`), `completed`, `partial`, `interrupted` | Terminal. Replays as the only frame when the first model call fails. A budget/partial failure also carries `output`, `usage`, `runtime`, `turn_exit_reason` (source-derived). |
| `approval.request` | `kind: "approval"`, `prompt_id`, `execution_generation`, `command`, `description`, `choices[]`; optional `timeout_s`, `edit`; since v1.0 `created_at`, `deadline_at` | Dangerous command gated; run parks at `waiting_for_approval`. |
| `approval.settled` | `prompt_id`, `execution_generation` | Emitted after an approval response. Replaces the old `approval.responded`. |
| `clarify.request` / `clarify.settled` | `question`, `choices`, `multi_select`, `timeout_s?`, and since v1.0 `created_at?`, `deadline_at?` / `prompt_id`, … | Agent asks the caller a question (source-derived). |
| `run.steered` | `accepted: true` | After a successful steer (source-derived). |
| `run.queued` | `message` | Source-derived. |
| `run.interrupted` | `error` | Terminal on gateway shutdown (source-derived). |
| `replay.truncated` | `oldest_retained_seq`, `requested_seq?` | See Resume above (source-derived). |

**Gone from the current gateway:** `reasoning.available`, `approval.responded`
(both only on the legacy no-authority path).

**What makes a run `failed`:** a **model/provider/runtime** failure, not a tool
failure — a non-retryable provider error (verified 2026-12-06 with a bad
`ANTHROPIC_API_KEY`: fails in ~1 s with `HTTP 401: invalid x-api-key`), an
unhandled exception, or (source-derived) a turn that ends `partial` /
not-`completed`, such as an exhausted iteration budget. Tool errors and denied
approvals do **not** fail a run (it ends `completed`). Repro recipe: add a garbage
`ANTHROPIC_API_KEY=` line to the profile `.env` (it overrides the `auth.json`
login), restart, run, then restore.

#### Stop (POST `/v1/runs/{run_id}/stop`)

Cooperative — asks the agent to stop at the next safe interruption point. Against
a live run → `200`:

```json
{ "run_id": "run_cbb745296cab45729ef6e86f311782e9", "status": "stopping",
  "admission_id": "5e52199eedc0401697536d573f134f81" }
```

The run resolves to `status: "cancelled"` (an in-flight tool reports
`tool.completed` `error: true`). **Stopping an already-terminal run → `200` with
the full poll projection** (verified on a cancelled run), not an error. A queued
run is cancelled immediately and the projection returned; an `unknown` run →
`409 unknown_execution` (source-derived).

#### Approval workflow (dangerous-command gating)

Human-in-the-loop gating for dangerous tool commands. **Only fires** when the
profile's `approvals.mode` is `manual`. **The shipped default is now `smart`**,
in which an auxiliary LLM auto-approves low-risk commands, so the verification
`rm -rf /tmp/…` was simply executed. Set in `config.yaml`:

```yaml
approvals:
  mode: manual
```

`hermes-test` is set this way as of 2026-12-06. Also required: no
`--yolo`/`HERMES_YOLO_MODE`, and a non-container backend (source-derived, carried
over). Dangerous patterns include `rm -r`, `mkfs`, `dd if=`, `DROP TABLE`, `>
/etc/`, `systemctl stop`, `curl | sh`, ….

Flow (verified 2026-12-06, deny path):

1. The run parks at **`waiting_for_approval`**. **The poll now carries the
   approval** in `pending_controls`:

   ```json
   "pending_controls": [
     { "kind": "approval", "prompt_id": "3c5ee5ee7cc44ad0ada429a0229e997a",
       "execution_generation": 1,
       "command": "rm -rf /tmp/hermes_client_approval_probe",
       "description": "delete in root path",
       "choices": ["once", "deny", "session", "always"] }
   ]
   ```

2. The events stream emits **`approval.request`** with the same fields:

   ```json
   {
     "event": "approval.request", "run_id": "run_…", "timestamp": 1796609321.73,
     "kind": "approval", "prompt_id": "3c5ee5ee7cc44ad0ada429a0229e997a",
     "execution_generation": 1,
     "command": "rm -rf /tmp/hermes_client_approval_probe",
     "description": "delete in root path",
     "choices": ["once", "deny", "session", "always"], "seq": 1
   }
   ```

   `pattern_key` / `pattern_keys` are **gone**. The `choices` order changed. It
   can be narrowed to `["once", "deny"]` (smart-deny or edit prompts;
   source-derived). Optional `timeout_s` and `edit` (source-derived).

   **v1.0 adds timing** (observed; the examples above predate it): `created_at`
   and `deadline_at` (epoch floats, 300 s apart by default) in the event and in
   `pending_controls`. The poll also has `remaining_s` (float), computed at each
   read. A streamed prompt lacks it, unless the stream joined a turn whose prompt
   was already pending, such as a same-key chat retry (source-derived). All three
   are absent on a prompt with no deadline, and clarify prompts carry them too
   (both source-derived).
3. Caller responds: **`POST /v1/runs/{run_id}/approval`** with **exactly** these
   three keys:

   ```json
   { "request_id": "<prompt_id>", "execution_generation": 1, "choice": "deny" }
   ```

   `choice` ∈ `once | session | always | deny`. Valid → `200`:

   ```json
   { "run_id": "run_…", "status": "resolved", "prompt_id": "3c5ee5ee7cc44ad0ada429a0229e997a" }
   ```

   (`status: "already_resolved"` is also possible, but only when the prompt
   settled another way, e.g. timed out, between the server's pending check and
   the resolve, so the answer may not have applied; re-answering an already
   settled prompt is `409 approval_not_pending`, not `already_resolved`;
   source-derived.) The same
   endpoint also answers a **streaming chat** approval, with the `chatcmpl-…` id
   as `{run_id}` (see Chat Completions › `approval.request`). Errors:

   | Case | Response |
   |------|----------|
   | Old `{ "choice": … }`-only body, any other key set, or a bad `choice` | `400 invalid_params` |
   | Wrong `execution_generation` | `409 stale_generation` |
   | Unknown `request_id`, or answering again after it was resolved | `409 approval_not_pending` |

   `all` / `resolve_all` no longer exist, and the response has no `object` or
   `resolved` count.
   > ⚠️ `always` writes a **permanent** `command_allowlist` entry (config
   > mutation); `session` auto-approves the pattern for the rest of the gateway
   > session. Prefer `once`/`deny` when probing.
4. The stream emits **`approval.settled`** (`prompt_id`, `execution_generation`),
   then `tool.completed`.

**Outcomes:** **deny** → `tool.completed` `error: true`, the agent narrates that
it didn't run the command, and the run ends **`completed`** (not failed).
**Approve** (`once`) → the tool executes, `tool.completed` `error: false`, and the
run ends `completed`. The approve path was verified 2026-05-23 on the old
protocol and not re-run; only the request body changed.

**Timeout:** `approvals.timeout` (default **300 s**) is now **enforced** on the
gateway path (source-derived; the 2026-05 build had no timeout). An unanswered
prompt fails closed, i.e. is treated as denied.

#### Other run controls (source-derived)

- **`POST /v1/runs/{id}/clarify`** — body exactly `{request_id,
  execution_generation, answer}` (empty `answer` = skip) → `200 {run_id, status:
  "resolved"|"already_resolved", prompt_id}`. Errors as for approval.
- **`POST /v1/runs/{id}/steer`** — text from `input`, `message`, or `text` →
  `200 {"object": "hermes.run.steer", run_id, accepted: true}` and a `run.steered`
  event. Errors: `409 run_not_accepting_steer` (not `running`), `400
  invalid_steer_input`, `409 steer_not_accepted`, `500 steer_failed`.
- **`POST /v1/runs/{id}/resolve-unknown`** — body exactly `{admission_id,
  execution_generation}` → `200 {run_id, …receipt}`. Admission mismatch → `409
  not_found`; generation mismatch, or the admission no longer `unknown` → `409
  stale_generation`; repeating a successful resolution returns the same receipt.
  The receipt `outcome` is `interrupted`, or `completed`/`failed` when the owner
  had captured the result.

### Jobs API — `/api/jobs` (scheduled background work)

A CRUD surface for **scheduled/background agent runs** — cron-like recurring
tasks, one-shot deferred tasks, and watchdog scripts. Note the **`/api` prefix,
not `/v1`**.

> **Not in `/v1/capabilities` `endpoints`** (and `features.jobs_admin` is
> `false`), yet the endpoints work with the normal bearer token. Error
> envelopes: see Error model (business errors are **flat strings**).

Endpoints (all return `{"job": <job>}` unless noted; list returns `{"jobs": […]}`):

- **GET `/api/jobs`** — list. No pagination; an **undocumented
  `?include_disabled=true|1`** widens the result (default **excludes** disabled,
  i.e. paused or completed, jobs). List entries additionally carry
  `latest_execution` (the newest execution of any status; `null` if the job
  never ran) and `live_execution` (a claimed/running one; `null` when idle).
- **POST `/api/jobs`** — create. Returns **`200`** (not the runs `202`).
- **GET `/api/jobs/{job_id}`** — fetch definition + last-run state.
- **PATCH `/api/jobs/{job_id}`** — partial update; sent fields merged onto the job.
- **DELETE `/api/jobs/{job_id}`** — remove. Returns **`{"ok": true}`**, *not* a
  job entity.
- **POST `/api/jobs/{job_id}/pause`** — pause (`state: "paused"`, `enabled:
  false`). Repeatable, but **each call re-stamps `paused_at`**.
- **POST `/api/jobs/{job_id}/resume`** — resume (`next_run_at` recomputed).
- **POST `/api/jobs/{job_id}/run`** — trigger out of schedule. **Asynchronous:**
  it sets `manual_run_at` and moves `next_run_at` to "now" for the scheduler's
  next tick (observed ~50 s to land). It is an **extra fire**: it does **not**
  bump `repeat.completed`, and the job's regular `next_run_at` is restored
  afterward. Optional body `{"prompt": "…"}` adds one-off context
  (source-derived).

#### Create request (POST `/api/jobs`)

The create handler forwards only `name` (required), `schedule` (required;
syntaxes below), `prompt`, `deliver` (default `"local"`), `skills`, `repeat`
(int), and — new — `timezone`, `paused`, `paused_reason` (source-derived).
**Silently dropped** (verified): `script`, `no_agent`, `model`, `provider`,
`base_url`, `workdir`, `context_from` — they stay `null`/`false`. They are
CLI/config-only.

PATCH accepts `name, schedule, prompt, deliver, skills, skill, repeat, enabled,
timezone` (source-derived). Other keys are silently dropped (verified for
`model`/`workdir`), and a body with only other keys → `400 "No valid fields to
update"`. A bad `schedule` on PATCH → `400`.

**`deliver` is not validated**: a bogus target (`"bogus:1"`) is stored verbatim
with `200`.

```sh
toys gateway probe POST /api/jobs \
  --body '{"name":"probe","schedule":"every 2h","prompt":"do a thing"}'
```

#### Job entity

```json
{
  "id": "a3417f43b8d4",
  "name": "probe",
  "prompt": "do a thing",
  "skills": [], "skill": null,
  "model": null, "provider": null, "base_url": null,
  "script": null, "no_agent": false,
  "monitor_script": null, "monitor_url": null, "monitor_state": null,
  "context_from": null,
  "schedule": { "kind": "cron", "expr": "0 3 1 1 *", "display": "0 3 1 1 *" },
  "schedule_display": "0 3 1 1 *",
  "repeat": { "times": null, "completed": 0 },
  "enabled": true, "state": "scheduled",
  "paused_at": null, "paused_reason": null,
  "created_at": "2026-12-06T17:59:01.412783-08:00",
  "next_run_at": "2027-01-01T03:00:00-08:00",
  "last_run_at": null,
  "last_status": null, "last_error": null,
  "last_delivery_error": null, "last_delivery_unverified": null,
  "last_failure": null, "failure_streak": 0,
  "deliver": "local",
  "origin": { "platform": "api_server", "chat_id": "api", "source_ip": "127.0.0.1",
              "peer_ip": "127.0.0.1", "user_agent": "http.rb/6.0.5" },
  "enabled_toolsets": null, "workdir": null
}
```

| Field | Type | Notes |
|-------|------|-------|
| `id` | string | **12 lowercase hex** (no prefix). |
| `name` | string | **Required on create.** ≤ 200 chars. |
| `prompt` | string\|null | Task instruction. ≤ 5000 chars. |
| `skills` / `skill` | array / string\|null | Attached skill names vs. a separate scalar slot. |
| `model` / `provider` / `base_url` | string\|null | Per-job LLM override. **Read-only via this API.** |
| `script` | string\|null | Path under `~/.hermes/scripts/`; its stdout is injected into the prompt. Read-only via this API. |
| `no_agent` | boolean | Skip the LLM; deliver `script` stdout verbatim. Read-only via this API. |
| `monitor_script` / `monitor_url` / `monitor_state` | string\|null / string\|null / object\|null | **New.** Watchdog/monitor configuration. Always `null` via this API. **(Shape unprobed.)** |
| `context_from` | string\|null | **(Unprobed.)** |
| `schedule` | object | Tagged union on `kind` — see below. |
| `schedule_display` | string | Mirrors `schedule.display`. |
| `repeat` | object | `{ "times": int\|null, "completed": int }`. One-shot jobs get `times: 1`. |
| `enabled` | boolean | `false` while paused or completed. |
| `state` | string | `scheduled`, `paused`, **`completed`** (exhausted), `error` (next run not computable). The last two are source-derived. |
| `paused_at` / `paused_reason` | string\|null | Set on pause, cleared on resume. |
| `created_at` / `next_run_at` / `last_run_at` | string\|null | **ISO-8601 with offset** (contrast Runs' epoch floats). `next_run_at` is `null` once completed. |
| `last_status` | string\|null | `"ok"` \| `"error"` \| `null` (before first run); source-derived also `delivery_failed`, `cancelled`, `blocked_config`. |
| `last_error` | string\|null | **Exception-prefixed**, e.g. `"RuntimeError: HTTP 401: invalid x-api-key"` (contrast a run's bare `error`). Redacted, ≤ 2000 chars. |
| `last_delivery_error` | string\|null | Delivery outcome. `null` when the agent fails before delivery. |
| `last_delivery_unverified` | array\|null | A **list of target strings** (e.g. `["slack:C0123456"]`) whose delivery wasn't confirmed, or `null` (source-derived: `hermes_cli/cron.py` and the relay tests; the earlier `string\|null` was wrong). |
| `last_failure` | object\|null | **New.** `{ "at": <ISO-8601>, "detail": <same text as last_error> }`. Sticky across later successes (source-derived). |
| `failure_streak` | int | **New.** Consecutive failed runs. |
| `last_run_silent` | boolean | **v1.0.** Whether the last run produced nothing to show: `true` after a `[SILENT]` reply, `false` after an ordinary one (also `true` for a monitor with no change or an empty script run; source-derived). **Absent until the job has run** on v1.0. |
| `deliver` | string | `origin`, `local`, `telegram`, `discord`, `signal`, `platform:chat_id`, …. **Defaults to `"local"`.** Not validated. |
| `origin` | object | **Now populated** on API-created jobs: `{ platform: "api_server", chat_id: "api", source_ip?, peer_ip?, forwarded_for?, real_ip?, user_agent?, peer_principal? }`. |
| `enabled_toolsets` | array\|null | Always `null` via this API. |
| `workdir` | string\|null | Read-only via this API. |
| `timezone` | string | **New; present only when set** (e.g. `"America/New_York"`). Cron/weekly schedules compute `next_run_at` in that zone. |
| `latest_execution` / `live_execution` | object\|null | **List responses only.** `latest_execution` is the newest row of any status (`null` if never run); `live_execution` is the newest `claimed`/`running` row (`null` when idle). A `cron/executions` row (source-derived, `cron/executions.py`); see below. |

**Execution row** (`latest_execution` / `live_execution`; source-derived):

| Field | Type | Notes |
|-------|------|-------|
| `id` / `job_id` | string | |
| `source` | string | |
| `status` | string | `claimed`, `running`, `completed`, `failed`, `unknown`, `cancelled`, `missed`. |
| `claimed_at` | string | ISO-8601. |
| `started_at` / `finished_at` | string\|null | ISO-8601. |
| `error` | string\|null | |
| `process_id` | string | |
| `pid` | int | |
| `process_started_at` | int\|null | |
| `handoff_pending` | int | SQLite **`0`/`1` integer**, not a JSON boolean. |
| `handoff_started_at` | float\|null | Epoch seconds. |

**`profile` was removed** from the entity. Further optional keys appear only when
set (source-derived): `grace_minutes`, `catch_up`, `wrap_response`,
`reasoning_effort`, `failure_deliver`, `interpreter`, `attach_to_session`, and
transient `manual_run_at` / `manual_run_prompt` / `fire_claim` / `run_claim`.
v1.0 adds `jitter_seconds` (int, 1–3600: a fixed late start per cron slot),
`paused_draft`, `skip_missed_on_resume` and `skip_missed_resumed_at`. None of
them can be set through this API: create drops `jitter_seconds` silently, and a
PATCH with nothing else is `400` "No valid fields to update" (both observed).

#### Schedule object (tagged union on `kind`)

The `schedule` **string** is parsed into one of three stored shapes. **The
parsing of a bare duration changed** — `"30m"` is now **recurring**:

| Input | Stored `schedule` | `repeat.times` |
|-------|-------------------|----------------|
| `"30m"` (bare duration) | `{ kind: "interval", minutes: 30, display: "every 30m" }` | `null` |
| `"every 2h"` | `{ kind: "interval", minutes: 120, display: "every 120m" }` | `null` |
| `"in 2h"` | `{ kind: "once", run_at: <ISO-8601>, display: "once in 2h" }` | `1` |
| `"2027-02-03T14:00:00"` | `{ kind: "once", run_at: "2027-02-03T14:00:00-08:00", display: "once at 2027-02-03 14:00" }` | `1` |
| `"every monday 9am"` | `{ kind: "cron", expr: "0 9 * * 1", display: "every monday 9am" }` | `null` |
| `"weekdays at 9am"` | `{ kind: "cron", expr: "0 9 * * 1-5", display: "weekdays at 9am" }` | `null` |
| `"0 9 * * *"` | `{ kind: "cron", expr: "0 9 * * *", display: "0 9 * * *" }` | `null` |

`display` is no longer always the input string. An absolute timestamp without an
offset is read in the **job's `timezone`** when one is set, else in the server's
configured zone (v1.0). v0.23 used the server's zone even when
`timezone` was set (observed), so the same create request can name a different
instant on the two versions; send an explicit offset to avoid that.

With **neither** zone configured, the server applies its **current** UTC offset,
not the one in force on the target date. On a Pacific-time host in December,
`"2027-06-01T09:00:00"` was stored as `09:00:00-08:00`, which is 10:00 local
daylight time (observed on v1.0.8; v0.23 has the same code). Setting `timezone`
or sending an offset avoids this too.

#### Run lifecycle

- `scheduled` — active, waiting for `next_run_at`. `paused` — via `/pause`;
  `/resume` returns it to `scheduled` and recomputes `next_run_at`.
- **Exhausted jobs are no longer deleted** (source-derived; changed from
  2026-05): a fired `once` job or a capped recurring job that reaches
  `repeat.times` is kept as `state: "completed"`, `enabled: false`, `next_run_at:
  null`. It drops off the default list (it is disabled) but `GET` still works
  until a retention sweep prunes it.
- An **uncapped recurring** job increments `repeat.completed` and stays
  `scheduled`.
- A **successful run** sets `last_run_at`, `last_status: "ok"`, and bumps
  `repeat.completed`.
- A **failed scheduled run** sets `last_status: "error"`, `last_error`,
  `last_failure`, and increments `failure_streak`; a recurring job stays
  `scheduled`. A failed **`/run` extra fire** (verified) records the same fields
  but leaves `repeat.completed` unchanged.
- **The scheduler is asynchronous:** it picks up due jobs on a later tick, not
  instantly. It also fires overdue jobs on startup (carried over, not re-verified).

### Sessions — `/api/sessions*`

CRUD over the gateway's **sessions**: the rows that hold a conversation
transcript in `state.db`. Note the `/api` prefix. The same rows underlie chat's
`X-Hermes-Session-Id`, a run's `session_id` and a Responses chain (see Sessions
and the other surfaces, below). Session chat has its own section after this one.

Feature flags: `session_resources`, `session_fork`, `session_model_lock`
(chat: `session_chat`, `session_chat_streaming`). All static `true`.

Endpoints:

- **GET `/api/sessions`** — list.
- **POST `/api/sessions`** — create; `201`.
- **GET `/api/sessions/{id}`** — fetch.
- **PATCH `/api/sessions/{id}`** — update sidebar metadata and end a session.
- **DELETE `/api/sessions/{id}`** — hard delete.
- **GET `/api/sessions/{id}/messages`** — the transcript.
- **GET `/api/sessions/{id}/messages/{message_id}`** — one transcript row in
  full (v1.0).
- **POST `/api/sessions/{id}/fork`** — branch a copy; `201`.
- **POST `/api/sessions/{id}/model`** — model lock (desktop-picker plumbing).

None of the CRUD handlers goes through run admission, so the drain and
concurrency `503`/`429` refusals don't apply to them (source-derived).

#### Session object

Single-session responses (get, create, PATCH, fork) wrap it:

```json
{
  "object": "hermes.session",
  "session": {
    "id": "wf-research-a", "source": "api_server", "user_id": "api",
    "model": "claude-sonnet-5-5", "title": "wf-research-a",
    "started_at": 1797529935.3550851, "ended_at": null, "end_reason": null,
    "message_count": 5, "tool_call_count": 1, "api_call_count": 2,
    "input_tokens": 6, "output_tokens": 55, "cache_read_tokens": 28326,
    "cache_write_tokens": 2856, "reasoning_tokens": 0,
    "estimated_cost_usd": 0.0105346, "actual_cost_usd": null,
    "parent_session_id": null, "pinned": false, "archived": false, "hidden": false,
    "has_system_prompt": true, "has_model_config": true, "is_internal_child": false
  }
}
```

The projection is a fixed whitelist (source-derived).

| Field | Type | Notes |
|-------|------|-------|
| `id` | string | Client-chosen, or minted `api_<unix seconds>_<8 hex>`. Ids from other surfaces look different (see below). |
| `source` | string | `api_server` for every API-made session. Others seen in the list: `cron`, `local`, `cli`. |
| `user_id` | string\|null | `null` on a fresh create; `"api"` after a turn. |
| `model` | string\|null | `null` until set by create, a turn, or a model lock. |
| `title` | string\|null | **Unique** across live sessions. |
| `started_at` / `ended_at` | float\|null | Epoch seconds. |
| `end_reason` | string\|null | `"branched"` after a fork; any string via PATCH. |
| `message_count` | int | Counts the `session_meta` row too. |
| `tool_call_count`, `api_call_count` | int | |
| `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_write_tokens`, `reasoning_tokens` | int | |
| `estimated_cost_usd` / `actual_cost_usd` | float\|null | |
| `parent_session_id` | string\|null | Fork (or compression/delegate) parent. Becomes `null` when the parent is deleted. |
| `pinned`, `archived`, `hidden` | boolean | Desktop-sidebar flags. |
| `has_system_prompt`, `has_model_config` | boolean | Presence only: the system prompt and model config are never exposed. `has_model_config` turns `true` after the first turn. |
| `is_internal_child` | boolean | `true` for delegate (subagent) children; `false` for forks (source-derived). |
| `last_active` | float | **List rows only.** |
| `preview` | string | **List rows only.** The first user turn, truncated to ~60 chars with `...`; `""` when none. |
| `_lineage_root_id` | string | List rows only, for a compression root shown as its tip (source-derived; not seen live). |

Never returned: `unread` (writable by PATCH but write-only), the system
prompt, the model config.

#### List (GET `/api/sessions`)

```json
{ "object": "list", "data": [ { "…session, plus last_active and preview…": "" } ],
  "limit": 2, "offset": 0, "has_more": true }
```

| Param | Behavior |
|-------|----------|
| `limit` | Default **50**, clamped to **200**. A bad value silently becomes the default. `limit=0` gives an empty page with `has_more: true`. |
| `offset` | Default 0. A bad value silently becomes 0. |
| `source` | Exact source filter. An unknown source gives an empty list. |
| `include_children` | Bool-ish, default false. When true, also lists delegate children and compression continuations (source-derived). **Forks are listed either way.** |
| `title` | **Exact** (trimmed) title match. Exists for `hermes peer dm`. |
| `include_hidden` | Honored **only with `title`**. |

- Ordered by last activity, newest first.
- **No total count.** Hidden rows are excluded, and **archived rows are never
  matched by the window** (not even with `title` + `include_hidden`). But an
  archived row that is also **pinned** is still appended by the pinned
  back-fill below, so it shows on every page (observed live).
- **Pinned rows break the paging.** Every pinned session is appended to
  **every** page after the window, so a page can exceed `limit` and repeats the
  same pinned rows. `has_more` is computed as "non-pinned rows returned ≥
  `limit`", so it is a **false negative** when a pinned row falls inside the
  window. Observed with one pinned row at index 3 and `limit=1`: offsets 2 and 4
  gave `has_more: true`, offset 3 gave `[<pinned>]` and `has_more: false`. A
  pager must dedupe by `id` and can't trust `has_more: false` alone.
  Mechanics (source-derived): the window is `ORDER BY last activity DESC,
  started_at DESC, id DESC LIMIT/OFFSET` over all filtered rows, pinned
  included; a separate unlimited query then adds every pinned row not already
  in the window, after the window rows, in `started_at DESC` order (archived
  pins included). An in-window pinned row is indistinguishable from an appended
  one, so the only certain end signal is a page shorter than `limit`.
- Ordering is deterministic, but a session that gets a turn jumps to the front,
  so offset paging during activity can repeat or skip rows (source-derived).

#### Create (POST `/api/sessions`)

The body must be a JSON object (else `400`, `code: null`). Unknown keys are
ignored (source-derived).

| Field | Behavior |
|-------|----------|
| `id` (alias `session_id`) | Optional; minted when absent or empty. Surrounding whitespace is stripped (source-derived). Other characters such as `?`, `#`, `%` and spaces are allowed, and route fine when percent-encoded in later paths (observed). `\r`, `\n`, NUL or a path-unsafe value (`../x`) → `400 invalid_session_id`; over **256** chars → `400 invalid_session_id` "Session ID too long". |
| `title` | Optional. A title held by a live session → **`400 invalid_title`** ("Title 'X' is already in use by session Y"), and nothing is created. |
| `system_prompt` | Optional string, persisted for later turns; non-string → `400 invalid_system_prompt`. |
| `source` | Optional; normalized to one of `api_server, hermes_browser, cli, telegram, discord, slack, desktop, dashboard`; **anything else silently becomes `api_server`**. A non-API source makes the session refuse API turns (see Session chat). |
| `model` (alias `model_id`), `provider` (alias `provider_id`) | Optional. `provider::model` is split. The `/v1/models` id is dropped. Any model or provider writes an unconfirmed model lock. |
| `require_model_lock` | Bool-ish. Confirms the lock; without a model → `400 missing_model`; unroutable → `409 model_lock_unavailable` (source-derived; the same check was verified on `/model`). |
| `model_options` | Object stored in the lock (source-derived). |

- `201` with the session object (no `last_active`/`preview`), zero counters.
- **Duplicate id** → `409 session_exists` "Session already exists: <id>".
- **A deleted id is retired for good**: re-creating it → `409 session_deleted`
  "Session was deleted; its id cannot be reused: <id>".
- An empty new session appears in the list with `preview: ""`.
- The existence check, insert and title write are one transaction
  (source-derived).
- **Trap:** a create with `title: "Bot Chat"` and no `id` is diverted to the
  peer-DM "Bot Chat" path, with different behavior and errors
  (`400 bot_chat_parameters_unsupported`) (source-derived).

#### Get, update, delete (`/api/sessions/{id}`)

**GET** returns the session object; unknown id → `404 session_not_found`
"Session not found: <id>". Hidden sessions (and delegate children) are still
gettable by id.

**PATCH** accepts exactly these keys; any other → `400
unsupported_session_field` ("Unsupported session fields: model"). Unknown id is
checked **first** (`404` even with a bad body). `{}` is a no-op `200`. Returns
the updated session object.

| Field | Behavior |
|-------|----------|
| `title` | String, or `null` to clear. Conflict → `400 invalid_title`. |
| `pinned` | Strict JSON boolean (else `400 invalid_session_field` "'pinned' must be a boolean"). **`pinned: true` clears `hidden`.** |
| `archived` | Boolean. Archived rows vanish from every listing (unless also pinned); `false` restores. |
| `hidden` | Boolean. Hidden rows leave the default list. |
| `unread` | Boolean. Accepted but **never returned**. |
| `end_reason` | A non-empty string ends the session (sets `ended_at`). **First wins**: a later value doesn't change it, `""` doesn't clear it, and nothing un-ends a session. |

Fields are written one at a time, **not in one transaction**: a title conflict
fails before anything is written, but a later failure could leave earlier
fields applied (source-derived).

**DELETE** (no body) → `200 {"object": "hermes.session.deleted", "id": "…",
"deleted": true}`.

- A second DELETE → `404 session_not_found` (not an idempotent `200`).
- **Hard delete** of the row, its compression lineage and delegate children,
  its transcript and its routing entries, so a chat platform can't resurrect it
  (source-derived). The id is then retired (see Create).
- **Fork children survive**; their `parent_session_id` becomes `null`.
- A session with a live turn → `409 session_active_turn` (source-derived). A
  queued or unsettled admission likely surfaces as a bare `500`
  (unverified).

#### Messages (GET `/api/sessions/{id}/messages`)

A different paging idiom from the list:

```json
{ "object": "list", "session_id": "wf-research-a", "data": [ { "…message…": "" } ],
  "pagination": { "limit": 500, "offset": 0, "order": "latest", "returned": 5 } }
```

| Param | Behavior |
|-------|----------|
| `limit` | Max 500. **Absent → 500 and default order `latest`; present → default order `oldest`.** Negative or non-integer → **`400 invalid_pagination`** (strict, unlike the list). |
| `offset` | Default 0; bad → `400 invalid_pagination`. |
| `order` | `oldest` \| `latest`; anything else → `400 invalid_pagination` "order must be one of: oldest, latest". |
| `include_compacted` | Bool-ish; includes compacted-away rows (source-derived; no difference on an uncompressed session). |
| `before_cursor` | v1.0. A `next_cursor` from an earlier page; returns the page just before it. See Cursor paging. |
| `tool_preview_chars` | v1.0. Integer 1–65536, else `400 invalid_pagination`. Shortens long tool output. See Tool previews. |

Rows in a page are **always chronological**; `order` only picks which end
`offset` counts from. With messages `[606, 608, 609, 611, 612]`:
`limit=2&offset=1` → `[608, 609]`; `order=latest&limit=2&offset=1` → `[609,
611]`; `offset=4` → `[606]`. On v0.23, and on `oldest` pages in any version,
there is no `has_more` or total: the end is `returned < limit`.

**Cursor paging** (v1.0). A **latest-order** page adds two keys to `pagination`:
`has_more` (boolean) and `next_cursor` (opaque string; `null` on the last page).
Pass `next_cursor` back as `before_cursor` for the next older page. Unlike a
`latest` offset, a cursor doesn't shift when new messages arrive: after another
turn, the same cursor returned the same rows and the same offset didn't.

- `before_cursor` implies `order=latest`. With `order=oldest`, or an `offset`
  above 0, it is `400 invalid_pagination`. `offset=0` is fine.
- `include_compacted` must match the page that issued the cursor, and the cursor
  must come from the same conversation, else `400 invalid_pagination`.
- **v0.23 ignores the parameter** and returns the newest page again
  (source-derived), so a client must follow a cursor only when the server
  supplied one.

**Tool previews** (v1.0). With `tool_preview_chars`, a `tool` row whose text is
longer than that comes back shortened, with `content_truncated: true`,
`content_bytes` and `content_chars` (the sizes of the full `content`). The three
keys are **absent** on every other row, unlike the `null`-filled rest.

- The limit isn't a cap on `content`. A `terminal` result stayed **valid JSON**
  with only its long string value cut to the limit: at 5, `{"output":"",
  "error":"BLOCK","exit_code":-1,"status":"blocked"}`. So check
  `content_truncated`; a parse failure won't reveal a shortened row.
- **Only some tools get that treatment** (source-derived): `terminal`,
  `execute_code`, `read_file`, `search_files` and `browser_snapshot`, and only
  when the result is a JSON object with a known text body. The preview is
  rebuilt from a fixed list of keys, so **other keys are lost**. Every other
  shortened result is cut as raw text, so JSON there usually no longer parses.
- Structured results (file edits, `todo`, `clarify`, images, delegation and
  similar) and rows without a `tool_name` are never shortened (source-derived).

**One message** (GET `/api/sessions/{id}/messages/{message_id}`; v1.0) returns a
row in full, for expanding a preview:

```json
{ "object": "hermes.message", "session_id": "wf-research-a", "data": { "…message…": "" } }
```

`data` is the same object as the unshortened list row. The route finds
compacted-away rows and ancestors' rows too (source-derived). It hides a `user`
row that in-place compaction merged from several turns, though a list without
`include_compacted` can return that row, so its id can be a `404` here
(source-derived). A
missing, non-numeric or foreign id → `404 message_not_found`; an unknown session
→ `404 session_not_found`. On v0.23 the route doesn't exist, so the `404` is the
router's bare text.

The path id is resolved to the conversation's current tip, and a compressed
conversation's transcript spans its ancestors, so the top-level `session_id`
and `data[].session_id` can differ from the path id (source-derived; not
reproduced live). Forks are not followed: a fork holds its own copy. Unknown
session → `404 session_not_found`.

**Message object.** Every key of the whitelist is present, `null`-filled:

```json
[
  { "id": 606, "session_id": "wf-research-a", "role": "user",
    "content": "Run the shell command date, then reply with just ok.",
    "tool_call_id": null, "tool_calls": null, "tool_name": null,
    "timestamp": 1797529951.046559, "token_count": null, "finish_reason": null,
    "reasoning": null, "reasoning_content": null, "display_kind": "internal_notification" },
  { "id": 608, "role": "assistant", "content": "", "finish_reason": "tool_calls",
    "tool_calls": [ { "id": "toolu_015q…", "call_id": "toolu_015q…",
                      "response_item_id": "fc_toolu_015q…", "type": "function",
                      "function": { "name": "terminal", "arguments": "{\"command\": \"date\"}" } } ] },
  { "id": 609, "role": "tool", "tool_call_id": "toolu_015q…", "tool_name": "terminal",
    "content": "{\"output\": \"Thu Dec 17 09:52:32 PST 2026\", \"exit_code\": 0, \"error\": null}" },
  { "id": 611, "role": "assistant", "content": "ok", "finish_reason": "stop" },
  { "id": 612, "role": "session_meta", "content": null }
]
```

(Abridged: the later rows carry the same full key set.)

- `id` is an **integer**, increasing across the whole DB, so **not
  contiguous** within a session.
- Roles: `user`, `assistant`, `tool`, and **`session_meta`** (`content: null`).
  Tolerate unknown roles.
- `tool_calls` items add `call_id` and `response_item_id` to the OpenAI shape.
  A tool row's `content` is the raw tool-result string.
- **`display_kind` quirk:** a genuine user turn sent through session chat came
  back `"internal_notification"`, a value meant for injected background
  notices. Don't filter user rows on it. Compaction handoff rows have
  `display_kind: "hidden"` and `content: ""` (source-derived).

#### Fork (POST `/api/sessions/{id}/fork`)

**A JSON object body is required**: no body → `400` "Invalid JSON in request
body"; `{}` works.

| Field | Behavior |
|-------|----------|
| `id` (alias `session_id`) | Optional; minted otherwise. Only `\r\n\0` is rejected (no length or path check, unlike create) (source-derived). Taken → `409 session_exists`. |
| `title` | Optional. Default `"<source title> #N"` (`"wf-research-a #2"`), or base `"fork"` when the source is untitled. |

Effects: creates the child with `parent_session_id` = the source, the source's
model and system prompt, and a **copy of the transcript** (new message ids;
message and tool-call counts copied, token and cost counters zeroed). It then
**ends the source** with `end_reason: "branched"`. Returns `201` with the
child. An ended source can be forked again, so siblings are possible. Unknown
source → `404 session_not_found`.

Lineage visible to a client: only the child's `parent_session_id` and the
source's `end_reason`. There is **no list-children endpoint**.

Sharp edges:

- **A title conflict leaves a half-made fork.** The title is applied last, so
  `400 invalid_title` comes back after the child exists (untitled, with the
  transcript) and the source has ended.
- **A fork onto a deleted id** → a bare-text `500` ("Server got itself in
  trouble"). No child is created and the source is not ended.

#### Model lock (POST `/api/sessions/{id}/model`)

The backend of the desktop/browser model picker ("backend-ack a Browser model
lock"). Body as on create (`model`, `provider`, `provider::model`,
`model_options`), with the lock always confirmed:

```json
{
  "object": "hermes.session.model_lock",
  "session_id": "wf-research-d",
  "runtime": { "provider": "anthropic", "model": "claude-sonnet-5-5", "route_source": "raw_request",
               "requested": { "provider": "anthropic", "model": "claude-sonnet-5-5" },
               "model_lock": "accepted" }
}
```

- `{}` or only the `/v1/models` id → `400 missing_model`; a provider alone →
  `409 model_lock_unavailable` ("…refusing silent global fallback"); unknown
  session → `404`; a persistence failure → `500 model_lock_persistence_failed`
  (source-derived).
- **No validation of the model name**: a nonexistent model was accepted.
- It persists the lock and **overwrites the session's `model`**. Only session
  chat reads the lock: later session-chat turns that name no model use it, and
  an unconfirmed request model can't replace it. Chat completions, Responses
  and runs ignore it (source-derived).
- The same effect is reachable per turn through session chat's (or create's)
  `model`/`provider`/`require_model_lock` fields.

#### Errors

All use the nested envelope with `type: "invalid_request_error"`, `param:
null` and the `code` shown, except where noted.

| Status | `code` | Where |
|--------|--------|-------|
| `400` | `null` | Invalid JSON or non-object body (create, PATCH, fork, model) |
| `400` | `invalid_session_id` | create (bad characters, path-unsafe, > 256 chars), fork (bad characters) |
| `400` | `invalid_title` | create, PATCH, fork: title in use |
| `400` | `invalid_system_prompt` | create |
| `400` | `missing_model` | create with `require_model_lock`, model lock |
| `400` | `unsupported_session_field` / `invalid_session_field` | PATCH |
| `400` | `invalid_pagination` | messages |
| `404` | `session_not_found` | any `/{id}` route on an unknown id |
| `409` | `session_exists` | create, fork |
| `409` | `session_deleted` | create with a retired id |
| `409` | `session_active_turn` | DELETE during a live turn (source-derived) |
| `409` | `model_lock_unavailable` | create, model lock |
| `500` | `model_lock_persistence_failed` | model lock (source-derived) |
| `500` | bare text | fork onto a deleted id |
| `503` | `session_db_unavailable` | Store can't be opened: list, create, get, PATCH, DELETE, fork (source-derived). Messages lacks the check and would `500`. |

Plus the shared `401 gateway_auth_failed` and the router's bare-text
`405`.

#### Sessions and the other surfaces

**One table, many doors.** Session chat, chat completions with
`X-Hermes-Session-Id`, runs with `session_id`, and Responses chains all admit
turns onto rows of the **same** sessions table. Turns from every surface land
in the row's `/messages` and its counters, and every such row is listed by
`GET /api/sessions` with `source: "api_server"`, with no per-surface marker
(verified by cross-checks on one session; mechanism source-derived).

| Surface | Picks the row by | Loads context from | Creates the row? |
|---------|------------------|--------------------|------------------|
| Session chat | the path id | the session transcript | **No** (`404`) |
| Chat completions | `X-Hermes-Session-Id`, else a derived `api-<16 hex>` | the transcript when the header is sent, else the request's `messages` | yes |
| Responses | the previous response's stored session, else the `X-Hermes-Session-Key` session, else a new UUID (`response-<hex>` with an `Idempotency-Key`) | the **response store's snapshot** of the previous response, **not** the transcript | yes |
| Runs | body `session_id`, else the chained response's session, else the `X-Hermes-Session-Key` session, else the `run_id` itself | the transcript, when a session was selected and there's no `previous_response_id` | yes |

(Source-derived; the session-chat, chat-header, runs and Responses cases were
each cross-checked live.) The id shape tells the door apart: `api-<hex>` from
chat, a UUID (or `response-<hex>`) from Responses, `run_<hex>` from runs,
`api_<epoch>_<hex>` or the caller's id from `POST /api/sessions`.

**Responses chains diverge from the transcript** (verified by token
accounting). A session-chat turn carrying ~2,100 tokens of filler, added to a
session that a Responses `conversation` had created, raised that turn's
`input_tokens` to 17655. The next Responses turn on the same conversation used
the **same session id** but had `input_tokens` 15546 (the baseline plus the
first turn only), even though its rows were still written to the shared
session. So a session and a Responses conversation are **not interchangeable
handles**: mixing Responses with a transcript-loading surface on one session
gives each surface a different history.

What each name is:

- **Session id** (`X-Hermes-Session-Id`, a run's `session_id`, the `/api/sessions`
  id): the row id.
- **`X-Hermes-Session-Key`**: a declared conversation name that maps to a row
  and scopes long-term memory. Responses and runs bind or select through it;
  session chat only echoes it (source-derived).
- **Responses `conversation`**: a name in the separate response store that
  points at the latest response id. It reaches a session only through that
  response, and is a different namespace from both of the above
  (source-derived).

Continuing across surfaces: a row made by `POST /api/sessions` can be continued
by session chat, chat (header) and runs (`session_id`), but **not directly by
Responses**, which can't name a session id (binding it through
`X-Hermes-Session-Key` first is unverified). A Responses-made row can be
continued by session chat (verified) and the others, with the snapshot caveat.
A **non-API row** (`cli`, `telegram`, or created with such a `source`) is
**refused by every API door** (`409 permission_denied` on session chat;
source-derived elsewhere).

**Not yet verified:** what a Responses chain does after its session is deleted
(source suggests a refusal, since a retired id refuses every later turn); and
whether a turn on an ended (`branched`) session reopens it.

### Session chat — `POST /api/sessions/{id}/chat`, `POST /api/sessions/{id}/chat/stream`

Runs one agent turn on an **existing** session (it is never created on demand:
unknown id → `404 session_not_found`, on the stream route **before** the SSE
opens). Context comes from the session's stored transcript. Flags:
`session_chat`, `session_chat_streaming`.

#### Request

Both routes share one prelude (source-derived).

| Field | Type | Notes |
|-------|------|-------|
| `message` (alias `input`) | string\|array | **Required**. An array takes chat-completions content parts (images) (source-derived). Missing or empty → `400 missing_message` "Missing 'message' field". |
| `system_message` (alias `instructions`) | string | Optional, **this turn only**: not persisted (the stored system prompt comes from create) (source-derived). Non-string → `400 invalid_system_message`. |
| `author` | object | Optional; labels the turn for memory attribution. Non-object → `400 invalid_author` "author must be an object". |
| `model` / `model_id`, `provider` / `provider_id`, `model_options`, `require_model_lock` | | Runtime selection, as on create. A confirmed session lock wins over body values (source-derived). |

Headers: see Session & memory headers (the path picks the session; a session
key is only echoed). **`Idempotency-Key` is ignored**: a repeat runs a second
turn.

Refusals before any turn runs:

| Case | Response |
|------|----------|
| Unknown session | `404 session_not_found` |
| Session with a non-API `source` (`cli`, `telegram`, …) | sync: **`409 permission_denied`** (message `"permission_denied"`). Stream: `200`, then an `error` event. No model call either way. |
| Concurrency cap | `429 rate_limit_exceeded`, `Retry-After: 1`; the **same** counter as chat, Responses and runs (source-derived) |
| Gateway draining, other authority refusals (sync) | as elsewhere: `invalid_params` → `400`; `runtime_draining` / `storage_unavailable` / `chain_moved` → `503` with `Retry-After: 1`; `admission_queued` → `503` with `x-should-retry: false`; anything else → `409` (source-derived) |

Concurrent turns on **one** session are queued FIFO by the session authority,
not refused (source-derived, not probed).

#### Sync response (POST `…/chat`)

`200`, with `X-Hermes-Session-Id` (and `X-Hermes-Session-Key` when sent):

```json
{
  "object": "hermes.session.chat.completion",
  "status": "completed",
  "session_id": "wf-research-sc1",
  "message": { "role": "assistant", "content": "ok" },
  "usage": { "input_tokens": 15535, "output_tokens": 4, "total_tokens": 15539 },
  "runtime": { "provider": "", "model": "", "route_source": "global",
               "requested": { "provider": "", "model": "" } }
}
```

- `usage` uses **Responses-style** `input_tokens`/`output_tokens`; extra keys may
  appear (source-derived).
- `status` is `completed | failed | incomplete | cancelled`. **A failed or
  partial turn is still `200`**, with no `error` field, no `502` and no
  `X-Hermes-Completed`/`X-Hermes-Partial` headers (contrast chat completions):
  `status` is the only signal (source-derived).
- `session_id` is the **effective** id, which differs from the path id after a
  mid-turn compression (source-derived).
- `runtime.model_lock` (`"accepted" | "confirmed"`) appears when a lock is
  active (source-derived).
- The server **retries a transient failure once** on the same session, without
  re-appending the user message (source-derived).
- The sync route has **no approval hook and exposes no run id**: a gated
  command can't be answered. On v1.0 it resolves at once from
  `approvals.unattended_mode`, `deny` by default (observed; see Chat › Turns
  nobody can answer). On v0.23 it would park until the approval timeout and
  fail closed (source-derived, not probed).

#### Stream (POST `…/chat/stream`)

`200 text/event-stream` with the session headers. Every frame is `event:
<name>` + `data: <json>`. Every payload carries **`session_id`, `run_id`
(`run_` + 32 hex), `seq` (1-based) and `ts` (epoch float)**. There are no
`id:` lines and no `[DONE]`; the stream always ends with **`event: done`**,
then closes. Observed once: the security response headers were **absent** on
this SSE response (not compared with the other streams).

Text-only turn (verbatim except `runtime`, which was the sync example's):

```
event: run.started
data: {"user_message": {"role": "user", "content": "reply with ok"}, "runtime": {…}, "session_id": "wf-research-sc1", "run_id": "run_0b82da084225489f8aaab4b3d6daa627", "seq": 1, "ts": 1797529951.774912}

event: message.started
data: {"message": {"id": "msg_2a04a8f47bd345fcb7fa22fdfee14bff", "role": "assistant"}, "session_id": "wf-research-sc1", "run_id": "run_0b82…", "seq": 2, "ts": 1797529951.7749288}

event: assistant.delta
data: {"message_id": "msg_2a04…", "delta": "ok", "session_id": "wf-research-sc1", "run_id": "run_0b82…", "seq": 3, "ts": 1797529952.7847989}

event: assistant.completed
data: {"session_id": "wf-research-sc1", "message_id": "msg_2a04…", "content": "ok", "completed": true, "partial": false, "interrupted": false, "runtime": {…}, "run_id": "run_0b82…", "seq": 4, "ts": 1797529952.822847}

event: run.completed
data: {"session_id": "wf-research-sc1", "message_id": "msg_2a04…", "completed": true, "partial": false, "interrupted": false, "messages": [{"role": "assistant", "content": "ok", "timestamp": 1797529952.7930398, "finish_reason": "stop", "reasoning": null}], "usage": {"input_tokens": 15546, "output_tokens": 4, "total_tokens": 15550}, "runtime": {…}, "run_id": "run_0b82…", "seq": 5, "ts": 1797529952.8228521}

event: done
data: {"session_id": "wf-research-sc1", "run_id": "run_0b82…", "seq": 6, "ts": 1797529952.822874}
```

A tool turn inserts `tool.started` (`tool_name: "terminal"`, `preview: "date"`,
`args: {"command": "date"}`) and then `tool.completed` (`preview: null, args:
null`) between `message.started` and the deltas.

**Event catalog** (payload beyond the envelope):

| Event | Payload | Notes |
|-------|---------|-------|
| `run.started` | `user_message: {role, content}`, `runtime` | Always first. |
| `message.started` | `message: {id, role: "assistant"}` | Always second. |
| `assistant.delta` | `message_id`, `delta` | Text deltas. |
| `assistant.commentary` | `message_id`, `text`, `already_streamed` | Mid-turn commentary, kept out of `assistant.completed` (source-derived). |
| `tool.started` | `message_id`, `tool_name`, `preview`, `args`; optional `tool_call_id` | `tool_call_id` (`toolu_…`) is new in v1.0 and omitted when the runtime has none (source-derived); v0.23 never sent one. |
| `tool.completed` / `tool.failed` | `message_id`, `tool_name`, `preview`, `args`; optional `tool_call_id` | Pair with `tool.started` by `tool_call_id`, not name: parallel calls of one tool finish in any order. The **result** verdict: `tool.failed` for an error result (a denied approval, a non-zero exit). `preview`/`args` are `null`. |
| `tool.progress` | `message_id`, `tool_name: "_thinking"`, `delta` | Reasoning (source-derived; may never fire on this path). |
| `approval.request` | see below | |
| `assistant.completed` | `message_id`, `content`, `completed`, `partial`, `interrupted`, `runtime`; optional `turn_exit_reason`, `pending_steer` | |
| `run.completed` / `run.failed` / `run.cancelled` | `message_id`, `completed`, `partial`, `interrupted`, `messages[]`, `usage`, `runtime`; optional `turn_exit_reason`, `pending_steer` | The **same fields on all three** (unlike runs' `run.cancelled`). Interrupted → cancelled; failed, partial or not completed → failed (source-derived for the last two). |
| `error` | `message` | Replaces `assistant.completed` and `run.*` when the turn raises or is refused. **No `code`**: a refusal reads `message: "permission_denied"`. |
| `run.queued` | `status`, `delivery_id` | Peer "Bot Chat" handoff only (source-derived). |
| `done` | (envelope only) | Always last, even after `error`. |

There are **no** `hermes.status`, `clarify.request` or `approval.settled`
frames.

Reading the stream:

- **Take the final text from `assistant.completed.content`**, not the joined
  deltas: deltas can carry leading whitespace (`"\n\nThu Dec 17"`) that
  `content` has trimmed.
- **`run.<status>.messages`** is the turn's transcript (assistant and tool
  messages, no user row, the `/messages` shape without ids). The source says it
  exists because accumulated deltas can't reconstruct the text segments before
  tool calls.
- One `message_id` (`msg_` + 32 hex) spans the whole turn, text before and
  after tool calls alike. It is **not** a `/messages` row id.
- A refused turn: `run.started`, `message.started`, `error`
  (`"permission_denied"`), `done`.

**Approval mid-turn** (verified on the deny path; v1.0 adds `created_at` and
`deadline_at`, which this example predates):

```json
{ "execution_generation": 6, "command": "rm -rf /tmp/x", "description": "delete in root path",
  "request_id": "279f4db51a714d129c5eaf19394290ce", "allow_session": true, "allow_permanent": true,
  "event": "approval.request", "run_id": "run_d8656494ee1a45d7a4b770cbda510cfd",
  "timestamp": 1797529973.884595, "message_id": "msg_6379150be0ee450597bc25a7984b098f",
  "choices": ["once", "session", "always", "deny"],
  "session_id": "wf-research-sc1", "seq": 4, "ts": 1797529973.884608 }
```

It is chat completions' rewritten dict (`request_id`, `allow_session`,
`allow_permanent`, no `kind`) plus `message_id` and the session envelope; it
carries both `timestamp` and `ts` and repeats `event`. **Answer it with `POST
/v1/runs/{run_id}/approval`** using the stream's `run_id` and the Runs body
(`{request_id, execution_generation, choice}`), which returned `200 {run_id,
status: "resolved", prompt_id}`. A denial yields `tool.failed`, and the turn
still ends `completed`. Clarify prompts are not forwarded to the stream; one
would show only in the run poll's `pending_controls` (source-derived, not
probed).

**The stream's `run_id` in the Runs API.** `GET /v1/runs/{run_id}` works during
and after the turn (the admission projection: `status`, `session_id`,
`admission_id`, `execution_generation`, `output`, `usage`; `pending_controls`
while waiting). **`GET /v1/runs/{run_id}/events` → `404`**: the stream can't be
resumed, so after a drop, poll the run or read `/messages`. `POST
/v1/runs/{run_id}/stop` should apply (source-derived, not probed).
`execution_generation` counts admissions on the **session** (6 on its sixth
turn). For a refused turn the poll returns the legacy record shape (`status:
"failed"`, `last_event: "run.failed"`, `error: "permission_denied"`).

**Dropping the connection doesn't stop the turn** (observed on v1.0.8, unlike a
Chat stream): it ran on through its next model call and finished normally. Use
the Runs stop route to end one.

**Not yet verified:** whether `tool.progress` reasoning or `assistant.commentary` ever
fire; clarify behavior.

**Compared with the other streams:**

| | Chat completions | Responses | Runs events | Session chat |
|---|---|---|---|---|
| Sequence | none | `sequence_number` (0-based) | `seq` + `id:` | `seq` (1-based), no `id:` |
| Timestamp | `created` | `created_at` | `timestamp` | `ts` |
| Resumable | no | no | yes (`Last-Event-ID`) | **no** |
| Tool events | `hermes.tool.progress` | `function_call` items | `tool.started` / `tool.completed {error}` | `tool.started`, `tool.completed` / `tool.failed` |
| Final text | joined deltas | `response.completed` | `run.completed.output` | `assistant.completed.content` |
| Approval answered at | `/v1/runs/{chatcmpl}/approval` | n/a | `/v1/runs/{run}/approval` (+ `approval.settled`) | `/v1/runs/{run}/approval`, no settled frame |
| `usage` keys | prompt/completion | input/output | input/output | input/output |
| `Idempotency-Key` | honored | honored | honored | **ignored** |

Its closest relative is the Runs vocabulary (`run.*`, `tool.*`, the
`completed`/`partial`/`interrupted` flags), pushed inline on the POST with
Responses-style named frames.

---

## Behavior notes & limitations

- **System prompts:** frontend system messages/instructions layer atop the core
  agent prompt; tools, memory, and skills are preserved.
- **The `model` field is mostly cosmetic** — the LLM is configured server-side,
  but `model` can select a configured `model_routes` alias, and `provider` /
  `model_options` can steer the turn (source-derived). Clients may omit them.
- **No file uploads** — inline images (`image_url` for chat, `input_image` for
  responses) and, since v1.0, inline audio on models that take it.
- **Multi-user:** separate profiles are served by one host gateway under
  `/p/<profile>/` with per-profile keys, or as standalone `--force` gateways on
  separate ports. Each advertises its model id as the profile name.
- **Proxy mode:** another gateway can point `GATEWAY_PROXY_URL` at this server to
  relay messages (split deployments).
- **Not client surface** (source-derived; neither is advertised):
  - `POST /api/cron/fire` is a webhook from the Chronos scheduler into the
    agent, authenticated by a scheduler-minted JWT, not `API_SERVER_KEY`.
  - `/v1/room-members/*` (invitations, grant refresh/revoke, runs/close) is a
    peer protocol used only by the TUI's hosted-room code, with scoped grants.

## Related documentation (not yet captured)

- Open WebUI integration: `/docs/user-guide/messaging/open-webui`
- Security / approvals: `/docs/user-guide/security`
- Profiles: `/docs/user-guide/profiles`
- Matrix proxy mode: `/docs/user-guide/messaging/matrix#proxy-mode-e2ee-on-macos`
