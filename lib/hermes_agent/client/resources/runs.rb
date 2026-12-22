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
      # with a minimal {Entities::Run} carrying its `run_id`, `status`, and
      # {Entities::Run#replayed?},
      # and progress is tracked by polling {#get} or by subscribing to its
      # event stream with {#stream_events}. On a server configured with an API
      # key, these calls require a bearer token (see {Client} / {Configuration}).
      #
      # A live run is controlled with {#stop}, {#steer}, and the prompt
      # answers {#respond_approval} and {#respond_clarify}; a run left
      # `"unknown"` by a gateway restart is settled with {#resolve_unknown}.
      #
      # A run's status is read from its durable admission record, so {#get}
      # keeps working after the in-memory run record is evicted. Its event
      # buffer is shorter-lived: see {#stream_events}.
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
        # carries only its `run_id`, {Entities::Run#replayed?}, and an initial
        # `status` of `"started"` (or, on an idempotent replay, the original
        # run's current status). Poll {#get} with that id to follow the run to
        # a terminal status.
        #
        # @param input [String, Array<Hash>] The user prompt (required): a
        #     string, or an array of messages. The last message is the prompt,
        #     and its content may have parts. Earlier messages become history
        #     with only their text kept, so put images and audio in the last
        #     one. The server doesn't check audio parts against the model: a run
        #     whose model can't take audio is accepted, and the agent never
        #     hears the clip.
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
        #     `service_tier`, and `fast`. The server ignores an unknown
        #     effort. The `"persistent"` effort needs Hermes v1.0 and a model
        #     that offers it. Omitted from the request when `nil`.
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
        # @return [Entities::Run] The accepted run (minimal: `run_id`, `status`,
        #     and {Entities::Run#replayed?}), with
        #     {Entities::Run#session_key} set from the echoed
        #     `X-Hermes-Session-Key` header when a `session_key` was sent.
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
          result = @transport.post("/v1/runs", body, headers: headers)
          Entities::Run.new(result.body, session_key: Util.session_headers(result.headers)[:session_key])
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
        # The stop is cooperative. For a live run this returns as soon as the
        # request is accepted, with a sparse {Entities::Run} carrying only
        # `run_id`, `status: "stopping"`, and `admission_id`; the run then
        # resolves to a terminal `"cancelled"` status, which {#get} shows. A
        # run that was still queued is cancelled at once, and a run that is
        # already terminal is left as it is: for both, the result is the full
        # poll projection (as from {#get}), e.g. with `status: "cancelled"`.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @return [Entities::Run] The stopping run, or the full run when it was
        #     queued or already terminal.
        # @raise [NotFoundError] If no such run exists (or it was evicted).
        # @raise [ConflictError] With {APIError#code} `unknown_execution` if the
        #     run's status is `"unknown"` (its admission was lost in a gateway
        #     restart).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stop(run_id)
          Entities::Run.new(@transport.post("/v1/runs/#{run_id}/stop", {}).body)
        end

        ##
        # Stream a run's events as they occur (its tool-call progress, token
        # deltas, approval and clarify prompts, and lifecycle), following the
        # block-or-enumerator pattern.
        #
        # With a block, each {Entities::RunEvent} is yielded as it arrives and
        # the terminal event is returned once the stream closes. Without a
        # block, a {Stream} is returned for the caller to iterate; its
        # {Stream#result} is that terminal event (see
        # {Entities::RunEvent.terminal}). Subscribing without `after:` replays
        # a run from its first event, so an already-terminal run can still be
        # streamed while its event buffer is retained (see below).
        #
        # **Resuming.** The client never reconnects on its own. Each event's
        # {Entities::RunEvent#seq} is its position; to resume, call again with
        # `after:` set to the last `seq` seen, and the server sends only the
        # events after it. A stream can be cut short two ways: the server
        # closes it early (the slow-consumer close below), so it ends without
        # a terminal event and the result is `nil`; or the connection drops or
        # a read times out, which raises {ConnectionError} or {TimeoutError}
        # from the iteration. Both are resumed the same way. Record the
        # terminal event inside the block, since a drop can come after it was
        # yielded:
        #
        #     last_seq = nil
        #     terminal = nil
        #     until terminal
        #       begin
        #         client.runs.stream_events(run_id, after: last_seq) do |event|
        #           last_seq = event.seq if event.seq
        #           terminal = event if HermesAgent::Client::Entities::RunEvent.terminal([event])
        #           # handle the event…
        #         end
        #       rescue HermesAgent::Client::ConnectionError, HermesAgent::Client::TimeoutError
        #         # cut short mid-stream: resume after last_seq
        #       end
        #     end
        #
        # (A real caller would also bound the attempts.) The result is `nil`
        # (no terminal event in this stream) when the server closed the stream
        # early, or when the stream resumed *after* the terminal event's
        # `seq`, so it was empty and the caller already has the terminal event.
        #
        # Caveats:
        #
        # - *Slow consumer:* the server closes the stream once a subscriber
        #   falls 256 events behind. The block applies backpressure to the
        #   network read, so a slow block can cause this. It looks like any
        #   other cut-short stream: resume with `after:`.
        # - *Buffer expiry:* a run's event buffer is dropped about 300 seconds
        #   after the run was created, once nobody is subscribed. Streaming
        #   after that raises {NotFoundError} even though {#get} still returns
        #   the run; fall back to polling.
        # - *Truncation:* the server retains the latest 1000 events. A resume
        #   point older than that yields a `replay.truncated` event first
        #   ({Entities::RunEvent#oldest_retained_seq}); it is an ordinary
        #   event, not an error, and has no `seq`.
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @param after [Integer, nil] Resume after this event `seq`, sent as
        #     the `last_seq` query parameter. `nil` (the default) replays from
        #     the first event.
        # @yieldparam event [Entities::RunEvent] Each streamed event.
        # @return [Entities::RunEvent, Stream, nil] The terminal event when a
        #     block is given (or `nil` if the stream closed without one),
        #     otherwise the {Stream}.
        # @raise [NotFoundError] If no such run exists, or its event buffer has
        #     expired.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stream_events(run_id, after: nil, &block)
          path = "/v1/runs/#{run_id}/events"
          path += "?last_seq=#{after}" unless after.nil?
          chunks = @transport.stream_get(path)
          stream = Stream.new(chunks, event_class: Entities::RunEvent) do |events|
            Entities::RunEvent.terminal(events)
          end
          return stream unless block

          stream.each(&block)
          stream.result
        end

        ##
        # Answer a pending approval **prompt**: a gated dangerous command that
        # has parked the run at `waiting_for_approval`.
        #
        # Get the prompt from {Entities::Run#pending_controls} (a poll) or
        # {Entities::RunEvent#prompt} (an `approval.request` event); it can be
        # answered from inside a {#stream_events} block. The request sends the
        # prompt's id and {Entities::RunPrompt#execution_generation} with the
        # `choice`. `"once"` approves this one invocation; `"deny"` rejects it
        # (the run still ends `completed`). Note `"always"` writes a permanent
        # server-side allowlist entry and `"session"` auto-approves the
        # pattern for the rest of the gateway session — prefer `"once"`/`"deny"`
        # unless those side effects are intended. The choice is not checked
        # against {Entities::RunPrompt#choices} locally; the server rejects an
        # invalid one.
        #
        # It also answers an approval on a streaming chat turn: pass the
        # `chatcmpl-…` id and prompt of an {Entities::ChatApprovalRequest}, from
        # inside the chat stream block. That works only while the chat turn is
        # live.
        #
        # This call is not retried after a dropped connection or timeout (see
        # {Configuration#max_retries}): answering a prompt that is no longer
        # pending raises {ConflictError} (`approval_not_pending`), so poll
        # {#get} to see whether a lost answer was applied.
        #
        # @param run_id [String] The run id (`"run_…"`), or the `chatcmpl-…` id
        #     of a live chat turn ({Entities::ChatApprovalRequest#run_id}).
        # @param prompt [Entities::RunPrompt] The approval prompt to answer. A
        #     prompt built from persisted ids alone (no
        #     {Entities::RunPrompt#kind}) is accepted as is.
        # @param choice [String] One of `"once"`, `"session"`, `"always"`, or
        #     `"deny"`.
        # @return [Entities::RunPromptResponse] The acknowledgement.
        # @raise [ArgumentError] If `prompt` is a clarify prompt (use
        #     {#respond_clarify}). No request is sent.
        # @raise [BadRequestError] With {APIError#code} `invalid_params` on an
        #     invalid choice.
        # @raise [ConflictError] With {APIError#code} `stale_generation` if the
        #     run is no longer executing the prompt's generation (it moved on,
        #     or finished), or `approval_not_pending` if the prompt is unknown,
        #     already answered, or a clarify prompt, or `not_found` if `run_id`
        #     is a chat turn's id and that turn has ended.
        # @raise [NotFoundError] If no such run exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def respond_approval(run_id, prompt, choice:)
          check_prompt_kind(prompt, "approval", "respond_clarify")
          body = {request_id: prompt.prompt_id, execution_generation: prompt.execution_generation, choice: choice}
          Entities::RunPromptResponse.new(@transport.post("/v1/runs/#{run_id}/approval", body).body)
        end

        ##
        # Answer a pending clarify **prompt**: a question the agent has asked
        # the caller. A pending clarify leaves the run `running`, so look for
        # it in {Entities::Run#pending_controls}, or take it from a
        # `clarify.request` event ({Entities::RunEvent#prompt}).
        #
        # The endpoint (`POST /v1/runs/{run_id}/clarify`) is not advertised in
        # `/v1/capabilities`. This call is not retried after a dropped
        # connection or timeout (see {Configuration#max_retries}).
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @param prompt [Entities::RunPrompt] The clarify prompt to answer. A
        #     prompt built from persisted ids alone (no
        #     {Entities::RunPrompt#kind}) is accepted as is.
        # @param answer [String] The answer, a single string even when the
        #     question is {Entities::RunPrompt#multi_select?}. An empty string
        #     skips the question.
        # @return [Entities::RunPromptResponse] The acknowledgement.
        # @raise [ArgumentError] If `prompt` is an approval prompt (use
        #     {#respond_approval}). No request is sent.
        # @raise [ConflictError] With {APIError#code} `stale_generation` if the
        #     run is no longer executing the prompt's generation (it moved on,
        #     or finished), or `approval_not_pending` if the prompt is unknown,
        #     already answered, or an approval prompt.
        # @raise [BadRequestError] With {APIError#code} `invalid_params` if the
        #     answer is not a String.
        # @raise [NotFoundError] If no such run exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def respond_clarify(run_id, prompt, answer:)
          check_prompt_kind(prompt, "clarify", "respond_approval")
          body = {request_id: prompt.prompt_id, execution_generation: prompt.execution_generation, answer: answer}
          Entities::RunPromptResponse.new(@transport.post("/v1/runs/#{run_id}/clarify", body).body)
        end

        ##
        # Steer a running run: inject guidance text into the turn without
        # stopping it. The event stream shows a `run.steered` event. Text the
        # turn did not consume comes back on the terminal event as
        # {Entities::RunEvent#pending_steer}.
        #
        # This call is not retried after a dropped connection or timeout (see
        # {Configuration#max_retries}).
        #
        # @param run_id [String] The run id (`"run_…"`).
        # @param text [String] The guidance text.
        # @return [true] The server accepted the steer.
        # @raise [BadRequestError] With {APIError#code} `invalid_steer_input`
        #     if the text is blank.
        # @raise [ConflictError] With {APIError#code} `run_not_accepting_steer`
        #     if the run's status is not `"running"`, or `steer_not_accepted`
        #     if the agent refused it.
        # @raise [ServerError] With {APIError#code} `steer_failed` if the
        #     server failed to deliver it.
        # @raise [NotFoundError] If no such run exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def steer(run_id, text)
          @transport.post("/v1/runs/#{run_id}/steer", {input: text})
          true
        end

        ##
        # Settle a run whose status is `"unknown"`: its admission was lost in a
        # gateway restart. Pass the {Entities::Run} from {#get} that showed the
        # `"unknown"` status; the request names exactly the admission observed
        # there ({Entities::Run#admission_id} and
        # {Entities::Run#execution_generation}), so a run that has since moved
        # on is not resolved by mistake.
        #
        # This call is not retried after a dropped connection or timeout (see
        # {Configuration#max_retries}).
        #
        # @param run [Entities::Run] The run, as polled with {#get}; a sparse
        #     run such as the create response lacks the needed fields.
        # @return [Entities::RunUnknownResolution] The admission receipt.
        # @raise [ConflictError] With {APIError#code} `not_found` if the
        #     run's admission is no longer the one observed, or
        #     `stale_generation` if the generation differs or the admission is
        #     no longer `"unknown"`. (Repeating a resolution that succeeded
        #     returns the same receipt.)
        # @raise [BadRequestError] With {APIError#code} `invalid_params` if
        #     `run` lacks the admission fields (e.g. the create response).
        # @raise [NotFoundError] If no such run exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def resolve_unknown(run)
          body = {admission_id: run.admission_id, execution_generation: run.execution_generation}
          Entities::RunUnknownResolution.new(@transport.post("/v1/runs/#{run.run_id}/resolve-unknown", body).body)
        end

        private

        # Raise ArgumentError when the prompt declares a kind other than the
        # one the calling method answers. A prompt with no kind passes.
        def check_prompt_kind(prompt, expected, other_method)
          kind = prompt.kind
          return if kind.nil? || kind == expected
          raise ::ArgumentError, "#{kind} prompt #{prompt.prompt_id} cannot be answered here; use ##{other_method}"
        end
      end
    end
  end
end
