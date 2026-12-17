# frozen_string_literal: true

require "helper"
require "socket"
require "timeout"
require "webmock"

describe ::HermesAgent::Client::Transport do
  include ::WebMock::API

  # Confine WebMock to this file so it does not interfere with the integration
  # gateway, which makes real localhost requests.
  before do
    ::WebMock.enable!
    ::WebMock.disable_net_connect!
  end

  after do
    ::WebMock.reset!
    ::WebMock.disable!
  end

  let(:auth_error_body) do
    '{"error":{"message":"Invalid gateway API key (API_SERVER_KEY)",' \
      '"type":"gateway_auth_error","code":"gateway_auth_failed"}}'
  end

  # The delays the transport asked to sleep for. Every transport built by the
  # helper records into this instead of sleeping, so no test sleeps for real.
  let(:sleeps) { [] }

  def transport(sleeper: ->(seconds) { sleeps << seconds }, **)
    ::HermesAgent::Client::Transport.new(::HermesAgent::Client::Configuration.new(**), sleeper: sleeper)
  end

  it "parses a JSON response body" do
    stub_request(:get, "https://example.test/health")
      .to_return(status: 200, body: '{"status":"ok"}')
    result = transport(base_url: "https://example.test").get("/health")
    assert_equal({"status" => "ok"}, result)
  end

  it "returns an empty hash for an empty body" do
    stub_request(:get, "https://example.test/health").to_return(status: 200, body: "")
    assert_equal({}, transport(base_url: "https://example.test").get("/health"))
  end

  it "maps a malformed JSON body on a successful response to MalformedResponseError" do
    stub_request(:get, "https://example.test/health").to_return(status: 200, body: "not json{")
    error = assert_raises(::HermesAgent::Client::MalformedResponseError) do
      transport(base_url: "https://example.test").get("/health")
    end
    assert_equal("not json{", error.body)
  end

  it "sends a bearer Authorization header when an api_key is set" do
    stub = stub_request(:get, "https://example.test/health")
           .with(headers: {"Authorization" => "Bearer secret"})
           .to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test", api_key: "secret").get("/health")
    assert_requested(stub)
  end

  it "omits the Authorization header when no api_key is set" do
    stub_request(:get, "https://example.test/health").to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test", api_key: nil).get("/health")
    assert_requested(:get, "https://example.test/health") do |req|
      assert_nil(req.headers["Authorization"])
    end
  end

  it "posts a JSON body and parses the JSON response into a Result body" do
    stub = stub_request(:post, "https://example.test/v1/chat/completions")
           .with(headers: {"Content-Type" => %r{application/json}}, body: '{"messages":[]}')
           .to_return(status: 200, body: '{"object":"chat.completion"}')
    result = transport(base_url: "https://example.test").post("/v1/chat/completions", {messages: []})
    assert_equal({"object" => "chat.completion"}, result.body)
    assert_requested(stub)
  end

  it "exposes response headers (downcased keys) on the post Result" do
    stub_request(:post, "https://example.test/v1/chat/completions")
      .to_return(status: 200, body: "{}",
                 headers: {"X-Hermes-Session-ID" => "sid-1", "X-Hermes-Session-Key" => "skey-1"})
    result = transport(base_url: "https://example.test").post("/v1/chat/completions", {messages: []})
    assert_equal("sid-1", result.headers["x-hermes-session-id"])
    assert_equal("skey-1", result.headers["x-hermes-session-key"])
  end

  it "sends request headers passed to post" do
    stub = stub_request(:post, "https://example.test/v1/chat/completions")
           .with(headers: {"X-Hermes-Session-ID" => "sid-1", "X-Hermes-Session-Key" => "skey-1"})
           .to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test").post(
      "/v1/chat/completions", {messages: []},
      headers: {"X-Hermes-Session-ID" => "sid-1", "X-Hermes-Session-Key" => "skey-1"}
    )
    assert_requested(stub)
  end

  it "sends the bearer Authorization header on a post" do
    stub = stub_request(:post, "https://example.test/v1/chat/completions")
           .with(headers: {"Authorization" => "Bearer secret"})
           .to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test", api_key: "secret").post("/v1/chat/completions", {messages: []})
    assert_requested(stub)
  end

  it "maps a post error response to the status-mapped APIError" do
    stub_request(:post, "https://example.test/v1/chat/completions").to_return(status: 401, body: auth_error_body)
    error = assert_raises(::HermesAgent::Client::AuthenticationError) do
      transport(base_url: "https://example.test").post("/v1/chat/completions", {messages: []})
    end
    assert_equal("Invalid gateway API key (API_SERVER_KEY)", error.message)
  end

  it "stream_post returns a Result whose body yields the response chunks" do
    stub_request(:post, "https://example.test/v1/chat/completions")
      .to_return(status: 200, body: "data: {\"n\":1}\n\n")
    result = transport(base_url: "https://example.test").stream_post("/v1/chat/completions", {messages: []})
    assert_equal("data: {\"n\":1}\n\n", result.body.to_a.join)
  end

  it "exposes response headers on the stream_post Result" do
    stub_request(:post, "https://example.test/v1/chat/completions")
      .to_return(status: 200, body: "data: {}\n\n", headers: {"X-Hermes-Session-ID" => "sid-1"})
    result = transport(base_url: "https://example.test").stream_post("/v1/chat/completions", {messages: []})
    assert_equal("sid-1", result.headers["x-hermes-session-id"])
  end

  it "stream_post raises a status-mapped APIError before streaming on an error response" do
    stub_request(:post, "https://example.test/v1/chat/completions")
      .to_return(status: 401, body: auth_error_body)
    assert_raises(::HermesAgent::Client::AuthenticationError) do
      transport(base_url: "https://example.test").stream_post("/v1/chat/completions", {messages: []})
    end
  end

  it "issues a DELETE and parses the JSON response" do
    stub = stub_request(:delete, "https://example.test/v1/responses/resp_1")
           .to_return(status: 200, body: '{"id":"resp_1","object":"response","deleted":true}')
    result = transport(base_url: "https://example.test").delete("/v1/responses/resp_1")
    assert_equal({"id" => "resp_1", "object" => "response", "deleted" => true}, result)
    assert_requested(stub)
  end

  it "sends the bearer Authorization header on a delete" do
    stub = stub_request(:delete, "https://example.test/v1/responses/resp_1")
           .with(headers: {"Authorization" => "Bearer secret"})
           .to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test", api_key: "secret").delete("/v1/responses/resp_1")
    assert_requested(stub)
  end

  it "maps a delete error response to the status-mapped APIError" do
    body = '{"error":{"message":"Response not found: resp_x","type":"invalid_request_error"}}'
    stub_request(:delete, "https://example.test/v1/responses/resp_x").to_return(status: 404, body: body)
    error = assert_raises(::HermesAgent::Client::NotFoundError) do
      transport(base_url: "https://example.test").delete("/v1/responses/resp_x")
    end
    assert_equal("Response not found: resp_x", error.message)
  end

  it "issues a PATCH with a JSON body and parses the JSON response into the bare body" do
    stub = stub_request(:patch, "https://example.test/api/jobs/0ec925dc7192")
           .with(headers: {"Content-Type" => %r{application/json}}, body: '{"name":"renamed"}')
           .to_return(status: 200, body: '{"job":{"id":"0ec925dc7192","name":"renamed"}}')
    result = transport(base_url: "https://example.test").patch("/api/jobs/0ec925dc7192", {name: "renamed"})
    assert_equal({"job" => {"id" => "0ec925dc7192", "name" => "renamed"}}, result)
    assert_requested(stub)
  end

  it "sends the bearer Authorization header on a patch" do
    stub = stub_request(:patch, "https://example.test/api/jobs/0ec925dc7192")
           .with(headers: {"Authorization" => "Bearer secret"})
           .to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test", api_key: "secret").patch("/api/jobs/0ec925dc7192", {name: "x"})
    assert_requested(stub)
  end

  it "maps a patch error response to the status-mapped APIError" do
    stub_request(:patch, "https://example.test/api/jobs/x").to_return(status: 401, body: auth_error_body)
    error = assert_raises(::HermesAgent::Client::AuthenticationError) do
      transport(base_url: "https://example.test").patch("/api/jobs/x", {name: "x"})
    end
    assert_equal("Invalid gateway API key (API_SERVER_KEY)", error.message)
  end

  # Build a transport whose HTTP client returns a successful (200) response
  # whose body yields the given chunks and then, if raise_error is given,
  # raises it mid-iteration (simulating a socket/timeout failure that occurs
  # only once the live body is being read, after the request has returned).
  def streaming_transport(chunks, raise_error: nil, requests: [])
    body = Object.new
    body.define_singleton_method(:each) do |&blk|
      chunks.each { |chunk| blk.call(chunk) }
      raise raise_error if raise_error
    end
    status = Object.new
    status.define_singleton_method(:success?) { true }
    response = Object.new
    response.define_singleton_method(:status) { status }
    response.define_singleton_method(:body) { body }
    response.define_singleton_method(:headers) { {} }
    http_session = Object.new
    http_session.define_singleton_method(:post) do |*args, **_kwargs|
      requests << args
      response
    end
    result = transport(base_url: "https://example.test")
    result.define_singleton_method(:stream_client) { http_session }
    result
  end

  it "maps a mid-stream read timeout to TimeoutError" do
    tr = streaming_transport(["data: {}\n\n"], raise_error: ::HTTP::TimeoutError.new("read timed out"))
    stream = tr.stream_post("/v1/responses", {}).body
    assert_raises(::HermesAgent::Client::TimeoutError) { stream.each { |_chunk| nil } }
  end

  it "maps a mid-stream connection failure to ConnectionError" do
    tr = streaming_transport([], raise_error: ::HTTP::ConnectionError.new("body ended prematurely"))
    stream = tr.stream_post("/v1/responses", {}).body
    assert_raises(::HermesAgent::Client::ConnectionError) { stream.each { |_chunk| nil } }
  end

  it "yields the chunks received before a mid-stream failure" do
    tr = streaming_transport(["a", "b"], raise_error: ::HTTP::TimeoutError.new("boom"))
    stream = tr.stream_post("/v1/responses", {}).body
    received = []
    assert_raises(::HermesAgent::Client::TimeoutError) do
      stream.each { |chunk| received << chunk }
    end
    assert_equal(["a", "b"], received)
  end

  it "joins base_url and path without a doubled slash" do
    stub = stub_request(:get, "https://example.test/health").to_return(status: 200, body: "{}")
    transport(base_url: "https://example.test/").get("/health")
    assert_requested(stub)
  end

  it "raises a status-mapped APIError carrying the status and body" do
    stub_request(:get, "https://example.test/health")
      .to_return(status: 503, body: "down for maintenance")
    error = assert_raises(::HermesAgent::Client::ServerError) do
      transport(base_url: "https://example.test", max_retries: 0).get("/health")
    end
    assert_equal(503, error.status)
    assert_equal("down for maintenance", error.body)
  end

  it "parses a structured error payload onto the raised error" do
    stub_request(:get, "https://example.test/health").to_return(status: 401, body: auth_error_body)
    error = assert_raises(::HermesAgent::Client::AuthenticationError) do
      transport(base_url: "https://example.test").get("/health")
    end
    assert_equal("Invalid gateway API key (API_SERVER_KEY)", error.message)
    assert_equal("gateway_auth_failed", error.error["code"])
  end

  it "normalizes error-response headers to downcased keys (matching the success path)" do
    stub_request(:get, "https://example.test/health")
      .to_return(status: 429, body: "{}", headers: {"Retry-After" => "30"})
    error = assert_raises(::HermesAgent::Client::RateLimitError) do
      transport(base_url: "https://example.test", max_retries: 0).get("/health")
    end
    assert_equal("30", error.headers["retry-after"])
  end

  it "normalizes error-response headers raised from stream_post" do
    stub_request(:post, "https://example.test/v1/chat/completions")
      .to_return(status: 429, body: "{}", headers: {"Retry-After" => "30"})
    error = assert_raises(::HermesAgent::Client::RateLimitError) do
      transport(base_url: "https://example.test", max_retries: 0).stream_post("/v1/chat/completions", {messages: []})
    end
    assert_equal("30", error.headers["retry-after"])
  end

  it "normalizes error-response headers raised from stream_get" do
    stub_request(:get, "https://example.test/v1/runs/run_1/events")
      .to_return(status: 429, body: "{}", headers: {"Retry-After" => "30"})
    error = assert_raises(::HermesAgent::Client::RateLimitError) do
      transport(base_url: "https://example.test", max_retries: 0).stream_get("/v1/runs/run_1/events")
    end
    assert_equal("30", error.headers["retry-after"])
  end

  it "maps an HTTP timeout to TimeoutError" do
    stub_request(:get, "https://example.test/health").to_raise(::HTTP::TimeoutError)
    assert_raises(::HermesAgent::Client::TimeoutError) do
      transport(base_url: "https://example.test", max_retries: 0).get("/health")
    end
  end

  it "maps a connection failure to ConnectionError" do
    stub_request(:get, "https://example.test/health").to_raise(::HTTP::ConnectionError)
    assert_raises(::HermesAgent::Client::ConnectionError) do
      transport(base_url: "https://example.test", max_retries: 0).get("/health")
    end
  end

  it "scopes a single persistent session to the transport and reuses it across requests" do
    stub_request(:get, "https://example.test/health").to_return(status: 200, body: "{}")
    tr = transport(base_url: "https://example.test")
    tr.get("/health")
    tr.get("/health")
    session = tr.send(:session)
    assert(session.persistent?, "expected the transport to use a persistent session")
    assert_same(session, tr.send(:session), "expected the session to be memoized (reused)")
  end

  it "scopes the persistent connection to the transport's origin" do
    tr = transport(base_url: "https://example.test")
    assert(tr.send(:session).persistent?)
    # A second transport gets its own session, so connections are not shared.
    refute_same(tr.send(:session), transport(base_url: "https://example.test").send(:session))
  end

  it "applies the configured keep-alive timeout to the persistent session" do
    tr = transport(base_url: "https://example.test", keep_alive_timeout: 42)
    assert_equal(42, tr.send(:session).send(:default_options).keep_alive_timeout)
  end

  it "applies the configured read, write, and connect timeouts to the persistent session" do
    tr = transport(base_url: "https://example.test", read_timeout: 30, write_timeout: 10, open_timeout: 5)
    options = tr.send(:session).send(:default_options).timeout_options
    assert_equal(30, options[:read_timeout])
    assert_equal(10, options[:write_timeout])
    assert_equal(5, options[:connect_timeout])
  end

  it "applies the write timeout even when read and connect timeouts are unset" do
    tr = transport(base_url: "https://example.test", write_timeout: 10)
    assert_equal(10, tr.send(:session).send(:default_options).timeout_options[:write_timeout])
  end

  it "builds a session with only the read timeout set (no nil passed to the http gem)" do
    tr = transport(base_url: "https://example.test", read_timeout: 30)
    options = tr.send(:session).send(:default_options).timeout_options
    assert_equal({read_timeout: 30}, options)
  end

  it "opens a fresh connection and recovers after a broken one" do
    stub_request(:get, "https://example.test/health")
      .to_raise(::HTTP::ConnectionError).then
      .to_return(status: 200, body: '{"status":"ok"}')
    tr = transport(base_url: "https://example.test", max_retries: 0)
    assert_raises(::HermesAgent::Client::ConnectionError) { tr.get("/health") }
    assert_equal({"status" => "ok"}, tr.get("/health"))
  end

  # Run a tiny real HTTP/1.1 server on a random localhost port. `/stream`
  # answers with a chunked SSE body that sends one event and then stays open
  # (no Content-Length, no terminating chunk) until the test releases it;
  # every other path answers a small keep-alive JSON body. Yields the base URL.
  # WebMock is disabled for the duration so the transport makes real requests.
  def with_held_stream_server
    ::WebMock.disable!
    server = ::TCPServer.new("127.0.0.1", 0)
    release = ::Thread::Queue.new
    handlers = []
    acceptor = ::Thread.new do
      loop { handlers << ::Thread.new(server.accept) { |sock| serve_held_stream(sock, release) } }
    rescue ::IOError, ::SystemCallError
      nil
    end
    yield "http://127.0.0.1:#{server.addr[1]}"
  ensure
    release&.close
    server&.close
    acceptor&.join(1)
    # Keep-alive handlers may still be blocked reading an idle client socket.
    handlers&.each(&:kill)
  end

  def serve_held_stream(sock, release)
    while (request_line = sock.gets)
      headers = {}
      while (line = sock.gets) && line != "\r\n"
        name, value = line.split(":", 2)
        headers[name.downcase] = value.strip
      end
      sock.read(headers["content-length"].to_i) if headers["content-length"]
      if request_line.split[1] == "/stream"
        sock.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n")
        event = "data: {}\n\n"
        sock.write("#{event.bytesize.to_s(16)}\r\n#{event}\r\n")
        release.pop
        sock.write("0\r\n\r\n")
        break
      end
      body = %({"ok":true})
      sock.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{body.bytesize}\r\n\r\n#{body}")
    end
  rescue ::IOError, ::SystemCallError
    nil
  ensure
    sock.close
  end

  it "completes a post issued while a stream_post body is still unread, without reading the stream" do
    with_held_stream_server do |base_url|
      tr = transport(base_url: base_url, read_timeout: 10)
      tr.post("/warmup", {}) # open the persistent session connection first
      stream = tr.stream_post("/stream", {}).body
      result = ::Timeout.timeout(3) { tr.post("/control", {}) }
      assert_equal({"ok" => true}, result.body)
      # The post left the stream unread: its first event is still there to read.
      assert_equal("data: {}\n\n", ::Timeout.timeout(3) { stream.first })
    end
  end

  it "completes a post issued while a stream_get body is still unread" do
    with_held_stream_server do |base_url|
      tr = transport(base_url: base_url, read_timeout: 10)
      tr.stream_get("/stream")
      result = ::Timeout.timeout(3) { tr.post("/control", {}) }
      assert_equal({"ok" => true}, result.body)
    end
  end

  it "opens streams on a dedicated non-persistent client, not the persistent session" do
    stub_request(:post, "https://example.test/v1/responses").to_return(status: 200, body: "data: {}\n\n")
    stub_request(:get, "https://example.test/v1/runs/run_1/events").to_return(status: 200, body: "data: {}\n\n")
    tr = transport(base_url: "https://example.test")
    tr.define_singleton_method(:session) { raise "streams must not use the persistent session" }
    assert_equal("data: {}\n\n", tr.stream_post("/v1/responses", {}).body.to_a.join)
    assert_equal("data: {}\n\n", tr.stream_get("/v1/runs/run_1/events").to_a.join)
  end

  it "builds a fresh non-persistent stream client per stream with the session settings" do
    tr = transport(base_url: "https://example.test", api_key: "secret", read_timeout: 30, open_timeout: 5)
    first = tr.send(:stream_client)
    refute(first.persistent?, "expected the stream client not to be persistent")
    refute_same(first, tr.send(:stream_client), "expected a new client per stream")
    options = first.send(:default_options)
    assert_equal("Bearer secret", options.headers["Authorization"])
    assert_equal({read_timeout: 30, connect_timeout: 5}, options.timeout_options)
  end

  it "closes the stream connection when the consumer stops iterating early" do
    connection = ::Object.new
    connection.define_singleton_method(:close) { @closed = true }
    connection.define_singleton_method(:closed?) { !!@closed }
    body = ::Object.new
    body.define_singleton_method(:each) { |&blk| ["a", "b"].each { |chunk| blk.call(chunk) } }
    body.define_singleton_method(:connection) { connection }
    enum = transport(base_url: "https://example.test").send(:map_stream_errors, body)
    assert_equal("a", enum.first) # Enumerable#first stops iterating after one chunk
    assert(connection.closed?, "expected the abandoned stream connection to be closed")
  end

  describe "automatic retry" do
    let(:base) { "https://example.test" }
    let(:url) { "#{base}/health" }
    let(:post_url) { "#{base}/v1/responses" }

    it "retries a 503 and returns the eventual 200 body, sleeping for Retry-After" do
      stub_request(:get, url)
        .to_return(status: 503, body: "{}", headers: {"Retry-After" => "1"}).then
        .to_return(status: 200, body: %({"status":"ok"}))
      assert_equal({"status" => "ok"}, transport(base_url: base).get("/health"))
      assert_requested(:get, url, times: 2)
      assert_equal([1.0], sleeps)
    end

    it "retries a 429 with Retry-After on a keyless POST" do
      stub_request(:post, post_url)
        .to_return(status: 429, body: "{}", headers: {"Retry-After" => "1"}).then
        .to_return(status: 200, body: %({"id":"resp_1"}))
      result = transport(base_url: base).post("/v1/responses", {input: "hi"})
      assert_equal({"id" => "resp_1"}, result.body)
      assert_requested(:post, post_url, times: 2)
      assert_equal([1.0], sleeps)
    end

    it "raises the last error unchanged once the retries run out" do
      stub_request(:get, url).to_return(status: 503, body: "draining", headers: {"Retry-After" => "1"})
      error = assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: 2).get("/health")
      end
      assert_equal(503, error.status)
      assert_equal("draining", error.body)
      assert_equal("1", error.headers["retry-after"])
      assert_requested(:get, url, times: 3)
      assert_equal([1.0, 1.0], sleeps)
    end

    it "never retries a response carrying x-should-retry: false" do
      stub_request(:get, url)
        .to_return(status: 503, body: "{}", headers: {"X-Should-Retry" => "false", "Retry-After" => "1"})
      assert_raises(::HermesAgent::Client::ServerError) { transport(base_url: base).get("/health") }
      assert_requested(:get, url, times: 1)
      assert_empty(sleeps)
    end

    it "raises at once when Retry-After exceeds the 60 second cap" do
      stub_request(:get, url).to_return(status: 503, body: "{}", headers: {"Retry-After" => "120"})
      assert_raises(::HermesAgent::Client::ServerError) { transport(base_url: base).get("/health") }
      assert_requested(:get, url, times: 1)
      assert_empty(sleeps)
    end

    it "honors a Retry-After of exactly 60 seconds" do
      stub_request(:get, url)
        .to_return(status: 503, body: "{}", headers: {"Retry-After" => "60"}).then
        .to_return(status: 200, body: "{}")
      transport(base_url: base).get("/health")
      assert_equal([60.0], sleeps)
    end

    [500, 502, 400, 404, 409].each do |status|
      it "never retries a #{status}" do
        stub_request(:get, url).to_return(status: status, body: "{}")
        assert_raises(::HermesAgent::Client::APIError) { transport(base_url: base).get("/health") }
        assert_requested(:get, url, times: 1)
        assert_empty(sleeps)
      end
    end

    it "never retries a malformed success body" do
      stub_request(:get, url).to_return(status: 200, body: "not json{")
      assert_raises(::HermesAgent::Client::MalformedResponseError) { transport(base_url: base).get("/health") }
      assert_requested(:get, url, times: 1)
    end

    it "retries a connection error on a GET" do
      stub_request(:get, url).to_raise(::HTTP::ConnectionError).then.to_return(status: 200, body: "{}")
      assert_equal({}, transport(base_url: base).get("/health"))
      assert_requested(:get, url, times: 2)
      assert_equal(1, sleeps.size)
    end

    it "retries a timeout on a GET" do
      stub_request(:get, url).to_timeout.then.to_return(status: 200, body: "{}")
      assert_equal({}, transport(base_url: base).get("/health"))
      assert_requested(:get, url, times: 2)
    end

    it "retries a connection error on a DELETE" do
      stub_request(:delete, "#{base}/v1/responses/r").to_raise(::HTTP::ConnectionError).then
                                                     .to_return(status: 200, body: "{}")
      assert_equal({}, transport(base_url: base).delete("/v1/responses/r"))
    end

    it "retries a connection error on a PATCH" do
      stub_request(:patch, "#{base}/api/jobs/j").to_raise(::HTTP::ConnectionError).then
                                                .to_return(status: 200, body: "{}")
      assert_equal({}, transport(base_url: base).patch("/api/jobs/j", {name: "x"}))
    end

    it "does not retry a connection error on a keyless POST" do
      stub_request(:post, post_url).to_raise(::HTTP::ConnectionError)
      assert_raises(::HermesAgent::Client::ConnectionError) do
        transport(base_url: base).post("/v1/responses", {input: "hi"})
      end
      assert_requested(:post, post_url, times: 1)
      assert_empty(sleeps)
    end

    it "does not retry a timeout on a keyless POST" do
      stub_request(:post, post_url).to_timeout
      assert_raises(::HermesAgent::Client::TimeoutError) do
        transport(base_url: base).post("/v1/responses", {input: "hi"})
      end
      assert_requested(:post, post_url, times: 1)
    end

    it "retries a connection error on a POST carrying an Idempotency-Key" do
      stub_request(:post, post_url).to_raise(::HTTP::ConnectionError).then
                                   .to_return(status: 200, body: %({"id":"resp_1"}))
      result = transport(base_url: base).post("/v1/responses", {input: "hi"},
                                              headers: {"Idempotency-Key" => "k1"})
      assert_equal({"id" => "resp_1"}, result.body)
      assert_requested(:post, post_url, times: 2)
    end

    it "matches the Idempotency-Key header name case-insensitively" do
      stub_request(:post, post_url).to_raise(::HTTP::ConnectionError).then.to_return(status: 200, body: "{}")
      transport(base_url: base).post("/v1/responses", {}, headers: {"idempotency-key" => "k1"})
      assert_requested(:post, post_url, times: 2)
    end

    it "backs off exponentially with jitter when there is no Retry-After" do
      stub_request(:get, url).to_return(status: 503, body: "{}")
      assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: 2).get("/health")
      end
      assert_equal(2, sleeps.size)
      assert_includes(0.375..0.5, sleeps[0])
      assert_includes(0.75..1.0, sleeps[1])
    end

    it "backs off when Retry-After is unparseable" do
      stub_request(:get, url).to_return(status: 503, body: "{}", headers: {"Retry-After" => "soon"})
      assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: 1).get("/health")
      end
      assert_includes(0.375..0.5, sleeps[0])
    end

    it "caps the backoff delay at 8 seconds" do
      stub_request(:get, url).to_return(status: 503, body: "{}")
      assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: 6).get("/health")
      end
      assert_equal(6, sleeps.size)
      assert_includes(6.0..8.0, sleeps[4])
      assert_includes(6.0..8.0, sleeps[5])
    end

    it "does not retry at all with max_retries: 0" do
      stub_request(:get, url).to_return(status: 503, body: "{}", headers: {"Retry-After" => "1"})
      assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: 0).get("/health")
      end
      assert_requested(:get, url, times: 1)
      assert_empty(sleeps)
    end

    it "treats a nil max_retries as no retries" do
      stub_request(:get, url).to_return(status: 503, body: "{}", headers: {"Retry-After" => "1"})
      assert_raises(::HermesAgent::Client::ServerError) do
        transport(base_url: base, max_retries: nil).get("/health")
      end
      assert_requested(:get, url, times: 1)
    end

    # A canned http-gem response whose body raises raise_error when read.
    def response_with_broken_body(code, raise_error)
      status = ::Object.new
      status.define_singleton_method(:success?) { (200..299).cover?(code) }
      body = ::Object.new
      body.define_singleton_method(:to_s) { raise raise_error }
      response = ::Object.new
      response.define_singleton_method(:status) { status }
      response.define_singleton_method(:code) { code }
      response.define_singleton_method(:body) { body }
      response.define_singleton_method(:headers) { {} }
      response
    end

    it "maps and retries a failure while reading a non-streaming response body" do
      broken = response_with_broken_body(200, ::HTTP::ConnectionError.new("reset while reading body"))
      stub_request(:get, url).to_return(status: 200, body: %({"status":"ok"}))
      tr = transport(base_url: base)
      real_session = tr.send(:session)
      calls = 0
      fake_session = ::Object.new
      fake_session.define_singleton_method(:get) do |*args|
        calls += 1
        calls == 1 ? broken : real_session.get(*args)
      end
      tr.define_singleton_method(:session) { fake_session }
      assert_equal({"status" => "ok"}, tr.get("/health"))
      assert_equal(2, calls)
    end

    it "maps a failure while reading a stream's error body" do
      broken = response_with_broken_body(503, ::HTTP::TimeoutError.new("read timed out"))
      fake_client = ::Object.new
      fake_client.define_singleton_method(:post) { |*_args, **_kwargs| broken }
      tr = transport(base_url: base)
      tr.define_singleton_method(:stream_client) { fake_client }
      assert_raises(::HermesAgent::Client::TimeoutError) { tr.stream_post("/v1/responses", {}) }
      assert_empty(sleeps)
    end

    it "retries a stream_post 503 and returns the stream" do
      stub_request(:post, post_url)
        .to_return(status: 503, body: "{}", headers: {"Retry-After" => "1"}).then
        .to_return(status: 200, body: "data: {}\n\n", headers: {"X-Hermes-Session-ID" => "sid-1"})
      result = transport(base_url: base).stream_post("/v1/responses", {})
      assert_equal("data: {}\n\n", result.body.to_a.join)
      assert_equal("sid-1", result.headers["x-hermes-session-id"])
      assert_requested(:post, post_url, times: 2)
      assert_equal([1.0], sleeps)
    end

    it "retries a stream_get 503 and returns the stream" do
      events_url = "#{base}/v1/runs/run_1/events"
      stub_request(:get, events_url)
        .to_return(status: 503, body: "{}", headers: {"Retry-After" => "1"}).then
        .to_return(status: 200, body: "data: {}\n\n")
      assert_equal("data: {}\n\n", transport(base_url: base).stream_get("/v1/runs/run_1/events").to_a.join)
      assert_requested(:get, events_url, times: 2)
    end

    it "retries a connection error before the status on a stream_get" do
      events_url = "#{base}/v1/runs/run_1/events"
      stub_request(:get, events_url).to_raise(::HTTP::ConnectionError).then
                                    .to_return(status: 200, body: "data: {}\n\n")
      assert_equal("data: {}\n\n", transport(base_url: base).stream_get("/v1/runs/run_1/events").to_a.join)
    end

    it "does not retry a connection error on a keyless stream_post" do
      stub_request(:post, post_url).to_raise(::HTTP::ConnectionError)
      assert_raises(::HermesAgent::Client::ConnectionError) do
        transport(base_url: base).stream_post("/v1/responses", {})
      end
      assert_requested(:post, post_url, times: 1)
    end

    it "retries a connection error on a stream_post carrying an Idempotency-Key" do
      stub_request(:post, post_url).to_raise(::HTTP::ConnectionError).then
                                   .to_return(status: 200, body: "data: {}\n\n")
      result = transport(base_url: base).stream_post("/v1/responses", {}, headers: {"Idempotency-Key" => "k1"})
      assert_equal("data: {}\n\n", result.body.to_a.join)
      assert_requested(:post, post_url, times: 2)
    end

    it "does not retry a failure while the stream body is being read" do
      requests = []
      tr = streaming_transport(["a"], raise_error: ::HTTP::ConnectionError.new("dropped"), requests: requests)
      stream = tr.stream_post("/v1/responses", {}, headers: {"Idempotency-Key" => "k1"}).body
      assert_raises(::HermesAgent::Client::ConnectionError) { stream.each { |_chunk| nil } }
      assert_equal(1, requests.size)
      assert_empty(sleeps)
    end
  end
end
