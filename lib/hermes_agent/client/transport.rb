# frozen_string_literal: true

# Require "http/cookie" explicitly before requiring "http", to avoid a
# "circular dependency" warning due to the way the "http" gem uses autoload.
require "http/cookie"
require "http"
require "json"

require "hermes_agent/client/util"

module HermesAgent
  class Client
    ##
    # The single chokepoint for HTTP communication with the server.
    #
    # Transport owns the underlying `http` gem connection, attaches the
    # `Authorization` header, serializes and parses JSON, and maps non-2xx
    # responses to the {Error} hierarchy. Resource objects build paths and
    # delegate here.
    #
    # The connection is **persistent and scoped to the transport instance**: a
    # single keep-alive `HTTP::Session`, built lazily on first use, is reused
    # across every non-streaming request so the TCP/TLS handshake happens once
    # rather than per call. The `http` gem transparently reopens the connection
    # when it has been closed by the server, has exceeded its keep-alive
    # lifetime, or a prior request failed (timeout or socket error), so callers
    # never manage the connection lifecycle.
    #
    # Each stream ({#stream_post}, {#stream_get}) gets its own dedicated,
    # non-persistent connection instead, so control calls can be made on the
    # same client while a stream is open (for example, answering an approval
    # from inside a stream block). Sharing the session would deadlock: a
    # request on a connection whose previous response is still unread makes the
    # `http` gem drain that response first, and an SSE body ends only when the
    # stream does.
    #
    # Every request method runs inside one retry loop (`with_retries`), which
    # repeats a failed attempt under the policy described at
    # {Configuration#max_retries}: `429`/`503` for any request, a transport
    # failure only for a request that is safe to repeat (a GET, DELETE or
    # PATCH, or a POST carrying an `Idempotency-Key`). A stream is retried only
    # until its response status arrives; each attempt opens its own
    # connection. The delay between attempts goes through an injectable
    # `sleeper:`.
    #
    # Because the session is per-instance and holds live connection state, a
    # transport — like the {Client} that owns it — is **not thread-safe**;
    # multithreaded callers should use a separate client per thread.
    #
    # @private
    class Transport
      ##
      # The outcome of a request whose response headers matter to the caller:
      # the parsed body — or, for a streaming request, the live chunk
      # enumerator — paired with the response headers as a Hash with downcased
      # string keys. Returned by {#post} and {#stream_post}; the header-agnostic
      # {#get} and {#delete} return the bare parsed body instead.
      #
      # @!attribute [r] body
      #   @return [Hash, Enumerator] The parsed JSON body, or the chunk
      #       enumerator for a streaming request.
      # @!attribute [r] headers
      #   @return [Hash{String=>String}] The response headers, keyed by
      #       downcased name.
      #
      Result = ::Data.define(:body, :headers)

      ##
      # The longest `Retry-After`, in seconds, the retry loop will wait out. A
      # longer one is raised at once instead of retried.
      MAX_RETRY_AFTER = 60

      ##
      # The first backoff delay, in seconds, when the server gave no
      # `Retry-After`. It doubles on each further retry.
      INITIAL_RETRY_DELAY = 0.5

      ##
      # The cap on a backoff delay, in seconds.
      MAX_RETRY_DELAY = 8

      private_constant :MAX_RETRY_AFTER, :INITIAL_RETRY_DELAY, :MAX_RETRY_DELAY

      ##
      # Create a transport.
      #
      # @param config [Configuration] The connection settings to use.
      # @param sleeper [#call] Called with a delay in seconds to wait between
      #     retry attempts. Defaults to `Kernel.sleep`; tests inject one that
      #     records the delays instead.
      #
      def initialize(config, sleeper: ->(seconds) { ::Kernel.sleep(seconds) })
        @config = config
        @sleeper = sleeper
      end

      ##
      # Issue a GET request and return the parsed JSON body.
      #
      # @param path [String] The request path, including any prefix such as
      #     `/v1` or `/health` (resources own their prefixes).
      # @return [Hash] The parsed response body, with string keys.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def get(path)
        with_retries(:get) do
          response = session.get(url_for(path))
          handle(response)
        end
      end

      ##
      # Issue a POST request with a JSON body and return the parsed JSON body.
      #
      # @param path [String] The request path, including any prefix such as
      #     `/v1` (resources own their prefixes).
      # @param body [Hash] The request body, serialized to JSON. The
      #     `Content-Type: application/json` header is set automatically.
      # @param headers [Hash, nil] Extra request headers to send, merged over
      #     the defaults (e.g. the session-continuity headers).
      # @return [Result] The parsed response body and the response headers.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def post(path, body, headers: nil)
        with_retries(:post, headers) do
          response = session.post(url_for(path), json: body, headers: headers)
          Result.new(body: handle(response), headers: normalize_headers(response.headers))
        end
      end

      ##
      # Issue a PATCH request with a JSON body and return the parsed JSON body.
      #
      # Like {#get} and {#delete}, this returns the bare parsed body rather than
      # a {Result}: no PATCH endpoint surfaces response headers the caller needs.
      #
      # @param path [String] The request path, including any prefix such as
      #     `/v1` or `/api` (resources own their prefixes).
      # @param body [Hash] The request body, serialized to JSON. The
      #     `Content-Type: application/json` header is set automatically.
      # @return [Hash] The parsed response body, with string keys.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def patch(path, body)
        with_retries(:patch) do
          response = session.patch(url_for(path), json: body)
          handle(response)
        end
      end

      ##
      # Issue a DELETE request and return the parsed JSON body.
      #
      # @param path [String] The request path, including any prefix such as
      #     `/v1` (resources own their prefixes).
      # @return [Hash] The parsed response body, with string keys.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def delete(path)
        with_retries(:delete) do
          response = session.delete(url_for(path))
          handle(response)
        end
      end

      ##
      # Open a streaming POST and return its live response body for an SSE
      # consumer ({Stream}), on a dedicated connection of its own (see the class
      # docs). The response status is checked up front, so an
      # error response raises before any streaming begins; on success the body
      # is returned unread so it can be consumed incrementally.
      #
      # @param path [String] The request path, including its prefix.
      # @param body [Hash] The request body, serialized to JSON.
      # @param headers [Hash, nil] Extra request headers to send, merged over
      #     the defaults (e.g. the session-continuity headers).
      # @return [Result] The live chunk enumerator (as `body`) and the response
      #     headers. Iterate `body` with `#each` to read byte chunks as they
      #     arrive.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def stream_post(path, body, headers: nil)
        response = with_retries(:post, headers) do
          check_stream_status(stream_client.post(url_for(path), json: body, headers: headers))
        end
        Result.new(body: map_stream_errors(response.body), headers: normalize_headers(response.headers))
      end

      ##
      # Open a streaming GET and return its live response body for an SSE
      # consumer ({Stream}), on a dedicated connection of its own. Like
      # {#stream_post}, the status is checked up front
      # so an error response raises before any streaming begins; on success the
      # body is returned unread for incremental consumption. The response
      # headers are not surfaced (this is the streaming counterpart of {#get},
      # which also returns the bare body).
      #
      # @param path [String] The request path, including its prefix.
      # @return [Enumerator] The live chunk enumerator. Iterate it with `#each`
      #     to read byte chunks as they arrive.
      # @raise [APIError] If the server returns a non-2xx response.
      #
      def stream_get(path)
        response = with_retries(:get) do
          check_stream_status(stream_client.get(url_for(path)))
        end
        map_stream_errors(response.body)
      end

      private

      ##
      # Run one request attempt, repeating it under the automatic retry policy
      # (see {Configuration#max_retries}) until it succeeds, fails in a way that
      # is not retryable, or runs out of retries. The block is one whole
      # attempt: it issues the request, checks the status, and (for a
      # non-streaming request) reads the body. It runs inside
      # `map_request_errors`, so a transport failure at any point of the attempt
      # arrives here as {ConnectionError} or {TimeoutError}, and an error status
      # as the mapped {APIError}. When the attempts stop, the last error is
      # re-raised unchanged.
      #
      # For a stream, the block ends once the response status has been
      # checked; the body is read later, outside this loop, so a failure
      # mid-stream is never retried (mid-stream recovery belongs to the caller).
      #
      # @param verb [Symbol] The HTTP method (`:get`, `:post`, `:patch`,
      #     `:delete`), which decides whether a transport failure is retryable.
      # @param headers [Hash, nil] The extra request headers; an
      #     `Idempotency-Key` among them makes a POST safe to repeat.
      # @yield One request attempt.
      # @return [Object] The value of the first successful attempt.
      #
      def with_retries(verb, headers = nil, &)
        retries = 0
        begin
          map_request_errors(&)
        rescue APIError, ConnectionError, TimeoutError => e
          delay = retry_delay(e, verb, headers, retries)
          raise if delay.nil?
          @sleeper.call(delay)
          retries += 1
          retry
        end
      end

      ##
      # Decide whether a failed attempt is retried, and after how long.
      #
      # A `429` or `503` means the server refused the request before admitting
      # it, so it is retried for any request, unless the response says
      # `x-should-retry: false`. A transport failure is ambiguous (the request
      # may have run), so it is retried only when the request is safe to
      # repeat. Everything else is final.
      #
      # @param error [Error] The error the attempt raised.
      # @param verb [Symbol] The HTTP method.
      # @param headers [Hash, nil] The extra request headers.
      # @param retries [Integer] How many retries have already been made.
      # @return [Float, nil] The delay in seconds before the next attempt, or
      #     `nil` to raise the error now.
      #
      def retry_delay(error, verb, headers, retries)
        return nil if retries >= @config.max_retries.to_i
        if error.is_a?(APIError)
          return nil if error.headers["x-should-retry"].to_s.strip.casecmp?("false")
          return nil unless [429, 503].include?(error.status)
          retry_after = error.retry_after
          return (retry_after <= MAX_RETRY_AFTER ? retry_after : nil) if retry_after
        else
          return nil unless safe_to_repeat?(verb, headers)
        end
        backoff_delay(retries)
      end

      ##
      # Whether a request may be repeated after a transport failure, when it
      # may or may not have reached the server: a GET, DELETE, or PATCH, or a
      # POST that carries an `Idempotency-Key` header (so the server replays
      # rather than re-runs it).
      #
      # @param verb [Symbol] The HTTP method.
      # @param headers [Hash, nil] The extra request headers.
      # @return [boolean]
      #
      def safe_to_repeat?(verb, headers)
        return true unless verb == :post
        return false if headers.nil?
        headers.any? { |name, value| name.to_s.casecmp?("Idempotency-Key") && !value.nil? }
      end

      ##
      # The exponential backoff delay for a retry made without a server
      # `Retry-After`: `INITIAL_RETRY_DELAY` doubled per prior retry, capped at
      # `MAX_RETRY_DELAY`, times a jitter factor in `[0.75, 1.0]`.
      #
      # @param retries [Integer] How many retries have already been made.
      # @return [Float] The delay in seconds.
      #
      def backoff_delay(retries)
        [INITIAL_RETRY_DELAY * (2**retries), MAX_RETRY_DELAY].min * ::Kernel.rand(0.75..1.0)
      end

      ##
      # Return a stream response, unread, when its status is a success, or
      # raise the status-mapped {APIError} for it.
      #
      # @param response [HTTP::Response] The stream response.
      # @return [HTTP::Response] The same response.
      # @raise [APIError] If the status is not a success.
      #
      def check_stream_status(response)
        return response if response.status.success?
        raise APIError.from_response(status: response.code, body: response.body.to_s,
                                     headers: normalize_headers(response.headers))
      end

      ##
      # Wrap a streaming response body so transport-level failures hit while
      # reading it are mapped to the {Error} hierarchy.
      #
      # The body is read lazily, chunk by chunk, *after* {#stream_post} has
      # returned — so a socket or read-timeout failure mid-stream happens
      # outside `map_request_errors`'s rescue and would otherwise surface as the raw
      # `http`-gem exception. Iterating the returned enumerator re-reads the
      # body inside `map_request_errors`, so the same {TimeoutError}/{ConnectionError}
      # mapping applies. Chunks delivered before the failure are still yielded;
      # the exception is raised when the failing read is reached. Keeps {Stream}
      # HTTP-agnostic — it only ever sees mapped errors.
      #
      # The stream's dedicated connection is closed when iteration ends for any
      # reason (the body is fully read, a read fails, or the consumer stops
      # early with `break`) rather than lingering until garbage collection.
      #
      # @param body [#each] The live response body, yielding String chunks.
      # @return [Enumerator] The same chunks, with mid-stream failures mapped.
      #
      def map_stream_errors(body)
        ::Enumerator.new do |yielder|
          map_request_errors { body.each { |chunk| yielder << chunk } }
        ensure
          body.connection&.close if body.respond_to?(:connection)
        end
      end

      ##
      # Run an HTTP request attempt (or a stream body read), translating the
      # `http` gem's transport-level failures into the client's {Error}
      # hierarchy.
      #
      # @yield The block that issues the request or reads the body.
      # @return [Object] The value of the block.
      # @raise [TimeoutError] On an open or read timeout.
      # @raise [ConnectionError] On a socket, DNS, or TLS failure.
      #
      def map_request_errors
        yield
      rescue ::HTTP::TimeoutError => e
        raise TimeoutError, e.message
      rescue ::HTTP::ConnectionError => e
        raise ConnectionError, e.message
      end

      ##
      # The persistent `http` session for this transport, built once and reused
      # across requests so its keep-alive connection is shared. The session
      # carries the default headers (auth, `Accept`) and the configured
      # timeouts, and reuses an idle connection for up to the configured
      # keep-alive timeout before reopening it; per-request headers are merged
      # over the defaults at the call site via the request's `headers:` option.
      # Scoped to (and pinned to the origin of) this transport instance; not
      # thread-safe. Used for every request except streams (see
      # {#stream_client}).
      #
      # @return [HTTP::Session] The persistent, auth- and timeout-configured
      #     session.
      #
      def session
        @session ||= configure_client(::HTTP.persistent(@config.base_url, timeout: @config.keep_alive_timeout))
      end

      ##
      # A fresh, non-persistent `http` client for a single stream, carrying the
      # same default headers and timeouts as {#session}. Built anew for every
      # stream so that a stream never holds the persistent session's
      # connection: requests made while the stream body is still unread go out
      # on the session without first having to drain the stream (see the class
      # docs).
      #
      # @return [HTTP::Session] A non-persistent, auth- and timeout-configured
      #     client.
      #
      def stream_client
        configure_client(::HTTP)
      end

      ##
      # Apply the default headers and the configured timeouts to an `http`
      # client.
      #
      # @param client [HTTP::Chainable] The client (or the `HTTP` module
      #     itself) to configure.
      # @return [HTTP::Session] The configured client.
      #
      def configure_client(client)
        result = client.headers(default_headers)
        # Pass only the timeouts that are set: the `http` gem rejects a nil
        # value for any operation rather than treating it as "no limit".
        timeouts = {read: @config.read_timeout, connect: @config.open_timeout,
                    write: @config.write_timeout}.compact
        result = result.timeout(timeouts) unless timeouts.empty?
        result
      end

      ##
      # Normalize response headers to a plain Hash keyed by downcased name,
      # keeping the layers above {Transport} free of the `http` gem's header
      # type. Repeated headers collapse to their first value.
      #
      # @param headers [#to_h] The response headers.
      # @return [Hash{String=>String}]
      #
      def normalize_headers(headers)
        headers.to_h.each_with_object({}) do |(name, value), result|
          result[name.to_s.downcase] = value.is_a?(::Array) ? value.first : value
        end
      end

      ##
      # @return [Hash] The headers sent on every request.
      #
      def default_headers
        headers = {"Accept" => "application/json"}
        headers["Authorization"] = "Bearer #{@config.api_key}" if @config.api_key
        headers
      end

      ##
      # @param path [String] A request path.
      # @return [String] The fully-qualified request URL.
      #
      def url_for(path)
        "#{@config.base_url.chomp('/')}#{path}"
      end

      ##
      # Parse a successful response or raise on a non-2xx status.
      #
      # @param response [HTTP::Response]
      # @return [Hash] The parsed JSON body.
      #
      def handle(response)
        body = response.body.to_s
        unless response.status.success?
          raise APIError.from_response(status: response.code, body: body,
                                       headers: normalize_headers(response.headers))
        end
        body.empty? ? {} : Util.parse_json(body)
      end
    end
  end
end
