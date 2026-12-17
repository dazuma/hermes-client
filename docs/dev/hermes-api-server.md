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
- **Prior-context fields are verified by token accounting**, not content recall:
  the gateway's persistent memory leaks facts across runs regardless of chaining,
  so "did it remember X?" is unreliable; a loaded context instead shows up as a
  rise in `usage.input_tokens` over the trivial-run baseline (~15540 on this
  profile as of 2026-12-06 — profile/model-specific, so compare deltas, not
  absolutes).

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
| `409` | `unknown_execution` | Also: a Responses `Idempotency-Key` reused before its first attempt settled (source-derived). |
| `409` | `idempotency_key_conflict` | `/v1/runs` `Idempotency-Key` reused with a different payload: `"Idempotency-Key was already used with a different request payload"`. |
| `400` | `invalid_idempotency_key` | `Idempotency-Key` not 1–255 visible ASCII chars. |

Other statuses and codes (source-derived): `413 body_too_large`; `429
rate_limit_exceeded` with `Retry-After: 1` (concurrent-run cap); `503
gateway_draining`, `config_backend_unavailable`, `storage_unavailable`,
`runtime_draining`, `chain_moved` (with `Retry-After`), and `admission_queued`
(with `x-should-retry: false`); `502` (`server_error` / `agent_incomplete`) when
a non-streaming chat turn fails hard (see Chat Completions › Partial and failed
turns).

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

All streaming is Server-Sent Events, but the three streaming endpoints frame
events **differently**, so the client's stream parser must branch by endpoint:

| Endpoint | SSE `event:` line? | Type carried in | Other lines | Terminator |
|----------|--------------------|-----------------|-------------|------------|
| Chat completions | No, except named Hermes frames (`hermes.tool.progress`, `approval.request`; source-derived: `hermes.status`) | n/a — frames are `chat.completion.chunk` objects | `: keepalive` comments (source-derived) | literal `data: [DONE]` |
| Responses | **Yes** — `event: <type>` on every frame (new in v0.23) | also a `type` field in each `data:` payload (+ 0-based `sequence_number`) | `: keepalive` comments (source-derived) | none — stream ends after the terminal event |
| Runs events | No | an `"event"` string field in each `data:` payload | **`id: <seq>`** on every frame; `: open` first, `: stream closed` last, `: keepalive` | none — stream ends after the terminal frame |

Per-endpoint event catalogs are in each endpoint's section below.

### Idempotency-Key

`Idempotency-Key` request header for safe retries. Behavior changed
substantially in v0.23: it is now **durable** and honored on **runs** too.

- **Validation:** must be 1–255 visible ASCII chars, else `400
  invalid_idempotency_key`.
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
- Same key while the first attempt has **not settled** (still running, or its
  outcome is unknown) → **`409 unknown_execution`**. The server never re-runs a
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

### Session & memory headers

Two optional request headers, advertised in `/v1/capabilities`
(`session_continuity_header` / `session_key_header`). Both are **independent**.

| Header | Meaning |
|--------|---------|
| `X-Hermes-Session-Id` | Continues an existing short-term transcript. On chat, history is loaded from `state.db` for that id instead of from the request body. |
| `X-Hermes-Session-Key` | Stable per-channel identifier that names a **conversation** and scopes **long-term memory** across transcripts. Max **256** chars. |

Validation (source-derived): control chars (`\r`/`\n`/`\0`) → `400` (`"Invalid
session ID"` / `"Invalid session key"`); over-length → `400` (`"Session ID too
long"` / `"Session key too long"`). The old `403` "requires API key
authentication" path is unreachable now that a key is mandatory.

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
- **Chat and Responses** return the headers on the response (including SSE):
  `X-Hermes-Session-Id` is **always present** (server-generated when none was
  sent; a UUID or `response-<hex>` on Responses); `X-Hermes-Session-Key` comes
  back **only when one was sent**. Header-name casing varies (`X-Hermes-Session-ID`
  on SSE responses), so match case-insensitively.
- **`GET /v1/responses/{id}`** returns **neither**.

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
  POST, DELETE, OPTIONS` (no `PATCH`); preflight `Access-Control-Max-Age: 600`;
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
- New, **not yet captured** in this reference: the `/api/sessions*` resources,
  `/v1/skills`, `/v1/toolsets`, `/api/model/options`, and `/v1/room-members/*`.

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
| `messages` | array | required | OpenAI messages. Inline images via `image_url` content parts (`http(s)` or `data:image/…` base64 URLs). |
| `stream` | boolean | optional | `true` → SSE (see below). Default false. |
| `model` | string | optional | **No longer purely cosmetic** (source-derived): a `model_routes` alias selects that route; a bare model name is honored only with `direct_model_requests`; otherwise ignored. |
| `provider` | string | optional | New (source-derived). Selects a configured provider for the turn. |
| `model_options` | object | optional | New (source-derived). `reasoning`, `reasoning_effort`, `service_tier`, `fast`. |
| `metadata` | object | optional | New (source-derived). Passed through as relay metadata. |
| `tools` / `tool_choice` | — | optional | Accepted (part of the idempotency fingerprint); tools execute server-side regardless. |
| `n` | int | optional | **Ignored** — the server always returns a single `choices[0]` (source-confirmed 2026-12-06: never read). |

Honors `Idempotency-Key` (streaming and non-streaming; see Idempotency-Key) and the session headers.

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
  `command`, `description`, and `timeout_s` / `edit` (when present) are kept. The
  envelope adds `event`, `run_id` (the **`chatcmpl-…` id**), `timestamp`, and
  `session_id`. There is **no `seq`**. Observed (key order as sent; values
  elided):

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
| `input` | string \| array | required | A string, or an array of strings / `{role, content}` objects. Inline images via `input_image` content parts. The last input message is the new user turn; earlier ones become history. No user message → `400 "No user message found in input"` (source-derived). |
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

#### Create request (POST `/v1/runs`)

| Field | Type | Req? | Notes |
|-------|------|------|-------|
| `input` | string \| array | required | The user prompt. An array of messages is accepted: the last item's `content` is the prompt and earlier items become history (source-derived). Missing → `400 "Missing 'input' field"`. |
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
| `approval.request` | `kind: "approval"`, `prompt_id`, `execution_generation`, `command`, `description`, `choices[]`; optional `timeout_s`, `edit` | Dangerous command gated; run parks at `waiting_for_approval`. |
| `approval.settled` | `prompt_id`, `execution_generation` | Emitted after an approval response. Replaces the old `approval.responded`. |
| `clarify.request` / `clarify.settled` | `question`, `choices`, `multi_select`, `timeout_s?` / `prompt_id`, … | Agent asks the caller a question (source-derived). |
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

`display` is no longer always the input string. An absolute timestamp is
interpreted in the server's local zone even when `timezone` is set (observed).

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

---

## Behavior notes & limitations

- **System prompts:** frontend system messages/instructions layer atop the core
  agent prompt; tools, memory, and skills are preserved.
- **The `model` field is mostly cosmetic** — the LLM is configured server-side,
  but `model` can select a configured `model_routes` alias, and `provider` /
  `model_options` can steer the turn (source-derived). Clients may omit them.
- **No file uploads** — inline images only (`image_url` for chat, `input_image`
  for responses).
- **Multi-user:** separate profiles are served by one host gateway under
  `/p/<profile>/` with per-profile keys, or as standalone `--force` gateways on
  separate ports. Each advertises its model id as the profile name.
- **Proxy mode:** another gateway can point `GATEWAY_PROXY_URL` at this server to
  relay messages (split deployments).

## Related documentation (not yet captured)

- New server surface: `/api/sessions*` (session resources, chat, fork, model
  lock), `/v1/skills`, `/v1/toolsets`, `/api/model/options`,
  `/v1/room-members/*`, `/api/cron/fire`.
- Open WebUI integration: `/docs/user-guide/messaging/open-webui`
- Security / approvals: `/docs/user-guide/security`
- Profiles: `/docs/user-guide/profiles`
- Matrix proxy mode: `/docs/user-guide/messaging/matrix#proxy-mode-e2ee-on-macos`
