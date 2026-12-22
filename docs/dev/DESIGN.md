# Design

This document describes the conventions, structure, and public API design for
the `hermes-client` gem — a Ruby client for the
[Hermes Agent API Server](https://hermes-agent.nousresearch.com/docs/user-guide/features/api-server).

The relevant API server documentation is captured locally in
[`hermes-api-server.md`](hermes-api-server.md) so you don't need to re-fetch the
webpage.

It is a living design document. The Hermes API documentation is not exhaustive,
so request/response field details below are **best-effort** and will be refined
as we consult additional docs and experiment against a running server. Until the
gem reaches 1.0, breaking changes to method signatures and object fields are
acceptable as our understanding improves.

## Goals

- A small, idiomatic Ruby client covering the server's HTTP and SSE surface.
- Organized by resource, discoverable, and forgiving of API fields we have not
  yet mapped.
- Minimal dependencies: [`http`](https://github.com/httprb/http) for requests.
  Server-Sent Event streams are parsed in-house (`Stream`) over the same `http`
  connection — no separate SSE dependency. (We evaluated `ld-eventsource` but
  its push/callback model, own connection ownership, and auto-reconnect were a
  poor fit for one-shot request/response streams behind our pull-based
  block-or-enumerator contract; raw SSE framing is ~simple and fully tested.)

**Supported servers:** Hermes Agent **v0.23 or later** (verified against
v0.23.6 and v1.0.8). v0.23 reworked the wire protocol (session authority, the approval
body, SSE framing, error envelopes), and the gem targets only that protocol: no
dual-protocol shims for older servers and, pre-1.0, no deprecation path. The
wire reference (`hermes-api-server.md`) describes v0.23 and marks what v1.0
added.

## Conventions

Domain terms (**run**, **prompt**, **execution generation**, …) are defined in
the repo-root [`GLOSSARY.md`](../../GLOSSARY.md); use them in code, YARD, and
docs.

### Namespacing and file layout

All classes nest under the `HermesAgent::Client` namespace, mirroring the
existing directory layout (`lib/hermes_agent/client/**/*.rb` maps to
`HermesAgent::Client::*`, which is also what `.yardopts` documents).

```
lib/hermes_agent/client/
  version.rb          # HermesAgent::Client::VERSION
  configuration.rb    # HermesAgent::Client::Configuration
  transport.rb        # HermesAgent::Client::Transport  (HTTP + auth + JSON)
  stream.rb           # HermesAgent::Client::Stream     (SSE, block-or-enumerator)
  entity.rb           # HermesAgent::Client::Entity      (base wrapper)
  page.rb             # HermesAgent::Client::Page        (one page of a paged list)
  errors.rb           # HermesAgent::Client::Error and subclasses
  resources/          # one file per resource group, under Client::Resources
    chat.rb, responses.rb, runs.rb, jobs.rb,
    models.rb, capabilities.rb, health.rb,
    skills.rb, toolsets.rb, model_catalog.rb, sessions.rb
  entities/           # response wrappers under Client::Entities
    chat_completion.rb, response.rb, run.rb, job.rb, model.rb,
    session.rb, transcript_message.rb, ...
```

### Request parameters

- Request parameters are passed as **keyword arguments** using snake_case
  Ruby names, serialized to the JSON field names the server expects.
- Because the field set is not fully known, each body-building create/update
  method (chat, Responses and runs `create` / `stream_create`, the
  `Conversation` verbs, jobs `create` / `update`) also accepts an open
  `**extra` (merged into the request body) so callers can pass fields we have
  not yet modeled without waiting on a gem release.
- Optional parameters are **omitted from the body when `nil`**, so the server
  applies its own default.
- `model:`, `provider:`, and `model_options:` are explicit keywords on
  `chat.create` / `chat.stream_create`, `responses.create` /
  `responses.stream_create`, `runs.create`, and the `Conversation` verbs.
  `model` selects a configured `model_routes` alias (a bare model name is
  honored only when the server enables `direct_model_requests`, otherwise
  ignored); `provider` selects a configured provider for the turn;
  `model_options` (documented keys `reasoning`, `reasoning_effort`,
  `service_tier`, `fast`) is passed through verbatim, so new values such as
  v1.0's `persistent` effort need no client change
  ([`hermes-api-server.md`](hermes-api-server.md) → Chat Completions request).
  `metadata` is not modeled; it stays reachable through `**extra`.

### Return values

- Successful calls return **lightweight wrapper objects** (subclasses of
  `HermesAgent::Client::Entity`, under the `Entities` namespace). Wrappers expose
  method readers for the fields we know about and always provide `#to_h`
  returning the full parsed payload —
  the escape hatch for anything unmapped (and `#[]` for raw key access).
- Field readers are best-effort and may change pre-1.0. The raw hash is the
  source of truth.
- Unpaged list endpoints return Ruby `Array`s of wrapper objects. Endpoints the
  server pages return a `Page` instead (see Paged lists).
- A few readers are sourced from **response headers**, not the JSON body: the
  `Entities::SessionHeaders` mixin (included by `ChatCompletion` and `Response`)
  adds `#session_id` / `#session_key` from the session-continuity headers. They
  are stored outside the wrapped payload, so `#to_h` / `#[]` still reflect only
  the body, but they do participate in `#==` / `#hash`. Internally, `Transport`
  surfaces them: `#post` / `#stream_post` return a `Transport::Result`
  (`body` + downcased-key `headers`), while the header-agnostic `#get` / `#delete`
  return the bare parsed body.
- `Run#session_key` is header-sourced the same way (stored outside the payload,
  part of `#==` / `#hash`), but `Run` does **not** include `SessionHeaders`:
  its `#session_id` is a **body** field. `Run` takes only a `session_key:`
  constructor kwarg, filled from the echoed `X-Hermes-Session-Key` on
  `runs.create`; a Run from `get` or `stop` has a `nil` `session_key`.

### Paged lists

Most lists the server returns are never paged (models, skills, toolsets, jobs),
and they stay plain `Array`s. Two lists are paged, with different wire idioms
([`hermes-api-server.md`](hermes-api-server.md) → Sessions › List and
Messages): the sessions list (`limit` / `offset` / `has_more`) and a session's
transcript (`limit` / `offset` / `order`, `pagination.returned`; v1.0 adds a
cursor on `:latest` pages). Both, and any paged list wrapped later, follow this
convention.

**A call fetches one page.** The list method makes exactly one request and
returns a **`HermesAgent::Client::Page`**: one generic class, not an `Entity`
(it holds a hook back to its resource to fetch further pages, which entities
never do). A `Page`:

- wraps each row in the resource's entity class and includes `Enumerable` over
  **this page's** rows (`#each`, `#map`, `#to_a`, …);
- keeps the raw body for `#to_h` / `#[]`, and exposes the raw paging fields as
  readers: `#limit` and `#offset` always, `#has_more` on the sessions list
  (documented as **unreliable**, see below), `#order` and `#returned` on the
  transcript, plus `#next_cursor` and `#has_more` on its v1.0 `:latest` pages;
- answers **`#more?`** by the client's own rule, never the server's `has_more`:
  `false` when the page holds fewer than `limit` rows (the window was short, so
  this is certainly the last page), otherwise `true` (a v1.0 `:latest`
  transcript page goes by its cursor instead, see below);
- returns the next page from **`#next_page`** (by cursor when the server gave
  one, else at `offset + limit`; same `limit` and filters), or `nil` when
  `#more?` is `false`;
- walks every row from this page onward with **`#auto_paging_each`** (the name
  the OpenAI and Stripe Ruby SDKs use). It reuses this page's `limit` and
  filters, **dedupes rows by `id`**, and also stops when a page yields no row it
  hasn't already seen. Without a block it returns a lazy `Enumerator`.

There is no separate `client.sessions.each`-style entry point: the one path is
`list` → `Page` → `auto_paging_each`, so every method maps to one request unless
the caller asks to walk.

**Explicit parameters, client-owned defaults.** The client always sends `limit`
(and `order` on the transcript), so the server's own defaults never show
through. In particular the transcript's default order flips with whether
`limit` is sent (absent → latest 500, present → oldest), which the client hides.
Defaults: sessions list **`limit: 50`** (the server's default); transcript
**`limit: 500`** (the server's maximum, so most transcripts are one page) and
**`:oldest`** order (`:latest` when `before_cursor:` is given).

**Why not trust `has_more`.** The sessions list takes its `limit`/`offset`
window over all matching rows, pinned ones included, then appends every other
pinned session after the window on **every** page; its `has_more` counts only
the unpinned rows, so a pinned row inside the window makes it a false negative.
A client can't tell an in-window pinned row from an appended one, so the only
certain end signal is a page shorter than `limit`; the "no unseen rows" stop in
`auto_paging_each` keeps a page padded to `limit` by pinned rows from looping
forever. On v0.23, and on `:oldest` pages in any version, the transcript has no
`has_more` at all; its end is also `returned < limit`, so one rule serves both.

**Transcript cursors (v1.0).** On a `:latest` transcript page, `Page` follows
the server's `next_cursor` when there is one and falls back to offsets
otherwise. Wire rules: [`hermes-api-server.md`](hermes-api-server.md) → Messages
› Cursor paging.

- The test is whether the **key is present** on a `:latest` page, not its value.
  Present and `null` means the last page, even a full one, so `#more?` is
  `false`. Missing means v0.23, where `Page` never adds a cursor.
- `#next_page` resets `offset` to 0 beside a cursor and keeps every other param,
  `include_compacted` included.
- The rule is limited to `:latest` order so that it can't reach the sessions
  list, whose paging fields stay untrusted.
- Callers can resume without the `Page` object: `Page#next_cursor` and
  `transcript(id, before_cursor:)`. `order:` therefore defaults to `nil`,
  resolved to `:latest` with a cursor and `:oldest` without. An explicit
  `:oldest` beside a cursor is sent as given and refused by the server.

**Transcript direction.** A single transcript page may use `order: :latest` (the
"last N messages" view), and `#next_page` from it moves to older messages. But
`#auto_paging_each` on a `:latest` page raises `ArgumentError`: a full walk is
oldest-first, which is stable because new messages arrive at the end the walk
hasn't reached, whereas under `:latest` every new message shifts the offsets.
It raises on v1.0 too, where a cursor would avoid the shift, so that the method
behaves the same on every server.

**Documented limits** (YARD on `auto_paging_each`):

- If `limit` or more pinned sessions sit next to each other in last-activity
  order, a sessions walk can stop early (the window holds only rows already
  seen).
- A sessions walk is a **best-effort snapshot**. The list is ordered by last
  activity, so a session that gets a turn mid-walk jumps to the front: dedupe
  absorbs the repeat, but a session can be skipped. The server offers no cursor
  or snapshot, so the client cannot prevent this.

The sessions methods that return a `Page` (`client.sessions.list` and
`client.sessions.transcript`) and their filter keywords are specified under
Resource API › `client.sessions`.

### Naming: resource accessors

The client exposes one accessor per resource group; each returns a resource
object with verb methods. (Chosen over OpenAI's deeper nesting like
`chat.completions.create` for brevity, while staying OpenAI-compatible on the
wire.)

```ruby
client.chat.create(...)
client.responses.create(...)
client.responses.get(id)
client.runs.create(...)
client.jobs.list
```

### Errors

Non-2xx responses raise; network failures raise. The hierarchy:

```
HermesAgent::Client::Error                 (base; rescue this to catch all)
  ConnectionError                          (socket/DNS/TLS failure, no response)
  TimeoutError                             (open/read timeout)
  APIError                                 (received an HTTP error response)
    BadRequestError        (400, 413, 422)
    AuthenticationError    (401)           (missing/invalid bearer token)
    PermissionError        (403)
    NotFoundError          (404)
    ConflictError          (409)           (run-control refusal / idempotency conflict)
    RateLimitError         (429)           (raised only after automatic retries run out)
    ServerError            (>= 500)        (503s are retried first; see Retries)
```

`APIError` carries `#status`, `#headers` (downcased-key normalized, same as the
success path), `#body` (raw), a parsed `#error` hash when the server returns a
structured error, and `#code` — the inner `error.code` string (`nil` when the
nested envelope has no `code`, and for the flat jobs envelope and bare-text
bodies). `#code` names the specific reason within a class, so callers can write
`rescue ConflictError => e; e.code == "stale_generation"`. `#retry_after` is
the `Retry-After` header parsed as seconds (`Float`), `nil` when absent or not
a non-negative number (HTTP-date forms included; the gateway sends only
integer seconds); the retry loop uses the same parser.

`RateLimitError` (`429 rate_limit_exceeded`, the concurrent-run cap) arrives
with `Retry-After: 1`, and the client retries it automatically for any request,
so the caller sees it only once the retries run out. `ConnectionError` /
`TimeoutError` are retried only for requests that are safe to repeat. See
Retries.

The server emits **three** error-envelope shapes (nested OpenAI-style JSON; a
flat `{error: "<string>"}` for jobs business errors; bare text for router-level
404/405) — full catalog and examples in
[`hermes-api-server.md`](hermes-api-server.md) under "Error model". What that
means for the client:

- **Map HTTP status to the subclass**, never `type`/`code`. `type` is
  `invalid_request_error` for most statuses but `gateway_auth_error` for a `401`
  (code `gateway_auth_failed`), so it is not a reliable discriminator; the
  hierarchy above keys off status alone. `409` (`ConflictError`) covers both
  run-control refusals and idempotency conflicts; `413` (`body_too_large`) is a
  `BadRequestError`. `#code` is the finer-grained reason *within* a class.
- **One `ConflictError` is not a `409`:** a streaming chat request that reuses
  an idempotency key with a different payload gets a `200` stream whose final
  chunk carries `error: {"message": "admission_conflict", "type":
  "AuthorityRefusal"}`. `chat.stream_create` raises `ConflictError` for that
  chunk (mid-stream, after the role chunk), with `#status == 200`, `#code ==
  "admission_conflict"` (filled from the message, the server's convention), and
  `#body` the chunk as JSON. The check is a private chunk builder in
  `Resources::Chat`; `Stream` stays generic. The rule keys on the type, and
  the server reports any `AuthorityRefusal` raised by the agent task the same
  way, so a rare non-key refusal (e.g. `storage_unavailable`) also raises
  `ConflictError` with that reason as `#code`. Other in-band failure chunks
  (another `error.type`, e.g. `agent_error`) are not covered by this rule; see
  the next bullet.
- **Session chat's stream refusal is a `ConflictError` too.** A non-API-source
  session gets `409 permission_denied` on sync `sessions.chat`, but a `200`
  stream with an `error` event (`message: "permission_denied"`, no `code`) on
  `stream_chat`. `stream_chat` raises `ConflictError` when that frame arrives,
  with `#status == 200`, `#code == "permission_denied"` (from the message) and
  `#body` the frame as JSON. The check is a private event builder in
  `Resources::Sessions`; `Stream` stays generic. Any other `error` event is an
  in-band turn failure (next bullet).
- **In-band turn failures are surfaced through readers, never raised.** A
  partial or failed turn often still has usable text (e.g. the agent's wrap-up
  after it runs out of its iteration budget), so the client returns it, as
  Responses (`status: "failed"`, `Response#error`) and Runs (`run.failed`)
  already do, and session chat reports in `SessionChatCompletion#status`
  (plus `#error` for a streamed `error` event). Chat reports it on the
  completion: `ChatCompletion#hermes` (a
  `ChatOutcome`, present only when the turn did not complete cleanly), the
  streamed `ChatCompletion#error` (a `ChatStreamError`), and the choice's
  `finish_reason`. Only two such failures raise: the streaming
  `AuthorityRefusal` above, and the non-streaming hard fail below.
- **A chat turn that produced no text is a `502`:** non-streaming `chat.create`
  answers a failed or cut-short turn with no text as `502` with `error.code ==
  "agent_incomplete"` and the outcome flags in `error.hermes`. It raises
  `ServerError` (`#code == "agent_incomplete"`, flags in
  `#error["hermes"]`) and is **not retried** (see Retries). A partial turn
  that has text is a `200` with `#hermes` set instead. Streams never get the
  `502`: their failure arrives on the final chunk.
- **`APIError#error` parsing must not assume JSON.** Parse defensively and fall
  back to `#body` for the bare-text router errors, and accept **either** a nested
  `error.message` **or** a flat string `error` (jobs). This lives in
  `APIError.error_field` (a single JSON parse feeding both the nested-hash and
  flat-string branches).
- **Structured fields are best-effort:** `message`/`type` are usually present but
  `param`/`code` may be `null` or omitted — treat the readers accordingly.
- A bad jobs `schedule` is a **`400`** (`BadRequestError`) on create and update;
  it was a `500` before Hermes v0.23. The message lists the accepted syntaxes.

### Streaming

Streaming is exposed through **separate methods**, not a `stream:` flag. Any
method that streams is named with a `stream_` prefix — both streaming
counterparts of a non-streaming verb (`create` → `stream_create`) and
inherently streaming endpoints with no non-streaming sibling
(`runs.stream_events`). The prefix is a general marker that a method returns a
stream, which keeps every method's return type unambiguous from its name:
non-streaming methods always return a result object, streaming methods always
return/yield a stream.

The streaming methods follow a **block-or-enumerator** pattern, implemented once
in `Stream`:

- With a block, it yields each parsed event as it arrives (natural backpressure)
  and returns the final aggregated object when the stream closes.
- Without a block, it returns a `Stream` (an `Enumerable`) the caller iterates.
  After the stream closes, the final aggregated result object can be obtained
  from the stream.

```ruby
# block form
client.chat.stream_create(messages: msgs) do |event|
  print event.delta
end

# enumerator form
stream = client.chat.stream_create(messages: msgs)
stream.each { |event| print event.delta }
```

Events are wrapper objects too. Chat streaming surfaces the server's named
frames (tool progress, approval prompts, status notices) as distinct event
types, separate from text deltas, so they do not pollute assistant text.

#### Event wrapping & aggregation

The four streams frame events differently (full frame shapes, event sequences,
and field lists in [`hermes-api-server.md`](hermes-api-server.md) under each
endpoint's streaming notes). `Stream` is told how to **classify** and how to
**aggregate** per endpoint:

- **Classification** — `Stream`'s `event_class:` is either a single `Entity`
  subclass (wrapping every frame) or a **callable that picks the class from the
  frame's SSE `event:` name**:
  - **Chat** uses the callable, routing five ways (name constants live on
    `Resources::Chat` beside `TOOL_PROGRESS_EVENT`):

    | SSE `event:` name | Class |
    |---|---|
    | none (unnamed `chat.completion.chunk`) | `ChatCompletionChunk` |
    | `hermes.tool.progress` | `ChatToolProgress` |
    | `hermes.status` | `StreamStatus` |
    | `approval.request` | `ChatApprovalRequest` |
    | any other name | plain `Entity` (`#[]` / `#to_h`) |

    All are yielded to the caller's block, but only chunks feed the text
    aggregation. The last row means a frame added by a newer server passes
    through untouched instead of being misread as a chunk (before v0.23 every
    unrecognized named frame was wrapped as a chunk, so its data could leak
    into the assembled text).
    - **`ChatApprovalRequest`** (in `chat_completion.rb`): under session
      authority the gateway **rewrites** the prompt for the chat stream (no
      `kind`, `prompt_id` renamed `request_id`, adds `allow_session` /
      `allow_permanent`, envelope `run_id` = the `chatcmpl-…` id), so it is not
      the `RunPrompt` dict. Readers: `event`, `run_id`, `session_id`,
      `timestamp`. `#prompt` follows the `RunEvent#prompt` precedent: a
      `RunPrompt` built from a **normalized** copy (`prompt_id` ← `request_id`,
      `kind` ← `"approval"`), so `RunPrompt`'s readers and the
      `respond_approval` kind guard work unchanged. The raw `request_id` and
      the `allow_*` flags (which duplicate `choices` / `prompt.prompt_id`)
      stay reachable only via `#to_h`. There is **no chat-side answer
      method**: the caller answers with
      `client.runs.respond_approval(event.run_id, event.prompt, choice:)`
      from inside the stream block, on the same client (this relies on
      streams using their own connection; see Transport). The answer works
      only while the turn is live; afterwards it is `409 not_found`.
      Non-streaming chat has no approval hook (see Unanswerable approvals
      under `client.chat`). Wire shapes:
      [`hermes-api-server.md`](hermes-api-server.md) → Chat Completions.
    - **`StreamStatus`** (own file `stream_status.rb`, shared by chat and
      Responses): readers `kind` (open set: `lifecycle`, `compacted`, …) and
      `text`. A server lifecycle/warning notice (provider wait,
      auto-recovery, model fallback, compaction); not assistant output and
      not a run/response status. Named `StreamStatus`, not `HermesStatus`,
      because bare "status" collides with run/response status.
  - **Responses** uses a callable too (a private `EVENT_CLASS` constant):
    `hermes.status` → **`StreamStatus`** (it has no `type` and no
    `sequence_number`, so it is not a `ResponseStreamEvent`), every other name
    (and unnamed) → **`ResponseStreamEvent`**. Its frames carry an SSE
    `event:` line, but the same name is also in-payload as `type`, so no
    other routing by event name is needed.
    `ResponseStreamEvent#item` wraps the per-item `item` key as a
    `ResponseOutputItem`; `#response` wraps the `response` key present only on
    `response.created`/`response.completed`.
  - **Runs** passes a single class (`RunEvent`) keyed off the in-payload `event`
    string. Each frame also carries an SSE `id:` line and a matching in-payload
    `seq`; `Stream` ignores `id:` (it stays generic SSE), and callers read the
    position from `RunEvent#seq` (see the runs resource section for resume).
  - **Session chat** passes a single class (`SessionChatEvent`) plus
    **`name_key: "event"`**. Its payloads carry no event name, so this
    generic `Stream.new` option merges `name_key => <SSE event: name>` into
    the parsed hash before wrapping, unless the key is already present
    (`approval.request` already carries `event`) or the frame is unnamed.
    The other streams don't pass it and are unchanged. (A callable returning
    a non-`Entity` factory was the rejected alternative.)
- **Aggregation** — the injected aggregator builds the final return object:
  - **Chat** sends no final aggregate object, so **`ChatCompletion.from_chunks`**
    reconstructs one from the deltas (and ignores every non-chunk event): the
    content deltas become the message `content`; the reasoning deltas
    (`ChatCompletionChunk#reasoning_delta`) are concatenated with no separator
    into `reasoning_content` (key omitted when there are none); and the last
    chunk-level `hermes` and `error` objects are copied onto the top level of
    the payload (keys omitted when absent), so `#hermes`, `#error`, and `#to_h`
    carry them. A mid-stream crash ends with a bare `finish_reason: "error"`
    chunk, so the result has that finish reason with `#hermes` and `#error`
    both `nil`. See the single-choice note in the chat resource section.
  - **Responses** emits the full final object on the terminal `response.completed`,
    so **`Response.from_events`** takes it straight from that event — no delta
    reconstruction, and there is no `[DONE]` sentinel to watch for. A
    `StreamStatus` carries no `response` key, so it is ignored.
  - **Runs** uses **`RunEvent.terminal`**: the last event in an explicit
    terminal set (`run.completed` / `run.cancelled` / `run.failed` /
    `run.interrupted`). Other `run.*` events (`run.steered`, `run.queued`) are
    not terminal. It means "the terminal event seen *in this stream*", so it is
    `nil` for a stream cut short or one resumed past the terminal event.
  - **Session chat** rebuilds the sync `SessionChatCompletion` from the
    terminal `run.*` event plus `assistant.completed.content` (or from an
    in-band `error` event, as a `failed` result); `nil` when cut short. See
    `client.sessions` › Session chat.
- **`ResponseOutputItem` tolerates representation drift** (the server returns the
  same logical item two ways — see the wire doc's "representation differences"):
  - `#output` may be an **Array** of content parts (streaming) or a **raw JSON
    String** (non-streaming POST/GET); the reader passes the raw value through and
    `#output_text` normalizes to the string.
  - `#id`/`#status` are **optional everywhere**, so both readers are nilable.
    They are present on per-item streaming events and on the tool items of a
    non-streaming POST/GET body, but absent from a streamed turn's final
    `output` (and its `GET`); a `message` item gets an `id` only when the
    response was created with an `Idempotency-Key`.

## Client construction and configuration

```ruby
client = HermesAgent::Client.new(
  base_url:   "http://127.0.0.1:8642",  # default; host root, not including /v1
  api_key:    ENV["HERMES_API_KEY"],    # default source for the bearer token
  read_timeout: nil,                     # read timeout (seconds)
  open_timeout: nil,                     # connection-open timeout (seconds)
  write_timeout: nil,                    # request-write timeout (seconds)
  keep_alive_timeout: 5,                 # persistent-connection idle reuse window (seconds)
  max_retries: 2,                        # automatic retries per request; 0 disables (see Retries)
)
```

`Configuration` holds these and is also settable via a block:

```ruby
client = HermesAgent::Client.new do |config|
  config.base_url = "https://hermes.example.com"
  config.api_key  = "..."
end
```

Notes:
- `base_url` is the server root; resources own their path prefixes
  (`/v1/...`, `/api/jobs`, `/health`) since they are not uniform.
- **Persistent connection.** `Transport` holds a single keep-alive
  `HTTP::Session` (the `http` gem's `HTTP.persistent`), scoped to the transport
  instance, so the TCP/TLS handshake happens once and the connection is reused
  across non-streaming requests (streams get their own; see below). The `http`
  gem transparently reopens it when it has been closed by the server, has been
  idle past the keep-alive window, or a prior request failed.
  `keep_alive_timeout:` (seconds; default `5`) tunes that idle
  reuse window — it is passed as `HTTP.persistent`'s `timeout:`, **not** a
  request timeout (those are `read_timeout:`/`open_timeout:`/`write_timeout:`).
  Because the session holds live connection state, the transport — and the
  `Client` — is **not thread-safe**; use one client per thread.
- **Transport / connection: streams use a dedicated connection.** The
  persistent session serves only *non-streaming* requests. `stream_post`
  and `stream_get` each open a fresh, **non-persistent** `HTTP` client per
  stream (same base URL, default/auth headers and timeouts; built by
  `Transport#stream_client`). **Why: the flush deadlock.** On a persistent
  connection, a request issued while the previous response's body is still
  unread makes http 6.x drain that body first
  (`HTTP::Connection#flush_pending_response`). An SSE body has no
  `Content-Length`, so the drain reads to end of stream — and when the call
  was made from inside a stream block (answering an approval, a run control
  call), the stream is waiting on that very call, so the client deadlocks
  until the server-side approval times out. With a dedicated stream
  connection, control calls go out on the shared session while the stream is
  open. The cost is one TCP/TLS handshake per stream, negligible next to model
  latency. The stream's connection closes when iteration ends — body fully
  read, read failure, or the consumer stopping early (`break`, `first`) —
  via an `ensure` in `map_stream_errors`. A stream that is never iterated (or
  is abandoned mid-way through external `next` iteration) keeps its socket
  until garbage collection; see Known limitations. The retry loop (see
  Retries) wraps `stream_post` / `stream_get` unchanged: each attempt opens
  its own connection.
- `max_retries:` (default `Configuration::DEFAULT_MAX_RETRIES = 2`, at most
  three attempts) sets the automatic retry budget; `0` disables retries. It is
  a `Configuration` accessor, so the config block can set it too. There is no
  per-call override: build a second client for a different policy.
- The bearer token is sent as `Authorization: Bearer <api_key>` on every
  request. Default client-side env var is **`HERMES_API_KEY`** (distinct from
  the server's own `API_SERVER_KEY`).
- An optional `idempotency_key:` (String or `nil`) is sent as the
  `Idempotency-Key` header when non-nil. It is accepted on `chat.create`,
  `chat.stream_create`, `responses.create`, `responses.stream_create`,
  `runs.create`, and `Conversation#create` / `#stream_create` (passed straight
  through). **No other methods:** jobs mutations ignore the header, and run
  controls take no key. The client does no validation of the key and **never
  generates keys**. Of the server's endpoints only `/v1/runs` validates one
  (`400 invalid_idempotency_key` → `BadRequestError`). Passing one also makes
  the call retryable after a transport failure (see Retries). Replay semantics
  (wire facts:
  [`hermes-api-server.md`](hermes-api-server.md) → Idempotency-Key):
  - Keys are **durable** server-side (they survive a restart). No TTL is
    documented for chat or Responses; runs keep keys for 24 h
    (`Features#runs_idempotency#retention_seconds`).
  - A repeat call with the same key and payload **replays** the first result
    with no new model call. Streaming and non-streaming share one record (a key
    first used by `create` replays on `stream_create` and vice versa).
  - **Chat:** transparent, with no replay signal; `id` and `created` are freshly
    generated. A replayed stream carries the whole text in a single content
    chunk and has no `hermes.tool.progress` events.
  - **Responses:** the **identical** stored response (same `id`), no replay
    signal. A key stays spent even after the response is deleted.
  - **Runs:** the **original** `run_id` with its **current** status, and the
    body's `replayed` is `true`.
  - The client does not try to detect chat/Responses replays.
  - **Conflicts** raise `ConflictError`, read with `#code`: `admission_conflict`
    (key reused with a different payload) on chat and Responses —
    mid-stream on `chat.stream_create` (see Errors); `unknown_execution` (the
    server lost track of how the first attempt ended) on Responses;
    `idempotency_key_conflict` on `runs.create`. A key reused while the first
    attempt is still running is not a conflict: the call joins that turn.
  - `Conversation` needs no special handling: a retried turn replays in both
    modes and the replayed response has the original `id`, so
    `last_response_id` ends up as after the first success. Reuse a key only to
    retry the same turn.
  - **To recover a turn whose stream was lost, repeat the call with the same key
    first**, on chat and Responses alike: it joins the running turn or replays how
    it ended.
    A Responses turn gives its full answer this way. A v1.0 chat turn has usually
    been cancelled, and only a `"cancelled"` replay calls for a **new key**,
    since a new key always runs the turn's tools again. YARD on both
    `stream_create`s says so. The automatic retry could in principle get a
    cancelled chat replay too, if an attempt fails before the response status
    arrives and the server cancels the turn before the retry joins it. That is
    untested, and the client doesn't guard against it.
- The server advertises **session-continuity headers** in `/v1/capabilities`:
  `X-Hermes-Session-ID` (`session_continuity_header`) and `X-Hermes-Session-Key`
  (`session_key_header`). Observed behavior (probed against `hermes-test`):
  - `POST /v1/chat/completions` **accepts** both as request headers (each
    optional and independent); the client surfaces them as `session_id:` /
    `session_key:` on `chat.create` / `chat.stream_create`.
  - `POST /v1/responses` honors the session **key** (it selects or binds the
    conversation's session and scopes long-term memory), so `responses.create`
    / `stream_create` and the `Conversation` verbs take `session_key:`. The
    session **id** has no request-side effect there, so no `session_id:` is
    offered.
  - `POST /v1/runs` honors the session key too: `runs.create(session_key:)`
    selects that conversation's session when no `session_id:` is given, and
    the key is echoed on the response.
  - **Both** POST endpoints **return** the headers on the response (including on
    SSE responses). `X-Hermes-Session-ID` is always present (the server
    generates one when the request supplied none); `X-Hermes-Session-Key` comes
    back only when one was sent. `GET /v1/responses/{id}` returns **neither**.
  - The client reads these response headers onto the returned entity (see
    "Return values" below); they come from headers, not the JSON body.

## Retries

The client retries failed requests automatically, on by default. Hermes v0.23
sends real retry signals: `503 gateway_draining` and `429
rate_limit_exceeded` with `Retry-After: 1`, other session-authority `503`s with
`Retry-After`, and `503 admission_queued` marked `x-should-retry: false`
(catalog: [`hermes-api-server.md`](hermes-api-server.md) → Error model).

- **Principle.** A `429` or `503` means the server refused the request
  **before admitting it**, so repeating it is safe for any request. A
  transport failure (`ConnectionError`, `TimeoutError`) is ambiguous — the
  request may have run — so it is retried only for a request that is **safe
  to repeat**.
- **Retryable outcomes**, checked in order on each failed attempt:
  1. a response with `x-should-retry: false` is never retried, whatever its
     status;
  2. `429` / `503`: retried for every request;
  3. `ConnectionError` / `TimeoutError`: retried only if safe to repeat. No
     special case for failures that prove the request was never sent
     (connect timeout, `ECONNREFUSED`): every transport failure counts as
     ambiguous;
  4. everything else is raised at once — `4xx`, `500`, `502`
     (`agent_incomplete` is a final result for that turn), other `5xx`,
     `MalformedResponseError`.
- **Safe to repeat:** GET, DELETE, PATCH (jobs `update` replaces fields), and
  a POST that carries an `Idempotency-Key` header. `Transport` decides from
  the method and the request headers it is given, so resources need no flag
  and there is no per-endpoint allowlist. Everything else — keyless creates,
  run controls, jobs `create`/`run`/`pause`/`resume` — is unsafe. **The client
  does not generate keys**: keys are durable (no documented TTL on
  chat/Responses), and a keyed Responses `message` item changes shape. Revisit
  only if callers ask.
- **Streams.** `stream_post` / `stream_get` retry under the same rules, but
  only until the response status arrives (a `429`/`503` status, or a transport
  failure before the status line). Once the status is 2xx and the body
  enumerator is returned, nothing is retried; failures while reading the body
  surface as before. **Mid-stream resume belongs to the caller, not the retry
  layer** (for runs, by reconnecting `runs.stream_events` from the last seen
  event): the retry loop never reconnects a stream that has started. A keyless
  `stream_post` is retried only on `429`/`503`; `stream_get` (run events) is a
  GET, so always safe.
- **Delay.** A `Retry-After` of non-negative seconds is waited out if it is
  ≤ 60 s; a longer one is **raised at once** rather than retried. Otherwise
  (no or unparseable `Retry-After`, or a transport failure) exponential
  backoff: `0.5 * 2**retry_index` seconds (0.5, 1, 2, …) capped at 8 s, times
  a jitter factor drawn uniformly from `[0.75, 1.0]`. The constants are private
  on `Transport` (`MAX_RETRY_AFTER`, `INITIAL_RETRY_DELAY`, `MAX_RETRY_DELAY`).
- **Config.** `Configuration#max_retries` (default `DEFAULT_MAX_RETRIES = 2`,
  as in the OpenAI and Anthropic SDKs; `0` disables), also
  `Client.new(max_retries:)`. No per-call override.
- **Error surface.** When the retries run out, or the outcome is not
  retryable, the **last** error is raised **unchanged** (same class, message,
  status, body, headers): no wrapper class, no retry-count reader.
  `APIError#retry_after` exposes the parsed header.
- **Testability.** `Transport.new(config, sleeper:)` takes an injectable
  sleeper (default `Kernel.sleep`), so tests record delays instead of
  sleeping. Jitter uses `Kernel.rand`; tests assert the delay range. No
  logging (the client has none). There is no integration test: the gateway
  can't be made to send a `429`/`503` cheaply.

## Resource API

Method signatures below match the implementation. `**extra` is omitted for
brevity; it is accepted on the body-building create/update methods (see
Request parameters).

### `client.chat` — Chat Completions (`POST /v1/chat/completions`, stateless)

```ruby
client.chat.create(messages:, model:, provider:, model_options:,
                   session_id:, session_key:, idempotency_key:)  # => ChatCompletion
client.chat.stream_create(messages:, model:, provider:, model_options:,
                          session_id:, session_key:, idempotency_key:, &block)
                                              # streams ChatCompletionChunk /
                                              #   ChatToolProgress /
                                              #   ChatApprovalRequest /
                                              #   StreamStatus events
```

- `messages` is the OpenAI-style array; content may include `image_url` parts for
  inline images, and on v1.0 `input_audio` parts. The client passes parts
  through unchecked. YARD states what each surface does with audio: Chat and
  Responses take it only on a model with native audio, session chat always
  refuses it, and runs don't check.
- **Leaving a stream early** (`break`, or a drop) has a different effect on each
  surface: on v1.0 a chat turn stops, while Responses and session chat turns run
  on. The client doesn't even these out; YARD on each method says what is left
  afterwards. A `Conversation` doesn't capture an abandoned turn's id, so its two
  modes differ: by id, the next turn chains onto the turn before; by name, the
  server chains it onto the incomplete response. Repeating a keyed call recovers
  the turn (see Client construction → `idempotency_key:`). Wire detail:
  [`hermes-api-server.md`](hermes-api-server.md) → Chat Completions ›
  Disconnecting stops the turn.
- **Unanswerable approvals.** `chat.create`, both Responses creates and
  `sessions.chat` have no approval hook. v1.0 settles a gated command at once
  from the server's `approvals.unattended_mode`; v0.23 can wait out the approval
  timeout. YARD on each says so.
- `session_id:` / `session_key:` are optional; when given they are sent as the
  `X-Hermes-Session-ID` / `X-Hermes-Session-Key` request headers — chat is the
  only endpoint that honors the session **id** on the request
  ([`hermes-api-server.md`](hermes-api-server.md) → Session & memory headers). The
  returned `ChatCompletion` exposes the server's `#session_id` / `#session_key`
  from the **response** headers regardless of whether they were sent.
- `idempotency_key:` (optional) → the `Idempotency-Key` header, on both
  methods. The replay is **transparent** (see Client construction →
  `idempotency_key:`). On `stream_create` a key conflict arrives in-band and is
  raised mid-stream as `ConflictError` (see Errors).
- `model:` / `provider:` / `model_options:` are optional and omitted when nil
  (see Request parameters); extra sampling params go through `**extra`. The
  server **ignores OpenAI `n`** and always
  returns a single `choices[0]`, so the client models one choice (see Known
  limitations).
- Response is modeled by `ChatCompletion` / `ChatChoice` / `ChatMessage` /
  `ChatUsage`. Streaming has no final aggregate, so `ChatCompletion.from_chunks`
  reconstructs one from the `ChatCompletionChunk` deltas (see Event wrapping).
  Wire shapes: [`hermes-api-server.md`](hermes-api-server.md) → Chat Completions.
- **Partial and failed turns** are returned, not raised (see Errors), and read
  through two entities. `ChatCompletion#hermes` → **`ChatOutcome`**, wrapping
  the top-level `hermes` object present only when the turn did not finish
  cleanly, i.e. `finish_reason` is not `stop` (`nil` on a clean turn; read the
  flags, since a failed turn can still say `completed: true`): `completed?` / `partial?` / `failed?`
  (strict booleans; the keys are always present with the object), `error`
  (may be empty), and `error_code` (`agent_error` / `output_truncated` /
  `iteration_budget_exhausted`). It is the source of truth in both modes.
  `ChatCompletion#error` → **`ChatStreamError`** (`message`, `type`: the
  exception class name or `agent_error`), which only a streamed (assembled)
  completion ever has; a non-streaming completion's error text is in
  `hermes.error`. `ChatCompletionChunk` has the same `#hermes` / `#error`
  readers for the final chunk. `ChatChoice#finish_reason` is `stop`, `length`
  (truncated or budget exhausted), `error`, or `cancelled`. The `X-Hermes-*`
  outcome headers get no readers: they duplicate `hermes` and are set only on
  non-streaming responses.
- **Reasoning:** `ChatMessage#reasoning_content` (non-streaming: the turn's
  reasoning parts joined with `"\n\n"`; key omitted when there is none) and
  `ChatCompletionChunk#reasoning_delta` (the first choice's
  `delta.reasoning_content`, parallel to `#delta`). Reasoning chunks are
  ordinary unnamed chunks, so no new stream routing is needed;
  `from_chunks` assembles them, without the `"\n\n"` separators.

### `client.responses` — Responses API (`/v1/responses`, server-side state)

```ruby
client.responses.create(input:,
                        previous_response_id: nil,  # chain a prior turn
                        conversation: nil,           # named conversation
                        model: nil, provider: nil, model_options: nil,
                        session_key: nil,            # X-Hermes-Session-Key
                        idempotency_key: nil)        # => Response
client.responses.stream_create(input:, previous_response_id: nil,
                               conversation: nil,
                               model: nil, provider: nil, model_options: nil,
                               session_key: nil, idempotency_key: nil,
                               &block)               # streams Response events
client.responses.get(id)      # GET    /v1/responses/{id}  => Response
client.responses.delete(id)   # DELETE /v1/responses/{id}  => deletion result

client.responses.conversation                          # => Conversation (id-tracking)
client.responses.conversation(name: "thread-1")        # => Conversation (named, server-side)
client.responses.conversation(previous_response_id: id) # resume an id-tracked thread
```

- **`conversation`** returns a stateful `Conversation` helper that auto-chains
  multi-turn dialogue so each turn takes only `input:`. Two mutually exclusive
  modes (selected at construction): **id-tracking** (default) remembers each
  turn's response id client-side and threads it as `previous_response_id` into
  the next turn (seedable via `previous_response_id:` to resume across process
  restarts); **named** (`name:`) sends a stable `conversation` name each turn
  and lets the server keep the thread. `#create` / `#stream_create` mirror the
  resource methods (same return entities, same block-or-enumerator stream
  contract) and `#last_response_id` is recorded in both modes.
  - **Streaming id-capture design:** the new turn's id is only known once the
    terminal `response.completed` arrives, so `Conversation#stream_create`
    captures it by folding a callback **into the stream's aggregator** (via the
    doc-private `Responses#stream_response(on_result:)` seam), not via a public
    settable hook on the returned `Stream`. This makes capture fire exactly when
    the result is built — identically for the block and enumerator forms — and
    leaves nothing public for a caller to clobber (a single-slot public hook
    would be last-writer-wins; even append-only would add public surface for one
    internal caller). `Stream` and `stream_create`'s public signature are
    unchanged.
  - Not thread-safe: a `Conversation` is one sequential thread; issue and (for
    streaming) consume each turn before the next.

- Chain multi-turn either by passing the prior `previous_response_id` or a stable
  `conversation` name; both are omitted from the body when nil. Inline images go
  in as `input_image` input parts. `model:` / `provider:` / `model_options:` are
  optional and omitted when nil; `**extra` carries unmodeled fields.
- **`session_key:`** (optional) is sent as `X-Hermes-Session-Key`: it selects or
  binds the conversation's session and scopes long-term memory. There is **no
  `session_id:`** param (the session id header has no request-side effect
  here). The `Response` from `create`/`stream_create` exposes the
  server-generated `#session_id` and the echoed `#session_key` (from the
  response headers); `responses.get` returns no session header, so both are
  `nil` there.
- `idempotency_key:` (optional, both methods) replays the identical stored
  response (same `id`); conflicts raise `ConflictError` (on `stream_create`,
  before any event; see Client construction → `idempotency_key:`).
- The `Conversation` verbs take the same `model:` / `provider:` /
  `model_options:` / `session_key:` / `idempotency_key:` and forward them to
  the resource.
- **Entities:** `Response` / `ResponseOutputItem` / `ResponseContent` /
  `ResponseUsage` / `ResponseError` (`ResponseDeletion` for `delete`).
  `Response#output` is a heterogeneous array (a `message` item, optionally
  preceded by `function_call` / `function_call_output` items for tool turns and
  by `reasoning` items). `ResponseOutputItem` tolerates the
  streaming-vs-fetched representation drift (see Event wrapping). The
  assembled `Response` from a stream comes straight from the terminal
  `response.completed` via `Response.from_events`.
- **Reasoning and commentary:** a `reasoning` item (`rs_…`, one per thinking
  burst, also in non-streaming output) exposes `#summary` (`ResponseContent`
  parts) and `#summary_text` (their concatenated `summary_text`); there is no
  `Response#reasoning_text`. A streamed turn may carry mid-turn commentary as a
  `message` item with `#phase == "commentary"` (no predicate).
  `Response#output_text` joins only `message` items whose `phase` is not
  `"commentary"`, as the server does for its final answer; reasoning is
  excluded since it is not a `message`. `ResponseStreamEvent#summary_index`
  and `#part` (a `ResponseContent`) serve the `response.reasoning_summary_*`
  events, whose `delta` / `text` use the existing readers.
- **Failures:** a failed response has `Response#error` → **`ResponseError`**
  (`code`, e.g. `agent_error`, and `message`; `nil` unless `status` is
  `failed`). `#status` is `completed`, `failed`, `incomplete`, `cancelled`, or
  `in_progress` on a `GET` during a streaming turn. None of these raise.
- Wire shapes, the `store`/`truncation`/`conversation_history` request fields, the
  ~100-response storage cap, and the delete/404 behavior:
  [`hermes-api-server.md`](hermes-api-server.md) → Responses API.

### `client.runs` — Runs API (long-running agent runs)

```ruby
client.runs.create(input:,                    # POST /v1/runs            => Run
                   instructions: nil,          #   system directive (honored)
                   conversation_history: nil,  #   prior turns (OpenAI message array)
                   previous_response_id: nil,  #   chain a stored /v1/responses turn
                   session_id: nil,            #   selects the session (see note)
                   model: nil, provider: nil, model_options: nil,
                   session_key: nil,           #   X-Hermes-Session-Key
                   idempotency_key: nil)       #   Idempotency-Key
client.runs.get(run_id)                        # GET  /v1/runs/{id}       => Run (poll)
client.runs.stream_events(run_id, after: nil, &block)
                                               # GET  /v1/runs/{id}/events[?last_seq=N] (SSE)
client.runs.stop(run_id)                       # POST /v1/runs/{id}/stop  => Run
client.runs.respond_approval(run_id, prompt, choice:)
                                               # POST /v1/runs/{id}/approval => RunPromptResponse
client.runs.respond_clarify(run_id, prompt, answer:)
                                               # POST /v1/runs/{id}/clarify  => RunPromptResponse
client.runs.steer(run_id, text)                # POST /v1/runs/{id}/steer    => true
client.runs.resolve_unknown(run)               # POST /v1/runs/{id}/resolve-unknown => RunUnknownResolution
```

Unlike chat/responses, a run is **server-side asynchronous**: `create` returns
immediately (`202`) with only `{ run_id, status: "started", replayed }`, and progress is
tracked by polling `get` or subscribing to `stream_events`. (Create-body
semantics, the status lifecycle, the failed-run analysis, retention/eviction, and
the full approval-flow wire shapes are in
[`hermes-api-server.md`](hermes-api-server.md) → Runs API.)

- **Create params** the client exposes: `input:` (required), `instructions:`,
  `conversation_history:` (OpenAI message array), `previous_response_id:` (an
  unknown id is silently ignored), `session_id:`, `model:` / `provider:` /
  `model_options:` (see Request parameters), `session_key:`, and
  `idempotency_key:`. `session_id:` **selects the session** and loads an
  existing session's stored history; the server resolves the session from body
  `session_id`, else the chained response's session, else the
  `X-Hermes-Session-Key` conversation, else the run id. `idempotency_key:`
  replays the original run (see Client construction → `idempotency_key:`); a
  conflicting reuse raises `ConflictError` (`idempotency_key_conflict`). Hitting
  the concurrent-run cap is a `429` (`RateLimitError`, retried first).
- **`Run`** is returned by `create`, `get`, and `stop` (`#id` aliases
  `#run_id`). `create`'s minimal Run carries only `run_id`, `status`, and
  `replayed` (`#replayed?`, `nil` on a poll), plus the header-sourced
  `#session_key`. The poll adds `admission_id`, `execution_generation`,
  `runtime` (→ `RunRuntime`, prefixed because `Capabilities` has an unrelated
  `Runtime`), `pending_controls` (→ `Array<RunPrompt>`; see Run controls),
  and, while a tool is active, `progress_at` / `tool`.
  **`output` and `usage` are always present on a poll**: in progress, `output:
  ""` and `usage: {}` (a `RunUsage` whose readers are all `nil`); cancelled,
  `output: ""` with the tokens spent so far; failed, `output` is a
  **user-facing failure message** and usage is all zeros. So the outcome comes
  from `status`, never `output`. There is no `error` field on a failed run.
  `output` / `usage` are `nil` only on the sparse shapes (create, and the stop
  ack of a live run). Entity files hold `Run` plus `RunUsage`/`RunRuntime`/`RunEvent`/etc.
- **`stop`** returns a `Run`. A live run gives the sparse `{ run_id, status:
  "stopping", admission_id }`; a queued run (cancelled at once) or an
  already-terminal run gives the full poll projection. An `unknown` run raises
  `ConflictError` (`unknown_execution`).
- **`stream_events`** is block-or-enumerator over `RunEvent` (the `event`-keyed
  frames; see Event wrapping). Without `after:` it replays from the first
  event. **Resume:** `after:` (an Integer `seq`, or `nil`) sends
  `?last_seq=<after>`, and the server sends only later events; no
  `Last-Event-ID` header and no client-side validation. The client **never
  reconnects on its own** (neither here nor in the retry layer); the YARD gives
  the recipe: track `event.seq` and record the terminal event in the block, and
  until a terminal event is seen, call again with `after:` the last seq seen.
  A stream is cut short either by an early server close (the result is `nil`)
  or by a dropped connection / read timeout (`ConnectionError` /
  `TimeoutError` raised mid-iteration); both resume the same way. The result
  is also `nil` when the stream resumed after the terminal event (the caller
  already has it). Caveats, in the YARD: a **slow consumer** (256 events
  behind) gets the stream closed, which looks like any cut-short stream; the
  **event buffer expires** about 300 s after the run was created once nobody is
  subscribed, after which `stream_events` raises `NotFoundError` while `get`
  still works (fall back to polling); and the server keeps the latest 1000
  events, so an older resume point yields a **`replay.truncated`** event first,
  an ordinary yielded event (`oldest_retained_seq`, `requested_seq`, and no
  `seq`). Run **status** is read from the durable admission row, so it outlives
  the in-memory run record; only the event buffer is short-lived.
- **`RunEvent`** readers follow the v0.23 event table: `seq`, `tool_call_id`,
  the terminal-event `completed?` / `partial?` / `interrupted?` (nilable),
  `turn_exit_reason`, `runtime`, `pending_steer`, `run.queued`'s `message`,
  `message.interim`'s `text` / `already_streamed?` (an event the spec missed;
  `text` was otherwise dropped with `reasoning.available`), and the
  `replay.truncated` readers. `error` (String, on `run.failed` /
  `run.interrupted`) and `error?` (the `tool.completed` boolean) split the
  overloaded field by type. The prompt events carry `prompt` (below);
  `approval.settled` / `clarify.settled` carry `prompt_id` and
  `execution_generation` (plain readers, also set on the request events); and
  `run.steered` carries `accepted?` (strict, the server only sends `true`).
  `RunEvent` has no `command` / `description` / `choices`: they live on
  `RunPrompt`.

**Run controls.** Every control method takes `run_id` explicitly (poll
entries carry none, and the chat approval reuses the endpoint with a
`chatcmpl` id). None takes an `idempotency_key:`, and none is retried after a
transport failure (see Retries). Refusals raise `ConflictError` (`409`), and
callers branch on `APIError#code`: there are no per-code subclasses. Wire
shapes: [`hermes-api-server.md`](hermes-api-server.md) → Runs API › Approval
workflow and Other run controls.

- **`RunPrompt`** (in `run.rb`) is one entity for both kinds of **prompt**
  (see `GLOSSARY.md`), on the `HealthCheck` union precedent: `kind`
  (`"approval"`/`"clarify"`), strict `approval?` / `clarify?` derived from it,
  `prompt_id`, `execution_generation`, optional `timeout_s`, and `choices`;
  optional `created_at` / `deadline_at` (epoch floats) and `remaining_s`, which
  streamed prompts normally lack (all v1.0; chat and session chat events carry
  them inside their `#prompt`);
  approval-only `command`, `description`, `edit` (raw passthrough; when present
  `choices` narrows to `["once", "deny"]`); clarify-only `question` and nilable
  `multi_select?`. A `pending_controls` entry and an `approval.request` /
  `clarify.request` payload are the **same prompt dict** server-side, so both
  wrap into it: `Run#pending_controls` (`[]` on a poll with nothing pending,
  `nil` when absent) and `RunEvent#prompt` (built from the event's own hash on
  the two request events, `nil` on every other). A pending **clarify** leaves
  the run `running` (only a pending approval sets `waiting_for_approval`), so
  callers look at `pending_controls`, not `status`. A caller that persisted
  only the ids builds `RunPrompt.new({"prompt_id" => …, "execution_generation"
  => …})`; it has no `kind`.
- **`respond_approval(run_id, prompt, choice:)`** sends exactly `{request_id:
  prompt.prompt_id, execution_generation: prompt.execution_generation,
  choice:}`. `choice` is `once`/`session`/`always`/`deny`, and is **not**
  validated against `prompt.choices` locally (the server's `400
  invalid_params` → `BadRequestError`). ⚠️ `always` writes a permanent server
  `command_allowlist` entry and `session` auto-approves for the rest of the
  gateway session — prefer `once`/`deny` unless those side effects are
  intended. (Gating is only active under `approvals.mode: manual` with a
  non-container backend.) A deny still ends the run `completed`. `run_id` may
  also be the `chatcmpl-…` id of a live streaming chat turn, with the
  normalized prompt of a `ChatApprovalRequest` (see Streaming → Event
  wrapping); once that turn has ended the answer is `409 not_found`, not
  `approval_not_pending`. While the turn is live, `get(chatcmpl_id)` also
  returns a full poll.
- **`respond_clarify(run_id, prompt, answer:)`** sends exactly `{request_id,
  execution_generation, answer}` to the unadvertised `/clarify` endpoint.
  `answer` is a String even for `multi_select`; `""` skips the question.
- **Kind guard:** both respond methods raise `ArgumentError`, with no request,
  when `prompt.kind` is present and names the other kind (else the server
  answers a misleading `409 approval_not_pending`). A kind-less prompt passes.
  Both return **`RunPromptResponse`**:
  `run_id`, `status`, `prompt_id`, and strict `resolved?` /
  `already_resolved?` derived from `status`. `already_resolved` is a status,
  never raised: the prompt settled some other way (timeout, another answer)
  between the server's pending check and this answer, so the answer may not
  have applied. It is **not** an idempotent replay: answering a prompt that
  is already settled raises `approval_not_pending`. Codes: `stale_generation`
  (the run is no longer executing that generation), `approval_not_pending`
  (unknown, settled, or the other kind).
- **`steer(run_id, text)`** sends `{input: text}` (the server also takes
  `message`/`text`) and returns **`true`**, since the ack always says
  `accepted: true` (the `jobs.delete` precedent; no entity). Codes:
  `run_not_accepting_steer` (not `running`) and `steer_not_accepted` (409),
  `invalid_steer_input` (400, blank text), `steer_failed` (500,
  `ServerError`). Unconsumed steer text comes back as the terminal event's
  `pending_steer`.
- **`resolve_unknown(run)`** takes the **`Run` from `get`**, so the caller
  resolves exactly the admission it observed in `unknown`, and sends exactly
  `{admission_id, execution_generation}` read from it (and posts to its
  `run_id`). An admission mismatch is `409 not_found`; a generation mismatch, or
  an admission no longer `unknown`, is `409 stale_generation`; repeating a
  successful resolution returns the same receipt. It returns
  **`RunUnknownResolution`**: `run_id`, `admission_id`, `status` (the
  **admission** status `queued`/`started`/`unknown`/`terminal`, not a run
  status), `outcome`, `execution_generation`, `sequence`, `authority_epoch`;
  the internal-looking `ref` stays in `#to_h`.
- **Testing:** `respond_clarify` and `resolve_unknown` are unit-only (clarify
  can't be triggered reliably; `unknown` needs a gateway restart mid-run).
  Integration covers deny (polled and from inside a `stream_events` block),
  steer (held open by a `sleep` tool call), and the opt-in approve path.

### `client.jobs` — Jobs API (scheduled background work, under `/api/jobs`)

```ruby
client.jobs.list(include_disabled: false)     # GET    /api/jobs          => [Job]
client.jobs.create(name:, schedule:,          # POST   /api/jobs          => Job
                   prompt: nil, repeat: nil, deliver: nil, skills: nil,
                   timezone: nil, paused: nil, paused_reason: nil)
client.jobs.get(job_id)                       # GET    /api/jobs/{id}      => Job
client.jobs.update(job_id,                    # PATCH  /api/jobs/{id}      => Job
                   name: nil, schedule: nil, prompt: nil, repeat: nil,
                   deliver: nil, skills: nil, timezone: nil)
client.jobs.delete(job_id)                    # DELETE /api/jobs/{id}      => true (server: {ok:true})
client.jobs.pause(job_id)                     # POST   /api/jobs/{id}/pause  => Job
client.jobs.resume(job_id)                    # POST   /api/jobs/{id}/resume => Job
client.jobs.trigger(job_id, prompt: nil)      # POST   /api/jobs/{id}/run    => Job (fire out-of-schedule)
```

(Plus `**extra` on `create`/`update`, per the request-parameter convention —
omit nil fields from the body. The endpoints live under `/api/jobs`, not `/v1`,
so `Jobs` carries its own prefix. Full request/entity/lifecycle/error wire detail:
[`hermes-api-server.md`](hermes-api-server.md) → Jobs API.)

**Client API decisions:**

- **`trigger`, not `run`, for `POST /api/jobs/{id}/run`** — matches the docs' verb
  and avoids colliding with the `runs` resource. It is **asynchronous**: it returns
  the `Job` (with `next_run_at` advanced), not the run's result. The fire is an
  extra run (it does not count toward `repeat.completed`). The optional
  `prompt:` adds one-off context for that fire; without it the POST body is
  empty.
- **Exhausted jobs are kept as `state: "completed"`.** One-shot and
  `repeat.times`-capped jobs are no longer deleted once exhausted: they stay with
  `enabled: false` and `next_run_at: nil`, drop off the default `list`, and `get`
  still returns them until a server retention sweep prunes them (then
  `NotFoundError`). `trigger` on a completed job is a `500` (`ServerError`).
  Documented on the resource, `get`, `trigger`, and `Job#state`.
- **Params exposed:** `name`/`schedule` (required), `prompt`, `repeat`, `deliver`,
  `skills`, and `timezone` on both `create` and `update`; `paused`/`paused_reason`
  on `create` only. The server **silently drops `script`/`no_agent`** and
  **ignores `model`/`provider`/`base_url`/`workdir`/`context_from`**, so none of
  those are params (read-only entity readers only). PATCH also accepts `enabled`
  and `skill`; those stay reachable through `**extra` rather than named params.
  The server rejects a job with nothing to run (no `prompt`, script, or skills)
  with a `400`.
- **Offset-less timestamps are documented, not fixed up.** What the server makes
  of a `schedule` such as `"2027-06-01T09:00:00"` depends on its version and
  configured zone ([`hermes-api-server.md`](hermes-api-server.md) → Schedule
  object). YARD on `create` tells callers to send an explicit offset; the client
  doesn't parse the string.
- **`include_disabled:`** on `list` → the undocumented `?include_disabled=true`
  query param (default excludes disabled jobs, that is paused **or completed**
  ones).

**`Job` entity modeling** (follow [[entity-conventions]] — a reader for every
field in the entity table in `hermes-api-server.md`; here are the resource-
specific decisions that convention alone doesn't settle):

- Wrap the nested objects as their own prefixed sub-entities (one file,
  `entities/job.rb`, holds them all — as `run.rb` holds `Run`/`RunUsage`/etc.):
  - **`JobSchedule`** for `schedule` — a **tagged union on `kind`**, modeled the
    way `RunEvent` handles its heterogeneous `event` field: one wrapper with a
    `kind` reader, `once?`/`interval?`/`cron?` predicates, `display`, and a
    reader for each kind's payload (`run_at`, `minutes`, `expr`) that is `nil`
    when not of that kind. (Do **not** make polymorphic subclasses.)
  - **`JobRepeat`** for `repeat` — `times` (nullable) and `completed`.
  - **`JobOrigin`** for `origin`, now populated on API-created jobs (`platform`,
    `chat_id`, and the request-provenance fields).
  - **`JobFailure`** for `last_failure` (`at`, `detail`; sticky across later
    successes).
  - **`JobExecution`** for the list-only `latest_execution` / `live_execution`
    (the source-derived execution row).
- **`enabled_toolsets` and `monitor_state` stay raw passthroughs** (always `null`
  via this API, shape unobserved), with `#to_h` / `#[]` as the escape hatch — do
  **not** invent wrapper classes for them.
- **`profile` was removed** from the entity and has no reader. The optional keys
  that appear only when set (`grace_minutes`, `catch_up`, … — see the wire
  reference) get **no readers**: they are source-derived and never observed, so
  the class YARD points at `#to_h` for them.
- Boolean readers: `no_agent?` is strict (`!!` — absent means the agent runs)
  while `enabled?` is a nilable passthrough, as is `last_run_silent?` (v1.0;
  absent until the job has run there); see the boolean-reader convention.
  `JobExecution#handoff_pending?` is nilable and maps the server's SQLite `0`/`1`
  integer explicitly (**not** `!!`, since `!!0` is `true` in Ruby).
- **Timestamps stay strings.** `created_at` / `next_run_at` / `last_run_at` /
  `paused_at` are **ISO-8601 strings with offset** — unlike the runs/responses
  epoch-float timestamps. Expose them verbatim (no Time parsing); just note the
  format difference so no one assumes the runs convention.
- `#id` is the natural reader for the `id` field (no aliasing needed — contrast
  `Run#id`, which aliases `run_id`).

**Implementation notes for the resource** (all now implemented and verified
against the live `hermes-test` gateway):

- **`Transport#patch`** was added (plus `FakeTransport#patch`). No jobs endpoint
  returns session-continuity headers, so `patch` returns the **bare parsed body**
  (like `get`/`delete`), not a `Transport::Result`. `create`/`pause`/`resume`/
  `trigger` go through `post`; the resource just takes `.body` off its `Result`.
- **`pause`/`resume`/`trigger` POST an empty JSON object** (`trigger` sends
  `{"prompt": …}` only when given one).
- **`delete` maps `{ok: true}` → `true`** (the only endpoint not returning a job).
- **Validation errors are `400`s:** `create`/`update` with an unparseable
  `schedule` raise `BadRequestError` (it was a `500` before Hermes v0.23), as do
  the other validation failures (missing `name`/`schedule`, nothing to run, bad
  id); an unknown id is a `404`.
- **Bare durations are recurring:** a `"30m"` schedule parses to an `interval`
  (it was one-shot before v0.23); `"in 2h"` is the one-shot relative form.

### `client.sessions` — sessions (`/api/sessions*`)

```ruby
client.sessions.list(limit: 50, offset: 0,          # GET    /api/sessions             => Page<Session>
                     source: nil, include_children: nil,
                     title: nil, include_hidden: nil)
client.sessions.create(id: nil, title: nil,         # POST   /api/sessions             => Session
                       system_prompt: nil,
                       model: nil, provider: nil, **extra)
client.sessions.get(id)                             # GET    /api/sessions/{id}        => Session
client.sessions.update(id, title: nil,              # PATCH  /api/sessions/{id}        => Session
                       pinned: nil, archived: nil, hidden: nil,
                       unread: nil, end_reason: nil, **extra)
client.sessions.delete(id)                          # DELETE /api/sessions/{id}        => true
client.sessions.transcript(id, limit: 500,          # GET    /api/sessions/{id}/messages
                           offset: 0, order: nil,   #                               => Page<TranscriptMessage>
                           include_compacted: nil,
                           tool_preview_chars: nil, before_cursor: nil)
client.sessions.transcript_message(id, message_id)  # GET    /api/sessions/{id}/messages/{message_id}
                                                    #                               => TranscriptMessage (v1.0)
client.sessions.fork(id, new_id: nil, title: nil,   # POST   /api/sessions/{id}/fork   => Session (the child)
                     **extra)
```

The gateway's **sessions**: every turn from every surface lands in one (see
**Session** and its neighbors in [`GLOSSARY.md`](../../GLOSSARY.md)). The
endpoints live under `/api`, not `/v1`, so `Sessions` carries its own prefix,
like `Jobs`. Session chat (`/api/sessions/{id}/chat[/stream]`) is the
`chat` / `stream_chat` pair, specified below under **Session chat**. Full wire
detail: [`hermes-api-server.md`](hermes-api-server.md) →
Sessions.

**Client API decisions:**

- **The model lock is not wrapped.** `POST /api/sessions/{id}/model` is the
  desktop model picker's backend: it does not validate the model name, it
  overwrites the session's `model`, and only session chat reads it. The same
  effect is available per turn through session chat's fields. See Known
  limitations.
- **`transcript`, not `messages`**, for `/messages`, following the glossary
  (**Transcript**; "messages" on its own is avoided). YARD names the wire
  path. **`transcript_message`** fetches one row (v1.0) and is named after the
  entity it returns. On v0.23 the route doesn't exist, so it always raises
  `NotFoundError`, with a `nil` `#code`; the client doesn't probe for support,
  since `/v1/capabilities` doesn't advertise it.
- **Tool previews.** `transcript`'s `tool_preview_chars:` (v1.0) shortens long
  tool output and carries over to `next_page`. YARD tells callers to check
  `content_truncated?`, because shortened JSON can still parse with keys
  missing.
- **Paging** follows Conventions › Paged lists: `list` and `transcript` each
  make one request and return a `Page`, and the client always sends `limit`
  (and `order` on the transcript). `list`'s four filters are pass-throughs:
  the client does **not** check that `include_hidden` is only honored with
  `title`; YARD says so, and that **archived sessions are never listed**
  unless they are also pinned (the pinned back-fill includes them).
  `transcript`'s `order` (`:oldest` / `:latest`, symbol or string) is not
  validated client-side: a bad value comes back as the server's
  `400 invalid_pagination` (`BadRequestError`).
- **`create`** takes `id:` (wire `id`; minted by the server when absent),
  `title:`, `system_prompt:`, `model:` and `provider:`. YARD on `model:` /
  `provider:` says the server stores them as an unconfirmed model lock that
  only session chat reads. `require_model_lock` and the lock's
  `model_options` are not keywords (consistent with leaving the model lock
  out), and neither is `source`: unknown values silently become `api_server`,
  and a non-API source makes the server refuse every later API turn on the
  session. All three stay reachable through `**extra`. YARD documents the
  **"Bot Chat" trap**: `title: "Bot Chat"` with no `id` goes down the server's
  peer-DM path, with different behavior and errors.
- **Ending a session is an `update` keyword**, `end_reason:`, not a verb
  (`end` is a Ruby keyword; "close" is on the glossary's avoid list for
  **Ended**). YARD: a non-empty string ends the session; the first value wins;
  `""` doesn't clear it; nothing un-ends a session.
- **`update`** takes all six PATCH fields. The request-parameter convention
  omits `nil` keywords, so **`title: ""` clears the title**: the server
  stores a `null` title as `""` anyway, so the two are the same on the wire
  (source-derived). YARD notes that `unread` is write-only (never read back),
  that `pinned: true` clears `hidden`, and that the fields are written one at
  a time, so a failure after a title check can leave earlier fields applied.
  `**extra` is kept for consistency even though the server currently rejects
  unknown keys with `400 unsupported_session_field`.
- **`fork`** takes **`new_id:`** for the child's id (wire `id`; the positional
  `id` is the source) and `title:`. The client always sends a JSON object
  (at least `{}`), which the server requires. It returns the child; the
  source is now ended with `end_reason: "branched"`.
- **Ids are escaped in paths.** Session ids are caller-chosen and may hold
  `?`, `#`, `%` or spaces, so every `/api/sessions/{id}…` path percent-encodes
  the id as one segment (`::URI.encode_uri_component`); the server decodes it.
- **`delete`** maps `{object: "hermes.session.deleted", deleted: true}` →
  `true`, like `jobs.delete`.
- **No navigation on entities.** `Session` has no `#transcript`, `#fork` or
  `#parent`: entities never hold a fetch hook (only `Page` does). Callers write
  `client.sessions.transcript(session.id)` and
  `client.sessions.get(session.parent_session_id)`.

**Sharp edges: documented, not absorbed.** Each raises its normal error class
and is described in YARD on its method; the client adds no pre-checks (they
would race) and no recovery:

- `fork` with a title already in use → `400 invalid_title` (`BadRequestError`)
  **after** the untitled child exists with the transcript and the source has
  ended. The error does not name the child.
- A deleted id is **retired for good**: `create` (or `fork` with `new_id:`)
  reusing it fails, `create` with `409 session_deleted` (`ConflictError`) and
  `fork` with a bare-text `500` (`ServerError`, not retried; no child is made
  and the source is not ended).
- `delete` on an already-deleted id → `404` (`NotFoundError`), not an
  idempotent success; `delete` during a live turn → `409 session_active_turn`
  (`ConflictError`).
- Retries are unchanged (see Retries): `create` / `fork` are keyless POSTs,
  retried only on `429` / `503` (including `503 session_db_unavailable`);
  GET / PATCH / DELETE are also retried after a transport failure. So a
  `delete` that succeeded but lost its connection can come back as a `404`
  from the retry; YARD on `delete` says so.

**`Session` entity** (`entities/session.rb`; follows [[entity-conventions]]):
one class for every endpoint. Single-session responses unwrap the
`{object: "hermes.session", session: {…}}` envelope; list rows are wrapped
directly.

- A flat reader for every whitelisted field: `id`, `source`, `user_id`,
  `model`, `title`, `started_at`, `ended_at`, `end_reason`, `message_count`,
  `tool_call_count`, `api_call_count`, `input_tokens`, `output_tokens`,
  `cache_read_tokens`, `cache_write_tokens`, `reasoning_tokens`,
  `estimated_cost_usd`, `actual_cost_usd`, `parent_session_id`. The counters
  are not grouped into a usage sub-entity.
- List-only `last_active` and `preview` are readers that are `nil` on
  get / create / update / fork. `_lineage_root_id` gets no reader (`#[]`).
- Timestamps stay **epoch floats**, as in runs (unlike jobs' ISO strings).
- Booleans, strict (`!!`): `pinned?`, `archived?`, `hidden?`,
  `has_system_prompt?`, `has_model_config?`, and `internal_child?` (wire
  `is_internal_child`). Plus the convenience **`ended?`** (`ended_at` is not
  `nil`).

**`TranscriptMessage` entity** (`entities/transcript_message.rb`): one row of
a transcript. Flat readers for the whitelist: `id` (an **Integer**, increasing
across the whole store, so not contiguous within a session), `session_id`,
`role`, `content`, `tool_call_id`, `tool_calls` (raw `Array<Hash>` in the
OpenAI shape plus `call_id` / `response_item_id`; not wrapped), `tool_name`,
`timestamp` (epoch float), `token_count`, `finish_reason`, `reasoning`,
`reasoning_content`, `display_kind`, and on shortened rows only (v1.0),
`content_bytes` and `content_chars`. `content_truncated?` is strict, since a row
without the key was not shortened. No role predicates and no filtering
helpers. YARD warns that roles include `session_meta` (with `nil` content) and
may grow, and that `display_kind` is unreliable for telling user turns apart
(a genuine session-chat user turn comes back `"internal_notification"`).

#### Session chat (`POST /api/sessions/{id}/chat`, `…/chat/stream`)

```ruby
client.sessions.chat(id, message:,                  # POST /api/sessions/{id}/chat        => SessionChatCompletion
                     instructions: nil, author: nil,
                     model: nil, provider: nil, model_options: nil, **extra)
client.sessions.stream_chat(id, message:, …same keywords…, &block)
                                                    # POST /api/sessions/{id}/chat/stream (SSE)
                                                    #   streams SessionChatEvent; result SessionChatCompletion (or nil)
```

Runs one **turn** on an **existing** session, with context loaded from its
**transcript** (an unknown id is `404 session_not_found`, raised before any
stream opens). Wire detail: [`hermes-api-server.md`](hermes-api-server.md) →
Session chat.

**Placement and request.**

- The verbs live on `client.sessions`, not on the `Session` entity (entities
  hold no fetch hook) and not on a separate resource or handle. The id is
  positional, like every other sessions method; streaming follows the
  `stream_` prefix convention.
- `message:` (required) follows the wire's primary key (alias `input`): a
  String, or a chat-completions content-parts Array for images.
  `instructions:` (wire `system_message`; the server takes both) matches runs
  and Responses; YARD says it applies to **this turn only** and is not
  persisted. `author:` is a passthrough Hash (memory attribution).
  `model:` / `provider:` / `model_options:` follow Request parameters;
  `require_model_lock` goes through `**extra`, consistent with leaving the
  model lock unwrapped.
- **No `session_key:`**: the route only echoes `X-Hermes-Session-Key`, so it
  has no effect. **No `idempotency_key:`**: the server ignores the header and
  a repeat runs a **second turn**; YARD says so. Retries are unchanged (see
  Retries): these are keyless POSTs, retried only on `429` / `503`, never
  after a transport failure (which would double the turn).
- **Conversation vs. transcript.** YARD on both verbs says context comes from
  the session's transcript, and that a session a Responses **Conversation**
  also writes to gives the two surfaces different histories (the Conversation
  reads stored responses, not the transcript), so don't mix them on one
  session. `responses.create` and `Responses#conversation` carry the mirror
  sentence. Wire evidence: → Sessions › Sessions and the other surfaces.

**`SessionChatCompletion`** (`entities/session_chat.rb`, with the other
session-chat entities): the sync body (`object:
"hermes.session.chat.completion"`), and also the stream's aggregate.

- `status` with strict `completed?` / `failed?` / `incomplete?` /
  `cancelled?` carries the turn's **Outcome**. A failed or partial turn is
  still a `200` with no error field, so **nothing raises**; YARD says
  `status` is the only signal.
- `session_id` is the **effective** id (it can differ from the path id after
  a mid-turn compression; YARD says so). No header readers: the session-key
  echo is unused.
- `message` → **`SessionChatMessage`** (`role`, `content`); convenience
  **`text`** = `message.content`.
- `usage` → **`SessionChatUsage`** (`input_tokens` / `output_tokens` /
  `total_tokens`, Responses-style).
- `runtime` → **`RunRuntime`**, reused because it is the same server dict
  (the `ChatApprovalRequest#prompt` → `RunPrompt` precedent);
  `model_lock` stays in it.
- Stream-only, `nil` on a sync result: **`run_id`** (the handle for
  `runs.get` / `runs.stop`) and **`error`** (String; see the stream rules
  below).

**`SessionChatEvent`** (one class for the whole dialect, on the `RunEvent`
precedent; not `RunEvent` itself, whose shapes differ). The payloads carry no
event name, so `Stream` injects the SSE `event:` name (see Streaming → Event
wrapping, `name_key:`). Readers:

- `event`; the envelope `session_id`, `run_id`, `seq`, `ts`.
- `message_id`: the payload's `message_id`, falling back to `message["id"]`
  on `message.started`, so one reader serves every event. It is the turn's
  stream id, **not** a transcript row id.
- `delta` (`assistant.delta`, `tool.progress`), `content`
  (`assistant.completed`), `text` / `already_streamed?` (`assistant.commentary`;
  **Commentary**), `tool_name` / `tool_call_id` (v1.0) / `preview` / `args`
  (`tool.*`).
- Terminal flags `completed?` / `partial?` / `interrupted?` (nilable),
  `turn_exit_reason`, `pending_steer`.
- `user_message` (`run.started`) → `SessionChatMessage`; `messages`
  (`run.*`) → `Array<TranscriptMessage>` (the `/messages` row shape without
  ids, so `#id` is `nil`); `usage` → `SessionChatUsage`; `runtime` →
  `RunRuntime`; `error` (`error` event's `message`).
- `prompt` on `approval.request`: a **normalized `RunPrompt`**, exactly as
  `ChatApprovalRequest#prompt` (`prompt_id` ← `request_id`, `kind` ←
  `"approval"`), `nil` on every other event.
- `done`, `message.started`, `run.queued`'s `status` / `delivery_id`, and
  the approval's duplicate `timestamp` get no special readers (`#to_h`).

**Stream rules.**

- **Aggregation** builds a `SessionChatCompletion` in the sync shape:
  `status` from the terminal event (`run.completed` → `"completed"`,
  `run.failed` → `"failed"`, `run.cancelled` → `"cancelled"`; the stream never
  reports `incomplete`, since the server folds a partial turn into `failed`,
  and YARD says so); `message.content` from **`assistant.completed.content`**,
  not the joined deltas (which can carry leading whitespace the final content
  has trimmed); `usage` / `runtime` from the `run.*` event; `session_id` and
  `run_id` from the envelope. A stream cut short before any `run.*` (and not
  ended by an `error`) yields `nil`, like `RunEvent.terminal`.
- **The `error` event** (it replaces `assistant.completed` and `run.*`, and
  has only `message`, no `code`):
  - `message == "permission_denied"` (a session with a non-API source) raises
    **`ConflictError`** when the frame arrives, mirroring the sync route's
    `409` (see Errors).
  - Any other `error` (the turn raised) is yielded and **never raised**; the
    aggregate is `status: "failed"` with `#error` set to the message. The
    trailing `done` still arrives and is yielded.
- **Approvals, stop, polling go through `client.runs`**; there are no
  session-side controls. YARD on `stream_chat` gives the recipe: answer with
  `client.runs.respond_approval(event.run_id, event.prompt, choice:)` from
  inside the block (relying on streams having their own connection); stop
  with `client.runs.stop(event.run_id)`; after a drop, poll
  `client.runs.get(run_id)` or read `sessions.transcript`, because the stream
  is **not resumable** (`runs.stream_events` on its `run_id` is a `404`).
  Clarify prompts never reach this stream. Leaving the stream early doesn't stop
  the turn. YARD on sync `chat` warns that it has **no approval hook** (see
  `client.chat` › Unanswerable approvals).

**Testing.** Integration (cheap prompts, see the cost discipline): a sync
turn; a streamed text turn; a streamed "run 'date'" tool turn; a streamed
**deny** from inside the block via `runs.respond_approval`. Unit-only: the
`permission_denied` refusal, a non-refusal `error` event, the cut-short
`nil` result, and the approve path. `runs.stop` on a session-chat `run_id`
is untested (see Known limitations).

### `client.models` / `client.capabilities` — discovery (`/v1`)

```ruby
client.models.list      # GET /v1/models        => [Model]
client.capabilities.get # GET /v1/capabilities   => Capabilities
                        #   (chat_completions, responses_api, run_submission, ...)
```

Both are cheap, offline-friendly (no LLM call). `Capabilities` wraps the
`/v1/capabilities` object (`features` matrix + `endpoints` map — the server's own
route advertisement); `Model` wraps each entry of the `/v1/models` list. **Both
lists are hardcoded single-element / non-paginating server-side**, so the
plain-Array convention is permanently safe here. `Model#permission` is **not**
exposed as a reader — the field is a structurally-always-empty `[]` (as are the
`logprobs: []` arrays in chat/Responses output). Wire shapes:
[`hermes-api-server.md`](hermes-api-server.md) → Discovery.

`Features` has a strict (`!!`) `?` reader for every boolean flag, including flags
for resource groups this client does not wrap (sessions, audio, …).
`features.runs_idempotency` is an object, not a flag, so it is wrapped in a
**`RunsIdempotency`** sub-entity (strict `supported?` and `durable?`, plus
`retention_seconds`). Jobs are still not advertised: `features.jobs_admin?` is
`false` even though `client.jobs` works with the API key.

### `client.skills` / `client.toolsets` — agent inventories (`/v1`)

```ruby
client.skills.list    # GET /v1/skills    => [Skill]
client.toolsets.list  # GET /v1/toolsets  => [Toolset]
```

Both are cheap, read-only inventories (no LLM call) that take no parameters.
The server never paginates them, so the plain-Array convention is permanently
safe. Terms: **skill** and **toolset** in [`GLOSSARY.md`](../../GLOSSARY.md).
Wire shapes: [`hermes-api-server.md`](hermes-api-server.md) → Skills, toolsets
& model options.

- **`Skill`** reads `name`, `description`, and `category` (`nil` for a skill
  directly under the skills dir). The server omits disabled skills.
- **`Toolset`** reads `name`, `label` (raw: the leading emoji is kept),
  `description`, `tools` (`Array<String>`, may be `[]`), and the strict (`!!`)
  `enabled?` (on for the api_server platform) and `configured?` (credentials
  present). The two flags are independent. The server always sends both keys.
- The toolsets body's top-level `platform` (hard-coded `"api_server"`) is
  dropped: the method returns a bare Array.

### `client.model_catalog` — providers and their models (`GET /api/model/options`)

```ruby
client.model_catalog.get(include_unconfigured: nil, refresh: nil)  # => ModelCatalog
```

The gateway's **model catalog**: every **provider** it can route a turn to,
with its upstream model ids, auth state and per-model capability hints. The
accessor deliberately does **not** follow the wire name (`model_options`):
`model_options:` is already the per-turn hints keyword on chat, Responses and
runs, and the two meet at the point of use (a catalog row's capabilities say
which `model_options:` keys make sense). YARD on the resource names the wire
path and the `features.model_options` flag.

It is also deliberately **not** under `client.models`. `/v1/models` lists
**model routes** (the agent's own id and its aliases); the catalog lists
**upstream model ids**. The two share no ids (see **Model route** in
[`GLOSSARY.md`](../../GLOSSARY.md), and the wire reference's "Model options
vs. `GET /v1/models`"). YARD on `ModelCatalog` points callers to `/v1/models`
for OpenAI-style discovery, and explains that a picked row maps onto a request
as `provider: row.slug, model: row.models[i]`.

**Parameters.** Both are omitted when `nil`, so the server's defaults apply,
and are serialized as `"true"` / `"false"` query values. `include_unconfigured`
defaults to **true** server-side, which adds an empty "setup skeleton" row for
every unconfigured known provider (~20 KB vs ~3 KB on `hermes-test`); the YARD
says so. `refresh: true` probes custom endpoints and fetches pricing live
(slower, no LLM call). No `**extra`: this is a GET.

**Entities** (all in `entities/model_catalog.rb`):

- **`ModelCatalog`**: `providers` → `Array<ModelProvider>`; `model` and
  `provider`, the profile's configured default, passed through as `""` when
  unset (like `Run#model`); and the convenience `current_provider`, the row
  whose `is_current` is true, or `nil`.
- **`ModelProvider`**: a reader for every documented key, `nil` when absent:
  `slug`, `name`, `models` and `featured_models` (`Array<String>`),
  `total_models`, `source` (open-ended string), `auth_type`, `key_env`,
  `warning`, `api_url`, `aliases`, `reauth_email` (v1.0). Booleans: strict
  `current?` (wire `is_current`), `user_defined?` (wire `is_user_defined`) and
  `authenticated?`, which are always present; nilable `native_catalog_empty?`,
  which only user-defined endpoint rows carry, and nilable `reauth_required?`
  (v0.23 can't say). YARD warns that `api_url` exposes internal network
  addresses, and `reauth_email` an account email address, to any key holder.
  They get readers anyway: `#to_h` and `#inspect` already show both.
  - `capabilities` → `Hash<String, ModelCapabilities>` keyed by model id:
    strict `fast?` and `reasoning?`; nilable `ultrafast?`, `daybreak?`,
    `can_disable_reasoning?`, `persistent_reasoning?`; and `context_window` and
    `reasoning_efforts` (the last three v1.0).
  - `usage` → **`ProviderUsage`**: `windows` → `Array<ProviderUsageWindow>`
    (`label`, `used_percent`, `resets_at`, `scope`) and `accounts` →
    `Array<ProviderUsageAccount>` (`id`, `label`, `windows`, `state`,
    `resets_at`). v1.0 adds `last_known` → `ProviderLastKnownUsage`
    (`windows`, `as_of`, `expires_at`, `reason`, `retry_at`), `model_shares` →
    `Array<ProviderModelShare>` (`model_id`, `percent`), and nilable
    `on_demand?` and `unavailable?`. A plugin's display settings are not
    modeled.
  - `limit` → **`ProviderLimit`**: `scope`, `resets_at`, and `models` (a raw
    `Hash<String, String>` of model id → ISO-8601 time).
  - `pricing` → `Hash<String, ModelPricing>` keyed by model id: `input`,
    `output`, `cache`, and strict `free?` (always sent).
  - Timestamps stay strings, as everywhere else in the client.
  - The `nous`-row-only fields (`plan_usage`, `free_tier`, `pricing_pending`,
    `unavailable_models`, `usage_multipliers`, …) are not modeled; they stay
    reachable through `#[]` / `#to_h`.

**Shared behavior of the three resources:** errors map by status as usual (the
model catalog's `500` carries a wrong `type: invalid_request_error`, which the
client ignores; `#code` is `"model_options_failed"`). They are GETs, so they
get the safe-to-repeat retries. The client does not consult
`features.skills_api?` / `features.model_options?` before calling, and toolsets
has no feature flag.

### `client.health` — health (root paths, no `/v1`)

```ruby
client.health.check     # GET /health           => Health  (#status == "ok")
client.health.detailed  # GET /health/detailed   => HealthDetails
```

`/health` needs no API key; **`/health/detailed` requires it** (a keyless
client gets `AuthenticationError`). `Health` reads `status`, `platform`, and
`version`.

`HealthDetails` is an **independent `Entity`** (not a `Health` subclass) with a
reader for every field of the detailed body: `status`, `platform`, `version`,
`gateway_state`, `active_agents`, `exit_reason`, `updated_at`, `pid`,
`last_heartbeat`, the nilable gateway state flags `gateway_busy?` and
`gateway_drainable?`, and these wrapped objects:

- `readiness` → **`HealthReadiness`** (`status`, `checks`). `checks` is a `Hash`
  keyed by check name whose values are **`HealthCheck`** sub-entities. One
  class serves every check (the way `JobSchedule` handles its union): `status`
  plus every observed per-check field, `nil` when that check doesn't carry it
  (`used_percent`/`free_bytes` from `disk`;
  `state`/`connected_platforms`/`platforms` from `gateway`;
  `active_api_runs`/`process_completions`/`active_delegations` from
  `background_queues`).
- `platforms` → a `Hash` keyed by platform name whose values are
  **`PlatformStatus`** sub-entities (`state`, `error_code`, `error_message`,
  `updated_at`, `writer_pid`, `writer_start_time`, nilable `needs_attention?`,
  `retrying_since`, `listener_base`, `metrics`).
- `api_server` and `PlatformStatus#metrics` → **`ApiServerMetrics`** (`host`,
  `port`, `active_runs`, `stored_runs`, `last_request_at`, `last_heartbeat`,
  `metrics_today`).
- `metrics_today` (top level and on `ApiServerMetrics`) →
  **`HealthDailyMetrics`** (`day`, `requests`, `messages`, `tokens`,
  `latency_p95_ms`).

Wire shapes: [`hermes-api-server.md`](hermes-api-server.md) → Health.

## Internal layering

- **`Transport`** is the single chokepoint for HTTP: it owns the `http` gem
  connection, attaches the `Authorization` (and optional `Idempotency-Key`)
  headers, serializes/parses JSON, maps status codes to the error hierarchy,
  and exposes `get` / `post` / `delete` / `patch`. `post` (and
  `stream_post`) take an optional `headers:` for per-request headers (e.g. the
  session-continuity headers) and return a `Transport::Result` (`body` +
  normalized, downcased-key response `headers`); `get` / `delete` return the
  bare parsed body, since no caller needs their headers. It also opens SSE
  streams via `stream_post` / `stream_get`, each on its own dedicated
  connection rather than the persistent session (see Client construction
  and configuration → Transport / connection) — checking the response status
  up front (so errors raise before any streaming) and handing the live
  response body to `Stream` wrapped (`map_stream_errors`) so that a
  connection/read failure encountered *mid-stream* (the body is read lazily,
  after the request returns) is mapped to `TimeoutError`/`ConnectionError`,
  the same as on a non-streaming request, rather than leaking the raw
  `http`-gem exception. This keeps `Stream` HTTP-agnostic: it only ever sees
  mapped errors.
  Every request method (`get` / `post` / `patch` / `delete` / `stream_post` /
  `stream_get`) runs inside one private retry loop (`with_retries`): each
  attempt runs the existing request, status check and (non-streaming) body
  read inside `map_request_errors`, so a transport failure anywhere in the
  attempt is a mapped `ConnectionError`/`TimeoutError`, and the loop decides
  from the raised error, the HTTP method, and whether the request headers
  carry `Idempotency-Key` (see Retries). For streams, an attempt ends at the
  status check, so body reads happen outside the loop.
- **Resource objects** are thin: they build paths and params and delegate to
  `Transport`, wrapping results in the appropriate `Entity` subclass.
- **`Stream`** consumes the response body's byte chunks, parses SSE frames
  in-house (no external SSE library), wraps each frame's `data` payload in an
  event wrapper, and implements the block-or-enumerator contract. The
  `event_class:` may be a single `Entity` subclass (wrapping every frame) or a
  callable that picks the class from the frame's SSE `event:` name — the latter
  lets one stream surface heterogeneous events (chat routes its named frames
  five ways and Responses splits off `hermes.status`; see Streaming → Event
  wrapping). It is single-pass and
  HTTP-agnostic (it consumes anything yielding String chunks via `#each`), and
  builds the final aggregated object via an injected aggregator — for chat,
  `ChatCompletion.from_chunks`, which ignores non-chunk events (the chat stream
  sends no final aggregate object, so it is reconstructed from the deltas).
- **`Entity`** is the wrapper base (method readers + `#to_h` + `#[]`).
- **JSON parsing has one chokepoint, `Util.parse_json`** (used by both
  `Transport#handle` and `Stream#dispatch`): a body expected to be JSON but
  unparseable raises **`MalformedResponseError`** — a direct `Error` subclass, not
  an `APIError` (the HTTP request itself succeeded), carrying the raw text as
  `#body` and the `JSON::ParserError` as `#cause`. This is distinct from a non-JSON
  *error* body, which `APIError.error_field` deliberately tolerates (raw
  text fallback for the router-level bare-text 404/405s — see Errors).

This keeps auth, error mapping, and JSON handling in one place and makes the
resource classes trivial to add as we map more of the API.

## Known limitations & deferred work

The endpoint request/response shapes, SSE events, error families, lifecycle, and
pagination questions that this section once tracked are all resolved — their
findings now live in the resource sections above and in
[`hermes-api-server.md`](hermes-api-server.md). What remains:

- **Chat aggregation assumes a single choice.** The server ignores OpenAI `n` and
  always returns one `choices[0]` (see Chat), so `ChatCompletion.from_chunks`
  reconstructs only `choices[0]` and the per-chunk readers read `choices.first`.
  The aggregator is deliberately **left un-generalized** against this unused
  surface; the raw per-choice data is still reachable via `ChatCompletionChunk#to_h`
  if a future deployment honors `n` — only then generalize.
- **An un-iterated stream holds its socket until GC.** Each stream's dedicated
  connection is closed when iteration ends (see Client construction and
  configuration → Transport / connection), but a stream the caller never
  iterates — or abandons mid-way through external `each.next` iteration,
  since fibers are not unwound — keeps its socket open until it is garbage
  collected. Harmless for the session (it no longer shares that connection);
  closing it deterministically would need a `Stream#close` or a block-scoped
  API. Deferred until a caller needs it.
- **The session model lock is not wrapped.** `POST /api/sessions/{id}/model`
  (desktop-picker plumbing; see `client.sessions`) has no method. Callers who
  need it can still reach it through `create`'s `**extra`
  (`require_model_lock`, `model_options`) or session chat's per-turn fields.
- **Session-chat turn control is partly unverified.** `runs.stop` on a
  session-chat stream's `run_id` should apply (source-derived) but is not
  probed or tested. Dropping the stream doesn't stop the turn. The stream can't
  be resumed; callers poll `runs.get` or read the transcript instead.
- Field mappings remain **best-effort pre-1.0**; `#to_h` / `#[]` and `**extra`
  are the escape hatches as the API surface firms up.
