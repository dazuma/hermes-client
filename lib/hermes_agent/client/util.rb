# frozen_string_literal: true

require "json"

require "hermes_agent/client/errors"

module HermesAgent
  class Client
    ##
    # Internal helpers shared across the client's layers. Not part of the
    # public API.
    #
    # @private
    module Util
      ##
      # The downcased response-header name carrying the session id.
      #
      SESSION_ID_HEADER = "x-hermes-session-id"

      ##
      # The downcased response-header name carrying the session key.
      #
      SESSION_KEY_HEADER = "x-hermes-session-key"

      ##
      # Extract the session-continuity values from a normalized (downcased-key)
      # response-header hash into the keyword form the session-bearing entities
      # ({Entities::ChatCompletion}, {Entities::Response}) accept. Either value
      # is `nil` when the corresponding header is absent.
      #
      # @param headers [Hash{String=>String}] Response headers, keyed by
      #     downcased name (as produced by {Transport}).
      # @return [Hash{Symbol=>(String, nil)}] `{session_id:, session_key:}`.
      #
      def self.session_headers(headers)
        {session_id: headers[SESSION_ID_HEADER], session_key: headers[SESSION_KEY_HEADER]}
      end

      ##
      # Build the optional request headers a create call can send: the
      # session-continuity headers and the idempotency key. Each header is
      # included only when its value is non-nil, so the result is nil-free (and
      # empty when nothing is given).
      #
      # @param session_id [String, nil] Sent as `X-Hermes-Session-ID`.
      # @param session_key [String, nil] Sent as `X-Hermes-Session-Key`.
      # @param idempotency_key [String, nil] Sent as `Idempotency-Key`.
      # @return [Hash{String=>String}]
      #
      def self.request_headers(session_id: nil, session_key: nil, idempotency_key: nil)
        {
          "X-Hermes-Session-ID" => session_id,
          "X-Hermes-Session-Key" => session_key,
          "Idempotency-Key" => idempotency_key,
        }.compact
      end

      ##
      # Parse JSON from a payload the client expected to be JSON, mapping a
      # parse failure to {MalformedResponseError} so a raw `JSON::ParserError`
      # never leaks out. Shared by the non-streaming ({Transport#handle}) and
      # streaming ({Stream#dispatch}) paths so the two behave identically.
      #
      # @param text [String] The raw text to parse.
      # @return [Object] The parsed JSON value.
      # @raise [MalformedResponseError] If the text is not valid JSON.
      #
      def self.parse_json(text)
        ::JSON.parse(text)
      rescue ::JSON::ParserError
        raise MalformedResponseError.new("Invalid JSON in response body", body: text)
      end
    end
  end
end
