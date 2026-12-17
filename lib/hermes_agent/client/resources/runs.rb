# frozen_string_literal: true

require "hermes_agent/client/entities/run"
require "hermes_agent/client/util"

module HermesAgent
  class Client
    module Resources
      ##
      # The runs resource: the Runs API (`/v1/runs`) for long-running agent
      # runs. Unlike chat completions and the Responses API, a run is
      # **server-side asynchronous**: {#create} returns immediately (HTTP `202`)
      # with a minimal {Entities::Run} carrying only its `run_id` and `status`,
      # and progress is tracked by polling {#get} or by subscribing to its
      # event stream with {#stream_events}. On a server configured with an API
      # key, these calls require a bearer token (see {Client} / {Configuration}).
      #
      # Run records are retained only briefly after they reach a terminal
      # status, then evicted, so callers should not assume an older run remains
      # retrievable.
      #
      class Runs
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
        # Start a run.
        #
        # Returns as soon as the run is accepted; the returned {Entities::Run}
        # carries only its `run_id` and an initial `status` of `"started"` (or,
        # on an idempotent replay, the original run's current status). Poll
        # {#get} with that id to follow the run to a terminal status.
        #
        # @param input [String] The user prompt (required).
        # @param instructions [String, nil] A system directive layered over the
        #     agent prompt. Omitted from the request when `nil`.
        # @param conversation_history [Array<Hash>, nil] Prior turns as an
        #     OpenAI-style message array (`[{role:, content:}, …]`), loaded into
        #     the run's context. Omitted from the request when `nil`.
        # @param previous_response_id [String, nil] The id of a stored
        #     `/v1/responses` response whose context should be loaded into the
        #     run. An unknown id is silently ignored (no error). Omitted from the
        #     request when `nil`.
        # @param session_id [String, nil] Selects the session the run belongs
        #     to; an existing session's stored history is loaded into the run.
        #     The server resolves the session from this, else the chained
        #     response's session, else the `session_key` conversation, else the
        #     run id. Omitted from the request when `nil`.
        # @param model [String, nil] Selects a configured `model_routes` alias for
        #     this run. A bare model name is honored only when the server enables
        #     `direct_model_requests`; otherwise it is ignored and the server's
        #     configured model is used. Omitted from the request when `nil`.
        # @param provider [String, nil] Selects a configured provider for this
        #     run. Omitted from the request when `nil`.
        # @param model_options [Hash, nil] Per-run model options, passed through
        #     verbatim. Documented keys: `reasoning`, `reasoning_effort`,
        #     `service_tier`, and `fast`. Omitted from the request when `nil`.
        # @param session_key [String, nil] A session key, sent as the
        #     `X-Hermes-Session-Key` request header. When no `session_id` is
        #     given (and no chained response supplies one), it selects that
        #     conversation's session. Omitted from the request when `nil`.
        # @param idempotency_key [String, nil] An idempotency key, sent as the
        #     `Idempotency-Key` request header. The server keeps run keys for
        #     24 hours (see {Entities::Features#runs_idempotency}). A repeat
        #     call with the same key and payload starts no new run: it returns
        #     the **original** `run_id` with that run's **current** status, and
        #     the body's `replayed` field is `true`. Reusing a key with a
        #     different payload raises {ConflictError}. Reuse a key only to
        #     retry the same request. Passing a key also makes the call
        #     retryable after a dropped connection or timeout (see
        #     {Configuration#max_retries}).
        # @param extra [Hash] Additional request-body fields merged in as-is.
        # @return [Entities::Run] The accepted run (minimal: `run_id` + status).
        # @raise [ConflictError] With {APIError#code} `idempotency_key_conflict`
        #     if `idempotency_key` was already used with a different payload.
        # @raise [RateLimitError] If the server's cap on concurrent runs is
        #     reached (`429`). The client retries it first (see
        #     {Configuration#max_retries}).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(input:, instructions: nil, conversation_history: nil,
                   previous_response_id: nil, session_id: nil,
                   model: nil, provider: nil, model_options: nil, session_key: nil, idempotency_key: nil, **extra)
          body = {
            input: input,
            instructions: instructions,
            conversation_history: conversation_history,
            previous_response_id: previous_response_id,
            session_id: session_id,
            model: model,
            provider: provider,
            model_options: model_options,
          }.compact.merge(extra)
          headers = Util.request_headers(session_key: session_key, idempotency_key: idempotency_key)
          Entities::Run.new(@transport.post("/v1/runs", body, headers: headers).body)
        end

        ##
        # Retrieve a run by id, to poll its progress and status.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @return [Entities::Run] The current run state.
        # @raise [NotFoundError] If no such run exists (or it was evicted).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def get(run_id)
          Entities::Run.new(@transport.get("/v1/runs/#{run_id}"))
        end

        ##
        # Request that a run stop.
        #
        # The stop is cooperative: this returns as soon as the request is
        # accepted, with an ack carrying `status: "stopping"`. The run then
        # resolves to a terminal `"cancelled"` status — poll {#get} to observe
        # that transition.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @return [Entities::RunStop] The stop acknowledgement.
        # @raise [NotFoundError] If no such run exists (or it was evicted).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stop(run_id)
          Entities::RunStop.new(@transport.post("/v1/runs/#{run_id}/stop", {}).body)
        end

        ##
        # Stream a run's events as they occur (its tool-call progress, token
        # deltas, reasoning, approval prompts, and lifecycle), following the
        # block-or-enumerator pattern.
        #
        # With a block, each {Entities::RunEvent} is yielded as it arrives and
        # the terminal `run.*` event is returned once the stream closes. Without
        # a block, a {Stream} is returned for the caller to iterate; its
        # {Stream#result} is that terminal event (see
        # {Entities::RunEvent.terminal}). Subscribing replays a run from its
        # first event, so an already-terminal run can still be streamed during
        # its (brief) retention window.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @yieldparam event [Entities::RunEvent] Each streamed event.
        # @return [Entities::RunEvent, Stream, nil] The terminal event when a
        #     block is given (or `nil` if the stream closed without one),
        #     otherwise the {Stream}.
        # @raise [NotFoundError] If no such run exists (or it was evicted).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stream_events(run_id, &block)
          chunks = @transport.stream_get("/v1/runs/#{run_id}/events")
          stream = Stream.new(chunks, event_class: Entities::RunEvent) do |events|
            Entities::RunEvent.terminal(events)
          end
          return stream unless block

          stream.each(&block)
          stream.result
        end

        ##
        # Answer a run's pending approval, when a gated dangerous command has
        # parked it at `waiting_for_approval`.
        #
        # A run has at most one outstanding approval, keyed by its id, so only
        # the `run_id` and a `choice` are needed. `"once"` approves this one
        # invocation; `"deny"` rejects it (the run still ends `completed`). Note
        # `"always"` writes a permanent server-side allowlist entry and
        # `"session"` auto-approves the pattern for the rest of the gateway
        # session — prefer `"once"`/`"deny"` unless those side effects are
        # intended. An invalid choice is rejected by the server.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @param choice [String] One of `"once"`, `"session"`, `"always"`, or
        #     `"deny"`.
        # @return [Entities::RunApprovalResponse] The approval acknowledgement.
        # @raise [NotFoundError] If no such run exists (or it was evicted).
        # @raise [APIError] On an invalid choice (`400`) or another non-2xx
        #     response.
        #
        def respond_approval(run_id, choice:)
          body = {choice: choice}
          Entities::RunApprovalResponse.new(@transport.post("/v1/runs/#{run_id}/approval", body).body)
        end
      end
    end
  end
end
