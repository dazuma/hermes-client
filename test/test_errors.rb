# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::APIError do
  api_error = ::HermesAgent::Client::APIError
  errors = ::HermesAgent::Client

  let(:auth_error_body) do
    '{"error":{"message":"Invalid gateway API key (API_SERVER_KEY)",' \
      '"type":"gateway_auth_error","code":"gateway_auth_failed"}}'
  end

  describe "hierarchy" do
    it "roots every error at Error < StandardError" do
      assert_operator(errors::Error, :<, ::StandardError)
    end

    it "places transport-level failures directly under Error, not APIError" do
      assert_operator(errors::ConnectionError, :<, errors::Error)
      assert_operator(errors::TimeoutError, :<, errors::Error)
      refute_operator(errors::ConnectionError, :<, api_error)
      refute_operator(errors::TimeoutError, :<, api_error)
    end

    it "places status-specific errors under APIError" do
      [errors::BadRequestError, errors::AuthenticationError, errors::PermissionError,
       errors::NotFoundError, errors::ConflictError, errors::RateLimitError,
       errors::ServerError].each do |klass|
        assert_operator(klass, :<, api_error)
      end
    end

    it "places MalformedResponseError directly under Error, not APIError" do
      assert_operator(errors::MalformedResponseError, :<, errors::Error)
      refute_operator(errors::MalformedResponseError, :<, api_error)
    end
  end

  describe "MalformedResponseError" do
    it "carries the unparseable body" do
      error = errors::MalformedResponseError.new("Invalid JSON in response body", body: "not json{")
      assert_equal("Invalid JSON in response body", error.message)
      assert_equal("not json{", error.body)
    end
  end

  describe ".from_response" do
    it "maps status codes to the matching subclass" do
      mapping = {
        400 => errors::BadRequestError,
        413 => errors::BadRequestError,
        422 => errors::BadRequestError,
        401 => errors::AuthenticationError,
        403 => errors::PermissionError,
        404 => errors::NotFoundError,
        409 => errors::ConflictError,
        429 => errors::RateLimitError,
        500 => errors::ServerError,
        503 => errors::ServerError,
        418 => api_error,
      }
      mapping.each do |status, klass|
        error = api_error.from_response(status: status, body: "")
        assert_instance_of(klass, error)
      end
    end

    it "parses an OpenAI-style structured error body (the v0.23 401 envelope)" do
      error = api_error.from_response(status: 401, body: auth_error_body)
      assert_instance_of(errors::AuthenticationError, error)
      assert_equal("Invalid gateway API key (API_SERVER_KEY)", error.message)
      assert_equal("gateway_auth_failed", error.error["code"])
      assert_equal("gateway_auth_error", error.error["type"])
    end

    it "tolerates a structured error body with no param key" do
      error = api_error.from_response(status: 401, body: auth_error_body)
      refute(error.error.key?("param"))
      assert_nil(error.error["param"])
    end

    it "extracts the message from a flat string error body (jobs business errors)" do
      error = api_error.from_response(status: 404, body: '{"error":"Job not found"}')
      assert_instance_of(errors::NotFoundError, error)
      assert_equal("Job not found", error.message)
    end

    it "exposes nil #error for a flat string error body" do
      error = api_error.from_response(status: 404, body: '{"error":"Job not found"}')
      assert_nil(error.error)
    end

    it "extracts the message from a flat string error on a jobs schedule 500" do
      body = '{"error":"Invalid schedule \'nope\'. Use:\n  - Duration: \'30m\'"}'
      error = api_error.from_response(status: 500, body: body)
      assert_instance_of(errors::ServerError, error)
      assert_match(/Invalid schedule/, error.message)
    end

    it "tolerates a non-JSON router-level error body" do
      error = api_error.from_response(status: 404, body: "404: Not Found")
      assert_instance_of(errors::NotFoundError, error)
      assert_nil(error.error)
      assert_equal("404: Not Found", error.body)
      refute_empty(error.message)
    end

    it "exposes nil #error for JSON that lacks an error object" do
      error = api_error.from_response(status: 400, body: '{"detail":"nope"}')
      assert_nil(error.error)
    end

    it "retains status, body, and headers" do
      error = api_error.from_response(status: 429, body: "slow down",
                                      headers: {"retry-after" => "5"})
      assert_equal(429, error.status)
      assert_equal("slow down", error.body)
      assert_equal("5", error.headers["retry-after"])
    end
  end

  describe "#retry_after" do
    def error_with_retry_after(value)
      headers = value.nil? ? {} : {"retry-after" => value}
      ::HermesAgent::Client::APIError.from_response(status: 503, body: "{}", headers: headers)
    end

    it "parses an integer-seconds Retry-After as a Float" do
      assert_equal(1.0, error_with_retry_after("1").retry_after)
      assert_instance_of(::Float, error_with_retry_after("1").retry_after)
    end

    it "parses a fractional-seconds Retry-After" do
      assert_equal(1.5, error_with_retry_after("1.5").retry_after)
    end

    it "parses a zero Retry-After" do
      assert_equal(0.0, error_with_retry_after("0").retry_after)
    end

    it "returns nil when the header is absent" do
      assert_nil(error_with_retry_after(nil).retry_after)
    end

    it "returns nil for an HTTP-date Retry-After" do
      assert_nil(error_with_retry_after("Wed, 21 Oct 2015 07:28:00 GMT").retry_after)
    end

    it "returns nil for a negative or garbage Retry-After" do
      assert_nil(error_with_retry_after("-1").retry_after)
      assert_nil(error_with_retry_after("soon").retry_after)
      assert_nil(error_with_retry_after("").retry_after)
    end
  end

  describe "#code" do
    it "returns the code from a nested envelope that carries one" do
      body = '{"error":{"message":"stale_generation","type":"invalid_request_error",' \
             '"code":"stale_generation"}}'
      error = api_error.from_response(status: 409, body: body)
      assert_equal("stale_generation", error.code)
    end

    it "returns nil for a nested envelope with a null code" do
      body = '{"error":{"message":"Response not found: resp_x","type":"invalid_request_error",' \
             '"param":null,"code":null}}'
      error = api_error.from_response(status: 404, body: body)
      assert_nil(error.code)
    end

    it "returns nil for a nested envelope without a code" do
      body = '{"error":{"message":"Response not found: resp_x","type":"invalid_request_error"}}'
      error = api_error.from_response(status: 404, body: body)
      assert_nil(error.code)
    end

    it "returns nil for a flat jobs envelope" do
      error = api_error.from_response(status: 404, body: '{"error":"Job not found"}')
      assert_nil(error.code)
    end

    it "returns nil for a non-JSON body" do
      error = api_error.from_response(status: 404, body: "404: Not Found")
      assert_nil(error.code)
    end
  end
end
