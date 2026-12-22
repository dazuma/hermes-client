# frozen_string_literal: true

module HermesAgent
  class Client
    ##
    # A stateful, multi-turn conversation over the Responses API that chains its
    # turns automatically, so each call takes only the turn's `input:`.
    #
    # Construct one via {Resources::Responses#conversation} rather than directly:
    #
    #     convo = client.responses.conversation
    #     convo.create(input: "Hello").output_text
    #     convo.create(input: "And what about X?").output_text  # auto-chains
    #
    # There are two chaining mechanisms, selected at construction:
    #
    # - **id-tracking mode** (the default): the conversation remembers each
    #   turn's response id client-side and threads it into the next turn as
    #   `previous_response_id`. Pass `previous_response_id:` to resume such a
    #   thread from a known id (e.g. across process restarts).
    # - **named mode** (`name:`): every turn sends a stable `conversation` name
    #   and the server keeps the thread; no client-side id is threaded.
    #
    # The verb methods mirror {Resources::Responses} ({#create} /
    # {#stream_create}) and return the same entities and stream, so the helper
    # is a drop-in. {#last_response_id} is recorded in both modes for
    # inspection or persistence.
    #
    # A conversation models a single sequential thread and is not thread-safe:
    # issue and (for streaming) consume one turn before starting the next.
    #
    class Conversation
      ##
      # Create a conversation. Prefer {Resources::Responses#conversation}.
      #
      # @param responses [Resources::Responses] The responses resource to issue
      #     turns through.
      # @param name [String, nil] A conversation name for server-side chaining.
      #     Mutually exclusive with `previous_response_id`.
      # @param previous_response_id [String, nil] A prior response id to seed
      #     client-side chaining from. Mutually exclusive with `name`.
      # @raise [ArgumentError] If both `name` and `previous_response_id` are
      #     given (they select different chaining mechanisms).
      #
      # @private
      def initialize(responses, name: nil, previous_response_id: nil)
        raise ::ArgumentError, "name and previous_response_id are mutually exclusive" if name && previous_response_id

        @responses = responses
        @name = name
        @last_response_id = previous_response_id
      end

      ##
      # The conversation name, in named mode; `nil` in id-tracking mode.
      # @return [String, nil]
      #
      attr_reader :name

      ##
      # The id of the most recent turn's response (also the seed id before any
      # turn, in id-tracking mode). In named mode it is recorded for inspection
      # but not used for chaining.
      # @return [String, nil]
      #
      attr_reader :last_response_id

      ##
      # Create the next turn in the conversation.
      #
      # @param input [String, Array<Hash>] The turn's input (see
      #     {Resources::Responses#create}).
      # @param model [String, nil] A model to use for this turn (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param provider [String, nil] A provider to use for this turn (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param model_options [Hash, nil] Per-turn model options (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param session_key [String, nil] A session key, sent as the
      #     `X-Hermes-Session-Key` request header (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param idempotency_key [String, nil] An idempotency key, sent as the
      #     `Idempotency-Key` request header (see
      #     {Resources::Responses#create}). Reuse a key only to retry the same
      #     turn: the retried turn replays the original response (same `id`),
      #     so {#last_response_id} ends up as after the first success. Passing
      #     a key also makes the call retryable after a dropped connection or
      #     timeout (see {Configuration#max_retries}).
      # @param extra [Hash] Additional request-body fields merged into the body.
      # @return [Entities::Response] The response. Its id becomes
      #     {#last_response_id}.
      # @raise [ConflictError] With {APIError#code} `admission_conflict` if
      #     `idempotency_key` was already used with a different payload, or
      #     `unknown_execution` if the server lost track of how the first
      #     attempt ended (see {Resources::Responses#create}).
      # @raise [APIError] If the server returns another non-2xx response.
      #
      def create(input:, model: nil, provider: nil, model_options: nil, session_key: nil, idempotency_key: nil,
                 **extra)
        response = @responses.create(input: input, **chaining, model: model, provider: provider,
                                     model_options: model_options, session_key: session_key,
                                     idempotency_key: idempotency_key, **extra)
        capture(response)
        response
      end

      ##
      # Create the next turn, streaming its events. Follows the same
      # block-or-enumerator contract as {Resources::Responses#stream_create}:
      # with a block, each event is yielded and the assembled
      # {Entities::Response} is returned; without one, a {Stream} is returned.
      # In either case the turn's response id is captured into
      # {#last_response_id} when the stream's result is built (during
      # consumption), so a subsequent turn chains onto it.
      #
      # **Read the stream to its end.** If you leave it early, the server
      # stores the response as `"incomplete"`, without the rest of the answer
      # (see {Resources::Responses#stream_create}), and {#last_response_id}
      # still names the turn before. When tracking by id, the next turn then
      # chains onto that earlier turn, as if this one never happened. In a
      # named conversation, it chains onto the incomplete response. If you
      # passed an `idempotency_key`, repeating the call with the same key before
      # the next turn recovers the full response and captures its id.
      #
      # @param input [String, Array<Hash>] The turn's input.
      # @param model [String, nil] A model to use for this turn (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param provider [String, nil] A provider to use for this turn (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param model_options [Hash, nil] Per-turn model options (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param session_key [String, nil] A session key, sent as the
      #     `X-Hermes-Session-Key` request header (see
      #     {Resources::Responses#create}). Omitted from the request when `nil`.
      # @param idempotency_key [String, nil] An idempotency key, sent as the
      #     `Idempotency-Key` request header (see
      #     {Resources::Responses#create}). Reuse a key only to retry the same
      #     turn: the retried turn replays the original response (same `id`),
      #     so {#last_response_id} ends up as after the first success. Passing
      #     a key also makes the call retryable after a dropped connection or
      #     timeout, until the stream opens (see {Configuration#max_retries}).
      # @param extra [Hash] Additional request-body fields merged into the body.
      # @yieldparam event [Entities::ResponseStreamEvent, Entities::StreamStatus]
      #     Each streamed event: a Responses event, or a `hermes.status` notice.
      # @return [Entities::Response, Stream] The assembled response when a block
      #     is given, otherwise the {Stream}.
      # @raise [ConflictError] With {APIError#code} `admission_conflict` if
      #     `idempotency_key` was already used with a different payload, or
      #     `unknown_execution` if the server lost track of how the first
      #     attempt ended (see {Resources::Responses#create}).
      # @raise [APIError] If the server returns another non-2xx response.
      #
      def stream_create(input:, model: nil, provider: nil, model_options: nil, session_key: nil,
                        idempotency_key: nil, **extra, &)
        @responses.stream_response(
          on_result: method(:capture), input: input, **chaining, model: model, provider: provider,
          model_options: model_options, session_key: session_key, idempotency_key: idempotency_key,
          **extra, &
        )
      end

      private

      ##
      # The chaining fields for the next turn: the conversation name in named
      # mode, the tracked previous response id in id-tracking mode, or none.
      #
      # @return [Hash]
      #
      def chaining
        return {conversation: @name} if @name
        return {previous_response_id: @last_response_id} if @last_response_id

        {}
      end

      ##
      # Record a turn's response id as {#last_response_id}, ignoring a missing
      # id (which would otherwise drop a previously tracked one).
      #
      # @param response [Entities::Response, nil] The turn's response.
      # @return [void]
      #
      def capture(response)
        id = response&.id
        @last_response_id = id if id
      end
    end
  end
end
