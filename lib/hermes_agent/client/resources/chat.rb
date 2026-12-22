# frozen_string_literal: true

require "hermes_agent/client/entities/chat_completion"
require "hermes_agent/client/util"

module HermesAgent
  class Client
    module Resources
      ##
      # The chat resource: OpenAI-compatible chat completions
      # (`POST /v1/chat/completions`). This endpoint is stateless — each call
      # is independent — and, on a server configured with an API key, requires
      # a bearer token (see {Client} / {Configuration}).
      #
      class Chat
        ##
        # The SSE `event:` name of the server's custom tool-progress frames,
        # which are routed to {Entities::ChatToolProgress} rather than treated
        # as completion chunks.
        #
        TOOL_PROGRESS_EVENT = "hermes.tool.progress"

        ##
        # The SSE `event:` name of the server's status notices, which are routed
        # to {Entities::StreamStatus}.
        #
        STATUS_EVENT = "hermes.status"

        ##
        # The SSE `event:` name of the server's approval prompts, which are
        # routed to {Entities::ChatApprovalRequest}.
        #
        APPROVAL_REQUEST_EVENT = "approval.request"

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
        # Create a chat completion.
        #
        # **No approval hook.** A command the server gates for approval can't
        # be answered here. Hermes v1.0 settles it at once from its
        # `approvals.unattended_mode` setting (`deny` by default), and the turn
        # goes on; on v0.23 the turn can wait out the approval timeout. Use
        # {#stream_create} to answer approvals.
        #
        # @param messages [Array<Hash>] The OpenAI-style message array. Each
        #     message is a hash such as `{role: "user", content: "…"}`;
        #     content may include `image_url` parts for inline images. On
        #     Hermes v1.0 or later, a user message may also include
        #     `input_audio` parts, if the model that runs the turn takes audio
        #     natively; otherwise they raise {BadRequestError}
        #     (`unsupported_content_type`).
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
        # @param session_id [String, nil] A session id to continue, sent as the
        #     `X-Hermes-Session-ID` request header. When omitted, the server
        #     generates a fresh one (returned on {Entities::SessionHeaders#session_id}).
        # @param session_key [String, nil] A session key, sent as the
        #     `X-Hermes-Session-Key` request header.
        # @param idempotency_key [String, nil] An idempotency key, sent as the
        #     `Idempotency-Key` request header. Keys are durable on the server
        #     (they survive a restart, and no expiry is documented). A repeat
        #     call with the same key and payload **replays** the first result
        #     with no new model call. The replay is **transparent**: it carries
        #     no replay signal, and its `id` and `created` are freshly
        #     generated, so the client cannot tell a replay from a fresh
        #     result. Streaming and non-streaming chat share one record, so a
        #     key first used here replays on {#stream_create} and vice versa.
        #     Reusing a key with a different payload raises {ConflictError}.
        #     Reuse a key only to retry the same request. Passing a key also
        #     makes the call retryable after a dropped connection or timeout
        #     (see {Configuration#max_retries}).
        # @param extra [Hash] Additional request-body fields (e.g. sampling
        #     parameters) merged into the body as-is.
        # @return [Entities::ChatCompletion] The completion, carrying the
        #     session headers returned by the server. A partial turn that still
        #     produced text (e.g. truncated output, or an exhausted iteration
        #     budget) is returned, not raised: check its
        #     {Entities::ChatCompletion#hermes} (set only when the turn did not
        #     complete cleanly) and its choice's `finish_reason`.
        # @raise [ConflictError] With {APIError#code} `admission_conflict` if
        #     `idempotency_key` was already used with a different payload.
        # @raise [ServerError] With {APIError#status} `502` and {APIError#code}
        #     `agent_incomplete` if the turn failed or was cut short without
        #     producing any text. The outcome flags are in the error payload's
        #     `hermes` object (`error.error["hermes"]`). A `502` is not retried.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(messages:, model: nil, provider: nil, model_options: nil,
                   session_id: nil, session_key: nil, idempotency_key: nil, **extra)
          body = {messages: messages, model: model, provider: provider, model_options: model_options}
                 .compact.merge(extra)
          headers = Util.request_headers(session_id: session_id, session_key: session_key,
                                         idempotency_key: idempotency_key)
          result = @transport.post("/v1/chat/completions", body, headers: headers)
          Entities::ChatCompletion.new(result.body, **Util.session_headers(result.headers))
        end

        ##
        # Create a chat completion, streaming the response.
        #
        # Besides the text {Entities::ChatCompletionChunk}s, the server
        # interleaves named frames. Each is surfaced as its own event class and
        # is never folded into the assembled completion:
        #
        # - `hermes.tool.progress` → {Entities::ChatToolProgress}, while the
        #   server agent executes a tool.
        # - `approval.request` → {Entities::ChatApprovalRequest}, when the
        #   agent tries a dangerous command and the turn waits for an answer.
        #   Answer it with {Resources::Runs#respond_approval} from inside the
        #   block, on the same client (see {Entities::ChatApprovalRequest}).
        # - `hermes.status` → {Entities::StreamStatus}, a server lifecycle or
        #   warning notice.
        # - Any other name → a plain {Entity} (read it via {Entity#to_h} /
        #   {Entity#[]}), so a frame added by a newer server passes through
        #   rather than being misread as a chunk.
        #
        # With a block, each event is yielded as it arrives and the assembled
        # {Entities::ChatCompletion} is returned once the stream closes. Without
        # a block, a {Stream} is returned for the caller to iterate; its
        # {Stream#result} is the assembled completion.
        #
        # Reasoning, when the model emits it, arrives on its own chunks
        # ({Entities::ChatCompletionChunk#reasoning_delta}) and is assembled
        # into the message's `reasoning_content`, apart from the reply text.
        #
        # An in-band turn failure does **not** raise (the one exception is an
        # `AuthorityRefusal`, normally an idempotency key conflict; see below). The stream ends normally, and
        # the failure is reported on the assembled completion: check its
        # {Entities::ChatCompletion#hermes}, {Entities::ChatCompletion#error},
        # and the choice's `finish_reason` (anything but `"stop"`).
        #
        # **Leaving the stream early stops the turn** on Hermes v1.0 or later.
        # If you `break` out of the block, or the connection drops, the server
        # stops the turn once it notices, which can take about 10 seconds. On
        # v0.23 the turn runs on to its end.
        #
        # @param messages [Array<Hash>] The OpenAI-style message array (see
        #     {#create}).
        # @param model [String, nil] A model to use for this turn (see
        #     {#create}). Omitted from the request when `nil`.
        # @param provider [String, nil] A provider to use for this turn (see
        #     {#create}). Omitted from the request when `nil`.
        # @param model_options [Hash, nil] Per-turn model options (see
        #     {#create}). Omitted from the request when `nil`.
        # @param session_id [String, nil] A session id to continue, sent as the
        #     `X-Hermes-Session-ID` request header (see {#create}).
        # @param session_key [String, nil] A session key, sent as the
        #     `X-Hermes-Session-Key` request header (see {#create}).
        # @param idempotency_key [String, nil] An idempotency key, sent as the
        #     `Idempotency-Key` request header. Streaming and non-streaming chat
        #     share one record, so a key first used by {#create} replays here
        #     and vice versa (see {#create} for the full replay semantics). A
        #     replayed stream carries the whole text in a single content chunk
        #     and has no tool-progress events. Reusing a key with a different
        #     payload raises {ConflictError} **mid-stream** (see below). **To
        #     recover a turn whose stream you lost**, repeat the call with the
        #     same key first: it replays however the turn ended, or joins a turn
        #     that is still running. On Hermes v1.0 or later that is usually the
        #     cancelled result. Only if its `finish_reason` is `"cancelled"` do
        #     you need a new key, to run the turn again. Passing
        #     a key also makes the call retryable after a dropped connection or
        #     timeout, until the stream opens (see {Configuration#max_retries}).
        # @param extra [Hash] Additional request-body fields merged into the
        #     body as-is.
        # @yieldparam event [Entities::ChatCompletionChunk, Entities::ChatToolProgress,
        #     Entities::ChatApprovalRequest, Entities::StreamStatus, Entity]
        #     Each streamed event: a text chunk, a tool-progress frame, an
        #     approval prompt, a status notice, or an unrecognized named frame.
        # @return [Entities::ChatCompletion, Stream] The assembled completion
        #     (carrying the server's session headers) when a block is given,
        #     otherwise the {Stream}.
        # @raise [ConflictError] With {APIError#code} `admission_conflict` if
        #     `idempotency_key` was already used with a different payload. The
        #     server reports this in-band on a `200` stream rather than as a
        #     `409`, so it is raised while the stream is consumed, after the
        #     opening role chunk has already been yielded (block form) or
        #     returned by `each` (enumerator form). Its {APIError#status} is
        #     `200`. The rule keys on the chunk's error type
        #     (`AuthorityRefusal`), so another in-band refusal of that type,
        #     rare in practice, raises it too with its own reason as the
        #     {APIError#code}.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def stream_create(messages:, model: nil, provider: nil, model_options: nil,
                          session_id: nil, session_key: nil, idempotency_key: nil, **extra, &block)
          body = {messages: messages, model: model, provider: provider, model_options: model_options}
                 .compact.merge(stream: true, **extra)
          headers = Util.request_headers(session_id: session_id, session_key: session_key,
                                         idempotency_key: idempotency_key)
          result = @transport.stream_post("/v1/chat/completions", body, headers: headers)
          session = Util.session_headers(result.headers)
          chunk_builder = ChunkBuilder.new(result.headers)
          event_class = lambda do |name|
            case name
            when TOOL_PROGRESS_EVENT then Entities::ChatToolProgress
            when STATUS_EVENT then Entities::StreamStatus
            when APPROVAL_REQUEST_EVENT then Entities::ChatApprovalRequest
            when nil then chunk_builder
            else Entity
            end
          end
          stream = Stream.new(result.body, event_class: event_class, terminator: "[DONE]") do |events|
            Entities::ChatCompletion.from_chunks(events, **session)
          end
          return stream unless block

          stream.each(&block)
          stream.result
        end

        ##
        # Builds the chat stream's {Entities::ChatCompletionChunk}s. {Stream}
        # calls `new` with each frame's parsed data on whatever its
        # `event_class` returns, so this stands in for the chunk class and
        # checks each chunk first.
        #
        # A streaming request that reuses an idempotency key with a different
        # payload gets no `409`: the server answers `200` and reports the
        # conflict in-band, as a chunk whose `error` has `"type" ==
        # "AuthorityRefusal"`. The builder raises {ConflictError} for that
        # chunk, so a key conflict raises the same class as on {#create}.
        #
        # @private
        class ChunkBuilder
          ##
          # The `error.type` of the server's in-band key-conflict chunk.
          #
          AUTHORITY_REFUSAL = "AuthorityRefusal"

          ##
          # @param headers [Hash{String=>String}] The stream's response headers,
          #     carried onto a raised {ConflictError}.
          #
          def initialize(headers)
            @headers = headers
          end

          ##
          # Build the chunk for a frame's data.
          #
          # @param data [Hash] The parsed chunk.
          # @return [Entities::ChatCompletionChunk]
          # @raise [ConflictError] If the chunk is the in-band key conflict.
          #
          def new(data)
            chunk = Entities::ChatCompletionChunk.new(data)
            raise_on_key_conflict(chunk)
            chunk
          end

          private

          ##
          # Raise {ConflictError} if the chunk's {Entities::ChatCompletionChunk#error}
          # is an `AuthorityRefusal`. Its `code` is filled from the message (the
          # server's convention: the message is the code, e.g.
          # `admission_conflict`), its `status` is the stream's real `200`, and
          # its `body` is the chunk as JSON. Any other in-band error is left on
          # the chunk, not raised.
          #
          # @param chunk [Entities::ChatCompletionChunk] The parsed chunk.
          # @return [void]
          #
          def raise_on_key_conflict(chunk)
            return unless chunk.to_h.is_a?(::Hash)

            error = chunk.error
            return unless error&.type == AUTHORITY_REFUSAL

            message = error.message
            raise ConflictError.new(message, status: 200, body: ::JSON.generate(chunk.to_h), headers: @headers,
                                             error: error.to_h.merge("code" => message))
          end
        end
      end
    end
  end
end
