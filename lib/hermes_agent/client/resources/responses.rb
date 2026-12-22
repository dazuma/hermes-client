# frozen_string_literal: true

require "hermes_agent/client/entities/response"
require "hermes_agent/client/entities/stream_status"
require "hermes_agent/client/conversation"
require "hermes_agent/client/util"

module HermesAgent
  class Client
    module Resources
      ##
      # The responses resource: the Responses API (`/v1/responses`). Unlike
      # chat completions, the server persists conversation state, so turns can
      # be chained (via `previous_response_id` or a named `conversation`) and a
      # response can be retrieved or deleted by id afterward. On a server
      # configured with an API key, these calls require a bearer token (see
      # {Client} / {Configuration}).
      #
      # Server-side storage is capped (LRU eviction), so callers should not
      # assume an older response remains retrievable.
      #
      class Responses
        ##
        # The SSE `event:` name of the server's status notices, which are routed
        # to {Entities::StreamStatus} rather than {Entities::ResponseStreamEvent}.
        #
        STATUS_EVENT = "hermes.status"

        ##
        # Routes each stream frame by its SSE `event:` name.
        #
        # @private
        EVENT_CLASS = lambda do |name|
          name == STATUS_EVENT ? Entities::StreamStatus : Entities::ResponseStreamEvent
        end
        private_constant :EVENT_CLASS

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
        # Create a response.
        #
        # **Don't mix with session chat.** A chained turn reads its context
        # from the response store, not from the session's transcript that
        # {Resources::Sessions#chat} reads, so driving one session through both
        # gives each a different history.
        #
        # **No approval hook.** A command the server gates for approval can't
        # be answered here or on {#stream_create}. Hermes v1.0 settles it at
        # once from its `approvals.unattended_mode` setting (`deny` by
        # default), and the turn goes on; on v0.23 the turn can wait out the
        # approval timeout.
        #
        # @param input [String, Array<Hash>] The input: a plain string, or an
        #     array of input items (which may include `input_image` parts for
        #     inline images). On Hermes v1.0 or later, a user message may also
        #     include `input_audio` parts, if the model that runs the turn
        #     takes audio natively; otherwise they raise {BadRequestError}
        #     (`unsupported_content_type`). The clip isn't kept, so a chained
        #     turn doesn't hear it.
        # @param previous_response_id [String, nil] The id of a prior response
        #     to chain this turn onto. Omitted from the request when `nil`.
        # @param conversation [String, nil] A stable conversation name to chain
        #     this turn onto. Omitted from the request when `nil`.
        # @param model [String, nil] Selects a configured `model_routes` alias for
        #     this turn. A bare model name is honored only when the server enables
        #     `direct_model_requests`; otherwise it is ignored and the server's
        #     configured model is used. Omitted from the request when `nil`.
        # @param provider [String, nil] Selects a configured provider for this
        #     turn. Omitted from the request when `nil`.
        # @param model_options [Hash, nil] Per-turn model options, passed through
        #     verbatim. Documented keys: `reasoning`, `reasoning_effort`,
        #     `service_tier`, and `fast`. The server ignores an unknown
        #     effort. The `"persistent"` effort needs Hermes v1.0 and a model
        #     that offers it. Omitted from the request when `nil`.
        # @param session_key [String, nil] A session key, sent as the
        #     `X-Hermes-Session-Key` request header. It selects (or binds) the
        #     conversation's session and scopes the agent's long-term memory.
        #     Omitted from the request when `nil`.
        # @param idempotency_key [String, nil] An idempotency key, sent as the
        #     `Idempotency-Key` request header. Keys are durable on the server
        #     (they survive a restart, and no expiry is documented). A repeat
        #     call with the same key and payload **replays** the **identical**
        #     stored response (same `id`) with no new model call. The replay
        #     carries no replay signal, so the client cannot tell it from a
        #     fresh result. Streaming and non-streaming calls share one record,
        #     so a key first used here replays on {#stream_create} and vice
        #     versa. A key stays spent even after its response is deleted.
        #     Reusing a key with a different payload raises {ConflictError}.
        #     Reuse a key only to retry the same request. Passing a key also
        #     makes the call retryable after a dropped connection or timeout
        #     (see {Configuration#max_retries}). If the first attempt is still
        #     running, the repeat call joins it and waits for its result.
        # @param extra [Hash] Additional request-body fields merged into the
        #     body as-is.
        # @return [Entities::Response] The response. Its
        #     {Entities::SessionHeaders#session_id} carries the server-generated
        #     session id from the response headers, and
        #     {Entities::SessionHeaders#session_key} the echoed session key.
        # @raise [ConflictError] With {APIError#code} `admission_conflict` if
        #     `idempotency_key` was already used with a different payload, or
        #     `unknown_execution` if the server lost track of how the first
        #     attempt ended, such as after a gateway restart (it won't re-run a
        #     request that may already have executed).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(input:, previous_response_id: nil, conversation: nil,
                   model: nil, provider: nil, model_options: nil, session_key: nil, idempotency_key: nil, **extra)
          body = build_body(input: input, previous_response_id: previous_response_id, conversation: conversation,
                            model: model, provider: provider, model_options: model_options, extra: extra)
          headers = Util.request_headers(session_key: session_key, idempotency_key: idempotency_key)
          result = @transport.post("/v1/responses", body, headers: headers)
          Entities::Response.new(result.body, **Util.session_headers(result.headers))
        end

        ##
        # Create a response, streaming the turn's events.
        #
        # With a block, each event is yielded as it arrives and the assembled
        # {Entities::Response} is returned once the stream closes. Without a
        # block, a {Stream} is returned for the caller to iterate; its
        # {Stream#result} is the assembled response. The final response is
        # taken from the terminal `response.completed` event (see
        # {Entities::Response.from_events}).
        #
        # Events are {Entities::ResponseStreamEvent}s, except that a named
        # `hermes.status` frame (a server lifecycle or warning notice, such as
        # a provider wait or context compaction) is surfaced as an
        # {Entities::StreamStatus}. Status notices are not part of the
        # assembled response.
        #
        # **Leaving the stream early doesn't stop the turn**, unlike
        # {Resources::Chat#stream_create}. If you `break` out of the block, or
        # the connection drops, the turn runs on and its tools still execute.
        #
        # - **With an `idempotency_key`**, get the answer by repeating the same
        #   call with the **same** key: it joins the turn, or replays it if it
        #   has finished, under the same response id. A new key would run the
        #   turn, and its tools, again. Take the text from the returned
        #   {Entities::Response}, since the repeated stream may have no text
        #   deltas.
        # - **Without a key**, the stored response stays `"incomplete"`, without
        #   the rest of the answer. Read the stream to its end if you need the
        #   answer or mean to chain another turn onto it.
        #
        # **No approval hook** here either: see {#create}.
        #
        # @param input [String, Array<Hash>] The input (see {#create}).
        # @param previous_response_id [String, nil] The id of a prior response
        #     to chain onto. Omitted from the request when `nil`.
        # @param conversation [String, nil] A stable conversation name to chain
        #     onto. Omitted from the request when `nil`.
        # @param model [String, nil] A model to use for this turn (see
        #     {#create}). Omitted from the request when `nil`.
        # @param provider [String, nil] A provider to use for this turn (see
        #     {#create}). Omitted from the request when `nil`.
        # @param model_options [Hash, nil] Per-turn model options (see
        #     {#create}). Omitted from the request when `nil`.
        # @param session_key [String, nil] A session key, sent as the
        #     `X-Hermes-Session-Key` request header (see {#create}). Omitted
        #     from the request when `nil`.
        # @param idempotency_key [String, nil] An idempotency key, sent as the
        #     `Idempotency-Key` request header. Streaming and non-streaming
        #     calls share one record: a repeat call with the same key and
        #     payload replays the identical stored response (same `id`) with no
        #     new model call, whichever method first used the key (see
        #     {#create} for the full replay semantics). The server checks the
        #     key before the stream opens, so a conflict raises before any
        #     event. Passing a key also makes the call retryable after a
        #     dropped connection or timeout, until the stream opens (see
        #     {Configuration#max_retries}).
        # @param extra [Hash] Additional request-body fields merged into the
        #     body as-is.
        # @yieldparam event [Entities::ResponseStreamEvent, Entities::StreamStatus]
        #     Each streamed event: a Responses event, or a `hermes.status` notice.
        # @return [Entities::Response, Stream] The assembled response when a
        #     block is given, otherwise the {Stream}.
        # @raise [ConflictError] With {APIError#code} `admission_conflict` if
        #     `idempotency_key` was already used with a different payload, or
        #     `unknown_execution` if the server lost track of how the first
        #     attempt ended (see {#create}).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stream_create(input:, previous_response_id: nil, conversation: nil,
                          model: nil, provider: nil, model_options: nil, session_key: nil,
                          idempotency_key: nil, **extra, &)
          stream_response(on_result: nil, input: input, previous_response_id: previous_response_id,
                          conversation: conversation, model: model, provider: provider,
                          model_options: model_options, session_key: session_key,
                          idempotency_key: idempotency_key, **extra, &)
        end

        ##
        # Create a streamed response, with an optional hook invoked with the
        # assembled {Entities::Response} once the stream is consumed. This is
        # the shared implementation behind {#stream_create}; the `on_result`
        # hook is folded into the stream's aggregator (so it fires exactly when
        # the final response is built, for both the block and enumerator forms)
        # rather than exposed as a settable hook on the returned {Stream}, where
        # a caller could clobber it. It exists for {Conversation} to capture the
        # new response id for chaining; it is not part of the public API.
        #
        # @private
        # @param on_result [#call, nil] Called with the assembled
        #     {Entities::Response} when the stream's result is built. May be nil.
        # @param input [String, Array<Hash>] The input (see {#create}).
        # @param previous_response_id [String, nil] The prior response id to
        #     chain onto. Omitted from the request when nil.
        # @param conversation [String, nil] A conversation name to chain onto.
        #     Omitted from the request when nil.
        # @param model [String, nil] The model (see {#create}). Omitted when nil.
        # @param provider [String, nil] The provider (see {#create}). Omitted
        #     when nil.
        # @param model_options [Hash, nil] The model options (see {#create}).
        #     Omitted when nil.
        # @param session_key [String, nil] Sent as the `X-Hermes-Session-Key`
        #     request header (see {#create}). Omitted when nil.
        # @param idempotency_key [String, nil] Sent as the `Idempotency-Key`
        #     request header (see {#stream_create}). Omitted when nil.
        # @param extra [Hash] Additional request-body fields.
        # @yieldparam event [Entities::ResponseStreamEvent, Entities::StreamStatus]
        #     Each streamed event: a Responses event, or a `hermes.status` notice.
        # @return [Entities::Response, Stream] The assembled response when a
        #     block is given, otherwise the {Stream}.
        #
        def stream_response(on_result:, input:, previous_response_id: nil, conversation: nil,
                            model: nil, provider: nil, model_options: nil, session_key: nil,
                            idempotency_key: nil, **extra, &block)
          body = build_body(input: input, previous_response_id: previous_response_id, conversation: conversation,
                            model: model, provider: provider, model_options: model_options, extra: extra)
          body[:stream] = true
          result = @transport.stream_post("/v1/responses", body,
                                          headers: Util.request_headers(session_key: session_key,
                                                                        idempotency_key: idempotency_key))
          session = Util.session_headers(result.headers)
          stream = Stream.new(result.body, event_class: EVENT_CLASS) do |events|
            response = Entities::Response.from_events(events, **session)
            on_result&.call(response)
            response
          end
          return stream unless block

          stream.each(&block)
          stream.result
        end

        ##
        # Begin a multi-turn conversation that automatically chains its turns.
        #
        # Returns a {Conversation} — a stateful helper wrapping this resource —
        # whose `create` / `stream_create` take only the per-turn `input:` (plus
        # `extra`) and handle chaining for you. With no arguments it tracks the
        # `previous_response_id` of each turn client-side and threads it into the
        # next; pass `name:` instead to chain via a server-side named
        # conversation; pass `previous_response_id:` to resume a client-side
        # thread from a known id. `name:` and `previous_response_id:` are
        # mutually exclusive (they select different chaining mechanisms).
        #
        # **Don't mix with session chat.** A conversation reads its context
        # from the response store, not from the session's transcript that
        # {Resources::Sessions#chat} reads, so driving one session through both
        # gives each a different history.
        #
        # @param name [String, nil] A stable conversation name for server-side
        #     chaining. Mutually exclusive with `previous_response_id`.
        # @param previous_response_id [String, nil] A prior response id to seed
        #     client-side chaining from. Mutually exclusive with `name`.
        # @return [Conversation]
        #
        def conversation(name: nil, previous_response_id: nil)
          Conversation.new(self, name: name, previous_response_id: previous_response_id)
        end

        ##
        # Retrieve a previously created response by id.
        #
        # @param id [String] The response id (`"resp_…"`).
        # @return [Entities::Response] The response.
        # @raise [NotFoundError] If no such response exists (or it was evicted).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def get(id)
          Entities::Response.new(@transport.get("/v1/responses/#{id}"))
        end

        ##
        # Delete a response by id.
        #
        # @param id [String] The response id (`"resp_…"`).
        # @return [Entities::ResponseDeletion] The deletion result.
        # @raise [APIError] If the server returns a non-2xx response.
        #
        def delete(id)
          Entities::ResponseDeletion.new(@transport.delete("/v1/responses/#{id}"))
        end

        private

        ##
        # Build the request body, including each optional field only when it
        # is non-nil. `extra` is merged in as-is.
        #
        # @param input [String, Array<Hash>] The input.
        # @param previous_response_id [String, nil] The prior response id.
        # @param conversation [String, nil] The conversation name.
        # @param model [String, nil] The model.
        # @param provider [String, nil] The provider.
        # @param model_options [Hash, nil] The model options.
        # @param extra [Hash] Additional body fields.
        # @return [Hash] The request body.
        #
        def build_body(input:, previous_response_id:, conversation:, model:, provider:, model_options:, extra:)
          {
            input: input,
            previous_response_id: previous_response_id,
            conversation: conversation,
            model: model,
            provider: provider,
            model_options: model_options,
          }.compact.merge(extra)
        end
      end
    end
  end
end
