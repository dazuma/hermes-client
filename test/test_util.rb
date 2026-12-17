# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Util do
  describe ".parse_json" do
    it "parses valid JSON" do
      assert_equal({"a" => 1}, ::HermesAgent::Client::Util.parse_json('{"a":1}'))
    end

    it "raises MalformedResponseError carrying the text on invalid JSON" do
      error = assert_raises(::HermesAgent::Client::MalformedResponseError) do
        ::HermesAgent::Client::Util.parse_json("not json{")
      end
      assert_equal("not json{", error.body)
    end
  end

  describe ".request_headers" do
    it "names each given value's request header" do
      headers = ::HermesAgent::Client::Util.request_headers(
        session_id: "sid-1", session_key: "skey-1", idempotency_key: "abc-123"
      )
      assert_equal(
        {"X-Hermes-Session-ID" => "sid-1", "X-Hermes-Session-Key" => "skey-1", "Idempotency-Key" => "abc-123"},
        headers
      )
    end

    it "omits nil values, returning an empty hash when none is given" do
      assert_equal({"X-Hermes-Session-Key" => "k"}, ::HermesAgent::Client::Util.request_headers(session_key: "k"))
      assert_equal({}, ::HermesAgent::Client::Util.request_headers)
    end
  end
end
