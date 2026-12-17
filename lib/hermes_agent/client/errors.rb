# frozen_string_literal: true

require "json"

module HermesAgent
  class Client
    ##
    # Base class for all errors raised by the client. Rescue this to catch
    # every failure mode the client can produce.
    #
    class Error < ::StandardError
    end

    ##
    # Raised when the client cannot reach the server at all: a socket, DNS, or
    # TLS failure that produced no HTTP response.
    #
    # The request may or may not have reached the server, so the client
    # retries it automatically only when it is safe to repeat: a GET, DELETE,
    # or PATCH, or a POST that carries an `Idempotency-Key` (see
    # {Configuration#max_retries}). This error reaches the caller once those
    # retries run out, or at once for any other request.
    #
    class ConnectionError < Error
    end

    ##
    # Raised when a request exceeds the configured open or read timeout.
    #
    # As with {ConnectionError}, the request may already have run, so the
    # client retries it automatically only when it is safe to repeat: a GET,
    # DELETE, or PATCH, or a POST that carries an `Idempotency-Key` (see
    # {Configuration#max_retries}).
    #
    class TimeoutError < Error
    end

    ##
    # Raised when the server returns a body the client expected to be JSON but
    # could not parse — a malformed payload on an otherwise successful
    # response, or a malformed streamed SSE frame. Distinct from {APIError}:
    # the HTTP request itself succeeded; only the body was unparseable. The
    # unparseable text is available as {#body}, and the underlying
    # `JSON::ParserError` is preserved as the exception's `#cause`.
    #
    class MalformedResponseError < Error
      ##
      # Create a malformed-response error.
      #
      # @param message [String] The human-readable error message.
      # @param body [String, nil] The raw text that could not be parsed.
      #
      # @private
      def initialize(message, body: nil)
        super(message)
        @body = body
      end

      ##
      # The raw text that could not be parsed.
      # @return [String, nil]
      #
      attr_reader :body
    end

    ##
    # Raised when the server returns a non-2xx HTTP response.
    #
    # The concrete class reflects the HTTP status: {BadRequestError},
    # {AuthenticationError}, {PermissionError}, {NotFoundError},
    # {ConflictError}, {RateLimitError}, or {ServerError}. A bare {APIError} is
    # raised for any status that maps to none of those.
    #
    # ## Error payloads
    #
    # The server uses three distinct error formats, all of which the client
    # handles when building the error. Application-level errors (authentication,
    # body validation, missing resources on the `/v1` surface) return an
    # OpenAI-style JSON body of the form `{"error": {"message", "type",
    # "param"?, "code"?}}`, and {#error} exposes that inner hash. The jobs
    # surface (`/api/jobs`) instead returns a **flat** `{"error": "<message>"}`
    # for its business errors (`400`/`404`/`500`); the message is still surfaced
    # on the exception message, but {#error} is `nil` (there is no inner hash).
    # Router-level
    # errors (an unrouted path, a wrong method) return a bare text body such as
    # `"404: Not Found"`; for those too {#error} is `nil` and only {#body} is
    # meaningful.
    #
    # Even within the JSON family the field set is inconsistent — `message` and
    # `type` are always present, but `param` and `code` may be null or absent —
    # so treat {#error} entries as best-effort. Do not switch on `type` to
    # classify a failure: `type` is `invalid_request_error` for most statuses
    # but `gateway_auth_error` for a `401`, and is not a reliable category.
    # Branch on the HTTP {#status} or the error subclass. Within a class, {#code}
    # (when present) names the specific reason, e.g. `stale_generation` on a
    # {ConflictError}.
    #
    class APIError < Error
      ##
      # Build the {APIError} subclass that matches an HTTP error response,
      # extracting the structured payload when the server provides one.
      #
      # @param status [Integer] The HTTP status code.
      # @param body [String] The raw response body.
      # @param headers [Hash] The response headers.
      # @return [APIError] An instance of the subclass matching the status.
      #
      # @private
      def self.from_response(status:, body:, headers: {})
        inner = error_field(body)
        error = inner if inner.is_a?(::Hash)
        message = (error && error["message"]) ||
                  (inner if inner.is_a?(::String)) ||
                  "Unexpected HTTP status #{status}"
        class_for_status(status).new(message, status: status, body: body,
                                              headers: headers, error: error)
      end

      # Pick the {APIError} subclass that represents an HTTP status code.
      def self.class_for_status(status)
        case status
        when 400, 413, 422 then BadRequestError
        when 401 then AuthenticationError
        when 403 then PermissionError
        when 404 then NotFoundError
        when 409 then ConflictError
        when 429 then RateLimitError
        when 500..599 then ServerError
        else APIError
        end
      end
      private_class_method :class_for_status

      # Pull the body's top-level `error` field out in a single JSON parse: the
      # inner hash for the OpenAI-style envelope (`{"error":{...}}`) or the flat
      # string for the jobs business errors (`{"error":"..."}`). The caller
      # branches on the returned type. Returns nil when the body carries no
      # `error` field or is a non-JSON (router-level) error body.
      def self.error_field(body)
        parsed = ::JSON.parse(body.to_s)
        parsed["error"] if parsed.is_a?(::Hash)
      rescue ::JSON::ParserError
        nil
      end
      private_class_method :error_field

      ##
      # Create an API error. Prefer `from_response`, which selects the correct
      # subclass and parses the payload for you.
      #
      # @param message [String] The human-readable error message.
      # @param status [Integer] The HTTP status code.
      # @param body [String] The raw response body.
      # @param headers [Hash] The response headers.
      # @param error [Hash, nil] The parsed structured error hash, if the body
      #     carried one.
      #
      # @private
      def initialize(message, status:, body:, headers: {}, error: nil)
        super(message)
        @status = status
        @body = body
        @headers = headers
        @error = error
      end

      ##
      # The HTTP status code of the error response.
      # @return [Integer]
      #
      attr_reader :status

      ##
      # The raw response body.
      # @return [String]
      #
      attr_reader :body

      ##
      # The response headers, keyed by downcased name (the same normalized
      # shape the success path exposes, so e.g. `headers["retry-after"]` works
      # regardless of the casing the server sent).
      # @return [Hash{String=>String}]
      #
      attr_reader :headers

      ##
      # The structured error payload (the inner `error` object), or `nil` when
      # the server returned a non-JSON body or the flat jobs envelope
      # (`{"error": "<message>"}`). Field set is best-effort: expect
      # `message` and `type`, but `param` and `code` may be missing.
      # @return [Hash, nil]
      #
      attr_reader :error

      ##
      # The machine-readable error code from the structured payload (the
      # inner `error` object's `code`), e.g. `"stale_generation"` on a
      # {ConflictError}. `nil` when the payload carries no code, and for the
      # flat jobs envelope and non-JSON bodies, which have no structured
      # payload.
      # @return [String, nil]
      #
      def code
        error&.[]("code")
      end

      ##
      # The `Retry-After` response header, parsed as a number of seconds: how
      # long the server asks the client to wait before repeating the request.
      # The server sends it on `429` and on most `503` responses. `nil` when the
      # header is absent or is not a non-negative number of seconds (an
      # HTTP-date value, which the server does not send, also yields `nil`).
      # @return [Float, nil]
      #
      def retry_after
        value = headers["retry-after"].to_s.strip
        Float(value) if value.match?(/\A\d+(\.\d+)?\z/)
      end
    end

    ##
    # Raised on a `400`, `413`, or `422` response: the request was malformed,
    # too large (`413`, code `body_too_large`), or failed server-side
    # validation.
    #
    class BadRequestError < APIError
    end

    ##
    # Raised on a `401` response: the bearer token was missing or invalid.
    #
    class AuthenticationError < APIError
    end

    ##
    # Raised on a `403` response: the token is valid but not permitted to
    # perform the request.
    #
    class PermissionError < APIError
    end

    ##
    # Raised on a `404` response: the requested resource does not exist.
    #
    class NotFoundError < APIError
    end

    ##
    # Raised on a `409` response: the request conflicts with the server's
    # current state. The server sends this for run-control refusals
    # (`stale_generation`, `approval_not_pending`, `unknown_execution`, …) and
    # for idempotency conflicts (`admission_conflict`,
    # `idempotency_key_conflict`). Read {APIError#code} for the specific
    # reason; on run-control refusals the message equals the code.
    #
    # Because the class follows the HTTP status, a `409` whose code is
    # `not_found` (a run-control identifier mismatch) is a {ConflictError},
    # not a {NotFoundError}.
    #
    class ConflictError < APIError
    end

    ##
    # Raised on a `429` response: the request was refused for exceeding a
    # server-side limit (code `rate_limit_exceeded`). In practice the server
    # sends this when a new run would exceed its ceiling of concurrent runs;
    # the limit clears as in-flight runs finish.
    #
    # The server refuses the request before admitting it and sends a
    # `Retry-After` header (see {APIError#retry_after}), so the client retries
    # a `429` automatically, for any request (see
    # {Configuration#max_retries}). This error reaches the caller only after
    # those retries run out.
    #
    class RateLimitError < APIError
    end

    ##
    # Raised on a `5xx` response: the server failed to handle the request.
    #
    # A `503` (e.g. `gateway_draining`) means the server refused the request
    # before admitting it, so the client retries it automatically first,
    # waiting out the `Retry-After` header (see {Configuration#max_retries}).
    # A `503` marked `x-should-retry: false` (`admission_queued`: the request
    # was accepted and queued) is raised at once. Other `5xx` statuses, such
    # as `500` and `502` (`agent_incomplete`, a final result for that turn),
    # are never retried.
    #
    class ServerError < APIError
    end
  end
end
