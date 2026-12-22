# frozen_string_literal: true

require "uri"

require "hermes_agent/client/entities/session"
require "hermes_agent/client/entities/session_chat"
require "hermes_agent/client/entities/transcript_message"
require "hermes_agent/client/page"

module HermesAgent
  class Client
    module Resources
      ##
      # The sessions resource: the gateway's stored conversations
      # (`/api/sessions`). Every turn from every surface lands in one session;
      # this resource lists, creates, reads, updates and deletes them, reads
      # their transcripts, forks them, and runs chat turns on them.
      #
      # Note this resource lives under `/api/sessions`, **not** `/v1`. Only
      # {#chat} and {#stream_chat} make an LLM call.
      #
      # The session model lock (`POST /api/sessions/{id}/model`) is not
      # wrapped; `create`'s `model:` / `provider:` keywords set the same
      # unconfirmed lock.
      #
      class Sessions
        ##
        # Create the resource.
        #
        # @param transport [Transport] The transport used to issue requests.
        #
        # @private
        def initialize(transport)
          @transport = transport
        end

        ##
        # List sessions, most recently active first. Makes exactly one request
        # and returns one {Page}; use {Page#next_page} or
        # {Page#auto_paging_each} to go further.
        #
        # **Archived sessions are never listed** by any filter, **unless they are
        # also pinned**: every pinned session is appended to every page. Hidden
        # sessions are left out unless `include_hidden: true` is given
        # together with `title:`.
        #
        # **Pinned sessions are appended to every page**, after the page's
        # window, so a page can hold more than `limit` rows and repeats them;
        # the server's `has_more` is unreliable as a result. See {Page} for how
        # paging copes. The list has no total count.
        #
        # The filters are passed through as given: the client does not check
        # them.
        #
        # @param limit [Integer] The page size (default 50; the server clamps
        #     it to 200, and silently replaces an invalid value with 50).
        # @param offset [Integer] The number of rows to skip (default 0).
        # @param source [String, nil] Only sessions from this source (exact
        #     match, e.g. `"api_server"` or `"cli"`); an unknown source gives an
        #     empty list. Omitted when `nil`.
        # @param include_children [Boolean, nil] Whether to also list delegate
        #     (subagent) children and compression continuations. Forks are
        #     listed either way. Omitted when `nil` (the server default is
        #     `false`).
        # @param title [String, nil] Only the session with this exact (trimmed)
        #     title. Omitted when `nil`.
        # @param include_hidden [Boolean, nil] Whether to include hidden
        #     sessions. **Honored only together with `title:`**; ignored
        #     otherwise. Omitted when `nil`.
        # @return [Page<Entities::Session>] One page of sessions. Each row also
        #     carries {Entities::Session#last_active} and
        #     {Entities::Session#preview}.
        # @raise [APIError] If the server returns a non-2xx response.
        #
        def list(limit: 50, offset: 0, source: nil, include_children: nil, title: nil, include_hidden: nil)
          params = {
            limit: limit, offset: offset, source: source,
            include_children: include_children, title: title, include_hidden: include_hidden
          }.compact
          body = @transport.get("/api/sessions?#{::URI.encode_www_form(params)}")
          fetcher = ->(next_params) { list(**next_params) }
          Page.new(body, entity_class: Entities::Session, params: params, fetcher: fetcher)
        end

        ##
        # Create a session. Every keyword is optional; with none, the server
        # mints an id and creates an empty, untitled session.
        #
        # `source` is deliberately not a keyword: the server silently turns an
        # unknown value into `"api_server"`, and a non-API source (such as
        # `"cli"`) makes the server refuse every later API turn on the session.
        # It, `require_model_lock` and `model_options` stay reachable through
        # `extra`.
        #
        # **"Bot Chat" trap:** a create with `title: "Bot Chat"` and no `id:`
        # is diverted to the server's peer-DM "Bot Chat" path, which behaves
        # differently and fails with its own errors (such as `400
        # bot_chat_parameters_unsupported`).
        #
        # @param id [String, nil] The session id; the server mints one when
        #     omitted. Surrounding whitespace is stripped. At most 256
        #     characters, with no line breaks or NUL, and no `..`, `/`, `\`
        #     or leading drive letter (such as `C:`). Other characters (`?`,
        #     `#`, spaces, ...) are allowed; the client escapes ids in paths.
        #     **A deleted session's id is retired for good** and cannot be
        #     reused. Omitted when `nil`.
        # @param title [String, nil] The title, which must not be in use by a
        #     live session. Omitted when `nil`.
        # @param system_prompt [String, nil] A system prompt stored for later
        #     turns (never read back; see
        #     {Entities::Session#has_system_prompt?}). Omitted when `nil`.
        # @param model [String, nil] A model for the session (`provider::model`
        #     is split). The server stores it, with `provider:`, as an
        #     **unconfirmed model lock** that only session chat reads; chat,
        #     Responses and runs turns ignore it. Omitted when `nil`.
        # @param provider [String, nil] A provider for the session's model lock
        #     (see `model:`). Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        # @return [Entities::Session] The created session.
        # @raise [ConflictError] If the id is in use (`409 session_exists`) or
        #     belonged to a deleted session (`409 session_deleted`).
        # @raise [BadRequestError] On invalid input (`400`): a bad id
        #     (`invalid_session_id`), a title already in use (`invalid_title`;
        #     nothing is created), or a non-string system prompt
        #     (`invalid_system_prompt`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(id: nil, title: nil, system_prompt: nil, model: nil, provider: nil, **extra)
          body = {id: id, title: title, system_prompt: system_prompt, model: model, provider: provider}.compact
          body.merge!(extra)
          Entities::Session.new(@transport.post("/api/sessions", body).body["session"])
        end

        ##
        # Retrieve a session by id. Hidden sessions and delegate children are
        # returned too.
        #
        # @param id [String] The session id.
        # @return [Entities::Session] The session.
        # @raise [NotFoundError] If no such session exists (including a
        #     deleted one).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def get(id)
          Entities::Session.new(@transport.get(session_path(id))["session"])
        end

        ##
        # Update a session's metadata, or end it. Only the given fields
        # change; with none, this is a no-op that returns the session.
        #
        # The server writes the fields **one at a time, not atomically**: a
        # title conflict fails before anything is written, but a later failure
        # can leave earlier fields applied.
        #
        # @param id [String] The session id.
        # @param title [String, nil] A new title, which must not be in use by
        #     another live session. **`""` clears the title.** Omitted when
        #     `nil`.
        # @param pinned [Boolean, nil] Whether to pin the session.
        #     **`pinned: true` also clears `hidden`.** Omitted when `nil`.
        # @param archived [Boolean, nil] Whether to archive the session;
        #     archived sessions vanish from every {#list} (unless also pinned),
        #     and `false` restores
        #     one. Omitted when `nil`.
        # @param hidden [Boolean, nil] Whether to hide the session from the
        #     default {#list}. Omitted when `nil`.
        # @param unread [Boolean, nil] Whether to mark the session unread.
        #     **Write-only**: the server accepts it but never returns it.
        #     Omitted when `nil`.
        # @param end_reason [String, nil] A non-empty string **ends** the
        #     session, setting {Entities::Session#ended_at}. The first value
        #     wins: a later one does not change it, `""` does not clear it, and
        #     nothing un-ends a session. Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        #     The server currently rejects any field it does not know with
        #     `400 unsupported_session_field`.
        # @return [Entities::Session] The updated session.
        # @raise [NotFoundError] If no such session exists (checked before the
        #     body).
        # @raise [BadRequestError] On invalid input (`400`): a title already in
        #     use (`invalid_title`), a non-boolean flag
        #     (`invalid_session_field`), or an unknown field
        #     (`unsupported_session_field`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def update(id, title: nil, pinned: nil, archived: nil, hidden: nil, unread: nil, end_reason: nil, **extra)
          body = {
            title: title, pinned: pinned, archived: archived,
            hidden: hidden, unread: unread, end_reason: end_reason
          }.compact
          body.merge!(extra)
          Entities::Session.new(@transport.patch(session_path(id), body)["session"])
        end

        ##
        # Delete a session for good: its transcript, its compression lineage
        # and its delegate children go with it. Fork children survive, with
        # their {Entities::Session#parent_session_id} cleared. **The id is
        # retired**: {#create} can never reuse it.
        #
        # **Not idempotent:** deleting an already-deleted session raises
        # {NotFoundError}. Since a failed connection is retried automatically,
        # a delete that succeeded but lost its response can also come back as
        # {NotFoundError} from the retry.
        #
        # @param id [String] The session id.
        # @return [Boolean] `true` (mapped from the server's `deleted: true`).
        # @raise [NotFoundError] If no such session exists (including one
        #     already deleted).
        # @raise [ConflictError] If the session has a turn in progress (`409
        #     session_active_turn`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def delete(id)
          @transport.delete(session_path(id))["deleted"] == true
        end

        ##
        # Read one page of a session's transcript (`GET
        # /api/sessions/{id}/messages`). Makes exactly one request and returns
        # one {Page}; use {Page#next_page} or {Page#auto_paging_each} to go
        # further. Most transcripts fit the default 500-row page.
        #
        # **Rows in a page are always chronological** (oldest first). `order`
        # only picks which end of the transcript `offset` counts from:
        # `:oldest` pages forward from the start, `:latest` reads the "last N
        # messages" (and {Page#next_page} from it moves to older ones). A full
        # walk with {Page#auto_paging_each} must start from an `:oldest` page;
        # on a `:latest` page it raises `ArgumentError`.
        #
        # **Cursors** (Hermes v1.0 or later): a `:latest` page carries a
        # {Page#next_cursor} while older rows remain. {Page#next_page} follows
        # it on its own, so new messages don't shift the pages. To resume in
        # another process, pass it as `before_cursor:`.
        #
        # **Tool previews** (Hermes v1.0 or later): `tool_preview_chars:`
        # shortens long tool output. Check
        # {Entities::TranscriptMessage#content_truncated?} on each row, and
        # fetch the full text with {#transcript_message}.
        #
        # Rows are {Entities::TranscriptMessage}s. Their ids are not contiguous,
        # roles include `"session_meta"` (with `nil` content) and may grow, and
        # {Entities::TranscriptMessage#display_kind} is unreliable for finding
        # user turns. A fork holds its own copy of its parent's transcript;
        # the transcript of a compressed conversation spans its ancestors, so
        # rows can carry another session's id.
        #
        # The client always sends `limit`, `offset` and `order`, so the
        # server's own defaults (whose order flips with whether `limit` is
        # sent) never apply.
        #
        # @param id [String] The session id.
        # @param limit [Integer] The page size (default 500, the server's
        #     maximum; larger values are clamped to 500). A negative or
        #     non-integer value raises `400 invalid_pagination`.
        # @param offset [Integer] The number of rows to skip, counted from the
        #     end `order` picks (default 0).
        # @param order [Symbol, String, nil] `:oldest` or `:latest`. When `nil`
        #     (the default), it is `:oldest`, or `:latest` if `before_cursor`
        #     is given. Not checked by the client: another value raises the
        #     server's `400 invalid_pagination`.
        # @param include_compacted [Boolean, nil] Whether to include rows
        #     compacted away by context compression. Omitted when `nil`.
        # @param tool_preview_chars [Integer, nil] Shorten the text of `"tool"`
        #     rows longer than this (1 to 65536). It is not a cap on the length
        #     of the whole content, and some tools' results are never
        #     shortened. Omitted when `nil`. Hermes v0.23 ignores it.
        # @param before_cursor [String, nil] The {Page#next_cursor} of a page
        #     of this transcript, to read the next older page. Give the same
        #     `include_compacted` as for that page, and neither `order:
        #     :oldest` nor a non-zero `offset`. Omitted when `nil`. **Hermes
        #     v0.23 ignores it** and returns the newest page.
        # @return [Page<Entities::TranscriptMessage>] One page of the
        #     transcript, with {Page#order} and {Page#returned}.
        # @raise [NotFoundError] If no such session exists (`404
        #     session_not_found`).
        # @raise [BadRequestError] On an invalid `limit`, `offset`, `order`,
        #     `tool_preview_chars` or `before_cursor`, or a cursor used with
        #     parameters it doesn't allow (`400 invalid_pagination`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def transcript(id, limit: 500, offset: 0, order: nil, include_compacted: nil, tool_preview_chars: nil,
                       before_cursor: nil)
          order ||= before_cursor ? :latest : :oldest
          params = {
            limit: limit, offset: offset, order: order, include_compacted: include_compacted,
            tool_preview_chars: tool_preview_chars, before_cursor: before_cursor
          }.compact
          body = @transport.get("#{session_path(id)}/messages?#{::URI.encode_www_form(params)}")
          fetcher = ->(next_params) { transcript(id, **next_params) }
          Page.new(body, entity_class: Entities::TranscriptMessage, params: params, fetcher: fetcher)
        end

        ##
        # Read one message of a session's transcript in full (`GET
        # /api/sessions/{id}/messages/{message_id}`), for example to expand a
        # row that {#transcript} shortened. **Requires Hermes v1.0 or later.**
        #
        # Rows compacted away by context compression are found too.
        #
        # @param id [String] The session id.
        # @param message_id [Integer, String] The message's
        #     {Entities::TranscriptMessage#id}.
        # @return [Entities::TranscriptMessage] The message, never shortened.
        # @raise [NotFoundError] If the session has no such message (`404
        #     message_not_found`), or there is no such session (`404
        #     session_not_found`). A user row that context compression merged
        #     from several turns can also raise this, even though {#transcript}
        #     lists it. Hermes v0.23 lacks the endpoint, so there every call
        #     raises this, with a `nil` {APIError#code}.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def transcript_message(id, message_id)
          path = "#{session_path(id)}/messages/#{::URI.encode_uri_component(message_id.to_s)}"
          Entities::TranscriptMessage.new(@transport.get(path)["data"])
        end

        ##
        # Fork a session (`POST /api/sessions/{id}/fork`): start a new child
        # session from a copy of its transcript. The child records the source
        # as its {Entities::Session#parent_session_id} and takes its model and
        # system prompt; its transcript gets new message ids, its message and
        # tool-call counts are copied, and its token and cost counters start
        # at zero. **The source session ends**, with `end_reason:
        # "branched"`. An ended session can be forked again, so a session can
        # have several children; the server offers no way to list them.
        #
        # **A title conflict leaves a half-made fork:** the title is applied
        # last, so {BadRequestError} (`400 invalid_title`) comes back after
        # the untitled child already exists, with the transcript, and the
        # source has ended. The error does not name the child.
        #
        # **A deleted session's id is retired for good:** forking onto one
        # with `new_id:` fails with a bare `500` ({ServerError}, not retried);
        # no child is made and the source is not ended.
        #
        # This is a POST without an idempotency key, so it is retried only on
        # `429` / `503` responses, never after a lost connection.
        #
        # @param id [String] The source session's id.
        # @param new_id [String, nil] The child's id (sent as wire `id`); the
        #     server mints one when omitted. Omitted when `nil`.
        # @param title [String, nil] The child's title, which must not be in
        #     use by a live session. Defaults on the server to
        #     `"<source title> #N"` (or `"fork #N"` for an untitled source).
        #     Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        # @return [Entities::Session] The child session.
        # @raise [NotFoundError] If no such source session exists.
        # @raise [ConflictError] If `new_id` is in use (`409 session_exists`).
        # @raise [BadRequestError] On invalid input (`400`): a bad id
        #     (`invalid_session_id`) or a title already in use
        #     (`invalid_title`, after the child is made; see above).
        # @raise [ServerError] If `new_id` belonged to a deleted session.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def fork(id, new_id: nil, title: nil, **extra)
          body = {id: new_id, title: title}.compact
          body.merge!(extra)
          Entities::Session.new(@transport.post("#{session_path(id)}/fork", body).body["session"])
        end

        ##
        # Run one agent turn on an existing session (`POST
        # /api/sessions/{id}/chat`), and wait for the result. **This makes an
        # LLM call.** The session is never created on demand: an unknown id
        # raises {NotFoundError}. The turn's context is loaded from the
        # session's transcript, and the turn is appended to it.
        #
        # **{Entities::SessionChatCompletion#status} is the only failure
        # signal.** A failed, partial or cancelled turn still comes back as a
        # success, with no error field, so nothing raises: check
        # {Entities::SessionChatCompletion#completed?}. The result's
        # {Entities::SessionChatCompletion#session_id} can differ from `id`
        # when the server compressed the conversation mid-turn; send later
        # turns to the returned id.
        #
        # **No approval hook.** This route exposes no run id, so a command the
        # server gates for approval cannot be answered. Hermes v1.0 settles it
        # at once from its `approvals.unattended_mode` setting (`deny` by
        # default), and the turn goes on; on v0.23 the turn can wait out the
        # approval timeout, and the command is then denied. Use {#stream_chat}
        # to answer approvals.
        #
        # **Not idempotent.** The server ignores `Idempotency-Key`, so a repeat
        # call runs a second turn. This is a POST without an idempotency key,
        # so it is retried only on `429` / `503` responses, never after a lost
        # connection.
        #
        # **Don't mix with a Responses conversation.** Context comes from the
        # session's transcript, but a Responses turn chained onto the same
        # session ({Resources::Responses#create} with `previous_response_id:`
        # or `conversation:`, or a {Conversation}) reads the response store
        # instead. Both write to the session, yet each sees a different
        # history, so drive one session through one surface.
        #
        # @param id [String] The session id.
        # @param message [String, Array<Hash>] The user message: a string, or
        #     an array of chat-completions content parts (for inline images).
        #     Audio parts are always refused, whatever the model
        #     (`400 unsupported_content_type`).
        # @param instructions [String, nil] A system message for **this turn
        #     only** (sent as wire `system_message`); it is not stored, and the
        #     session's own system prompt (from {#create}) still applies.
        #     Omitted when `nil`.
        # @param author [Hash, nil] Who sent the turn, labelling it for the
        #     agent's memory attribution; passed through as-is. Omitted when
        #     `nil`.
        # @param model [String, nil] A model for this turn. A confirmed session
        #     model lock wins over it. Omitted when `nil`.
        # @param provider [String, nil] A provider for this turn. A confirmed
        #     session model lock wins over it. Omitted when `nil`.
        # @param model_options [Hash, nil] Per-turn model options, passed
        #     through verbatim (see {Resources::Chat#create}). Omitted when
        #     `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is
        #     (for example `require_model_lock`).
        # @return [Entities::SessionChatCompletion] The turn's result.
        # @raise [NotFoundError] If no such session exists (`404
        #     session_not_found`).
        # @raise [ConflictError] If the session has a non-API source, such as
        #     `"cli"` or `"telegram"` (`409 permission_denied`; no model call is
        #     made), or on another refusal by the session authority (`409`).
        # @raise [ServerError] If the gateway is draining or its storage is
        #     unavailable (`503`), after retries.
        # @raise [BadRequestError] On invalid input (`400`): a missing or
        #     empty message (`missing_message`), a non-string `instructions`
        #     (`invalid_system_message`), or a non-Hash `author`
        #     (`invalid_author`).
        # @raise [RateLimitError] If the gateway is at its concurrency cap
        #     (`429`), after retries.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def chat(id, message:, instructions: nil, author: nil, model: nil, provider: nil, model_options: nil,
                 **extra)
          body = chat_body(message: message, instructions: instructions, author: author,
                           model: model, provider: provider, model_options: model_options, extra: extra)
          Entities::SessionChatCompletion.new(@transport.post("#{session_path(id)}/chat", body).body)
        end

        ##
        # Run one agent turn on an existing session, streaming it (`POST
        # /api/sessions/{id}/chat/stream`). **This makes an LLM call.** The
        # session is never created on demand: an unknown id raises
        # {NotFoundError} before the stream opens. The turn's context is
        # loaded from the session's transcript, and the turn is appended to
        # it.
        #
        # Every event is an {Entities::SessionChatEvent}; read its
        # {Entities::SessionChatEvent#event} name. A typical turn sends
        # `run.started`, `message.started`, `assistant.delta` (text deltas),
        # `tool.started` / `tool.completed` / `tool.failed`,
        # `approval.request`, `assistant.completed` (the final text), then
        # `run.completed`, `run.failed` or `run.cancelled` (or an `error`
        # in their place), and always a closing `done`. Others can appear;
        # see {Entities::SessionChatEvent} for the full list.
        #
        # With a block, each event is yielded as it arrives and the turn's
        # {Entities::SessionChatCompletion} is returned once the stream
        # closes. Without a block, a {Stream} is returned for the caller to
        # iterate; its {Stream#result} is that completion. The completion is
        # rebuilt from the events in the sync {#chat} shape, plus
        # {Entities::SessionChatCompletion#run_id} (see
        # {Entities::SessionChatCompletion.from_events}). It is `nil` when the
        # stream was cut short before the turn ended.
        #
        # **{Entities::SessionChatCompletion#status} is the failure signal.**
        # A failed or cancelled turn ends the stream normally, so nothing
        # raises: check {Entities::SessionChatCompletion#completed?}. A turn
        # that raised sends an `error` event instead of the `run.*` event; it
        # is yielded, and the completion is `"failed"` with
        # {Entities::SessionChatCompletion#error} set. The stream never
        # reports `"incomplete"`: the server folds a partial turn into
        # `"failed"`. The completion's
        # {Entities::SessionChatCompletion#session_id} can differ from `id`
        # when the server compressed the conversation mid-turn; send later
        # turns to the returned id.
        #
        # **Approvals, stop and polling go through {Client#runs}**, with the
        # event's {Entities::SessionChatEvent#run_id}; there are no
        # session-side controls:
        #
        # - Answer an `approval.request` from inside the block, on the same
        #   client (each stream has its own connection):
        #   `client.runs.respond_approval(event.run_id, event.prompt,
        #   choice: "deny")`. A denied command shows as `tool.failed`, and the
        #   turn goes on.
        # - Stop the turn with `client.runs.stop(event.run_id)`. **Leaving the
        #   stream early doesn't stop it:** if you `break` out of the block, or
        #   the connection drops, the turn runs on to its end and its reply is
        #   in the {#transcript}.
        # - **The stream is not resumable**: {Resources::Runs#stream_events}
        #   on its run id raises {NotFoundError}. After a dropped connection,
        #   poll `client.runs.get(run_id)` or read {#transcript}.
        # - Clarify prompts never reach this stream; one would show only in
        #   the run's {Entities::Run#pending_controls}.
        #
        # **Not idempotent.** The server ignores `Idempotency-Key`, so a repeat
        # call runs a second turn. This is a POST without an idempotency key,
        # so it is retried only on `429` / `503` responses, never after a lost
        # connection.
        #
        # **Don't mix with a Responses conversation.** Context comes from the
        # session's transcript, but a Responses turn chained onto the same
        # session ({Resources::Responses#create} with `previous_response_id:`
        # or `conversation:`, or a {Conversation}) reads the response store
        # instead. Both write to the session, yet each sees a different
        # history, so drive one session through one surface.
        #
        # @param id [String] The session id.
        # @param message [String, Array<Hash>] The user message (see {#chat}).
        # @param instructions [String, nil] A system message for **this turn
        #     only** (see {#chat}). Omitted when `nil`.
        # @param author [Hash, nil] Who sent the turn (see {#chat}). Omitted
        #     when `nil`.
        # @param model [String, nil] A model for this turn (see {#chat}).
        #     Omitted when `nil`.
        # @param provider [String, nil] A provider for this turn (see
        #     {#chat}). Omitted when `nil`.
        # @param model_options [Hash, nil] Per-turn model options (see
        #     {#chat}). Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is
        #     (for example `require_model_lock`).
        # @yieldparam event [Entities::SessionChatEvent] Each streamed event.
        # @return [Entities::SessionChatCompletion, nil, Stream] The turn's
        #     result (or `nil` if the stream was cut short) when a block is
        #     given, otherwise the {Stream}.
        # @raise [NotFoundError] If no such session exists (`404
        #     session_not_found`), before the stream opens.
        # @raise [ConflictError] If the session has a non-API source, such as
        #     `"cli"` or `"telegram"`. The server answers `200` and refuses
        #     in-band, with an `error` event, so this is raised while the
        #     stream is consumed, after the opening events have been yielded.
        #     Its {APIError#status} is `200` and its {APIError#code} is
        #     `permission_denied`. No model call is made.
        # @raise [ServerError] If the gateway is draining or its storage is
        #     unavailable (`503`), after retries.
        # @raise [BadRequestError] On invalid input (`400`; see {#chat}).
        # @raise [RateLimitError] If the gateway is at its concurrency cap
        #     (`429`), after retries.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stream_chat(id, message:, instructions: nil, author: nil, model: nil, provider: nil,
                        model_options: nil, **extra, &block)
          body = chat_body(message: message, instructions: instructions, author: author,
                           model: model, provider: provider, model_options: model_options, extra: extra)
          result = @transport.stream_post("#{session_path(id)}/chat/stream", body)
          stream = Stream.new(result.body, event_class: EventBuilder.new(result.headers), name_key: "event") do |events|
            Entities::SessionChatCompletion.from_events(events)
          end
          return stream unless block

          stream.each(&block)
          stream.result
        end

        ##
        # Builds the session-chat stream's {Entities::SessionChatEvent}s.
        # {Stream} calls `new` with each frame's parsed data, so this stands
        # in for the event class and checks each event first.
        #
        # A session with a non-API source gets no `409` on the stream route:
        # the server answers `200` and refuses in-band, with an `error` event
        # whose `message` is `"permission_denied"`. The builder raises
        # {ConflictError} for that event, so the refusal raises the same
        # class as on {Sessions#chat}.
        #
        # @private
        class EventBuilder
          ##
          # The `message` of the server's in-band refusal event.
          #
          PERMISSION_DENIED = "permission_denied"

          ##
          # @param headers [Hash{String=>String}] The stream's response
          #     headers, carried onto a raised {ConflictError}.
          #
          def initialize(headers)
            @headers = headers
          end

          ##
          # Build the event for a frame's data.
          #
          # @param data [Hash] The parsed payload, with its event name merged
          #     in.
          # @return [Entities::SessionChatEvent]
          # @raise [ConflictError] If the event is the in-band refusal.
          #
          def new(data)
            event = Entities::SessionChatEvent.new(data)
            raise_on_refusal(event)
            event
          end

          private

          ##
          # Raise {ConflictError} if the event is an `error` whose message is
          # `"permission_denied"`. Its `code` is filled from the message, its
          # `status` is the stream's real `200`, and its `body` is the event as
          # JSON. Any other `error` event is left to be yielded.
          #
          # @param event [Entities::SessionChatEvent] The parsed event.
          # @return [void]
          #
          def raise_on_refusal(event)
            return unless event.error == PERMISSION_DENIED

            raise ConflictError.new(PERMISSION_DENIED, status: 200, body: ::JSON.generate(event.to_h),
                                                       headers: @headers,
                                                       error: {"message" => PERMISSION_DENIED,
                                                               "code" => PERMISSION_DENIED})
          end
        end

        private

        # The request body shared by {#chat} and {#stream_chat}.
        def chat_body(message:, instructions:, author:, model:, provider:, model_options:, extra:)
          body = {
            message: message, system_message: instructions, author: author,
            model: model, provider: provider, model_options: model_options
          }.compact
          body.merge(extra)
        end

        # The path of one session. Session ids are caller-chosen and may hold
        # characters such as `?`, `#`, `%` or spaces, so the id is
        # percent-encoded as a single path segment.
        def session_path(id)
          "/api/sessions/#{::URI.encode_uri_component(id.to_s)}"
        end
      end
    end
  end
end
