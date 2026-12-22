# frozen_string_literal: true

require "helper"
require "webmock"

describe ::HermesAgent::Client::Entities::SessionChatCompletion do
  let(:payload) do
    {
      "object" => "hermes.session.chat.completion",
      "status" => "completed",
      "session_id" => "wf-research-sc1",
      "message" => {"role" => "assistant", "content" => "ok"},
      "usage" => {"input_tokens" => 15_535, "output_tokens" => 4, "total_tokens" => 15_539},
      "runtime" => {
        "provider" => "", "model" => "", "route_source" => "global",
        "requested" => {"provider" => "", "model" => ""}
      },
    }
  end
  let(:completion) { ::HermesAgent::Client::Entities::SessionChatCompletion.new(payload) }
  let(:empty) { ::HermesAgent::Client::Entities::SessionChatCompletion.new({}) }

  def with_status(status)
    ::HermesAgent::Client::Entities::SessionChatCompletion.new(payload.merge("status" => status))
  end

  it "reads the object, status and session id" do
    assert_equal("hermes.session.chat.completion", completion.object)
    assert_equal("completed", completion.status)
    assert_equal("wf-research-sc1", completion.session_id)
  end

  it "wraps the message" do
    message = completion.message
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatMessage, message)
    assert_equal("assistant", message.role)
    assert_equal("ok", message.content)
  end

  it "reads the text from the message" do
    assert_equal("ok", completion.text)
  end

  it "returns nil message and text without a message" do
    assert_nil(empty.message)
    assert_nil(empty.text)
  end

  it "wraps the usage" do
    usage = completion.usage
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatUsage, usage)
    assert_equal(15_535, usage.input_tokens)
    assert_equal(4, usage.output_tokens)
    assert_equal(15_539, usage.total_tokens)
  end

  it "wraps the runtime in a RunRuntime" do
    runtime = completion.runtime
    assert_instance_of(::HermesAgent::Client::Entities::RunRuntime, runtime)
    assert_equal("", runtime.provider)
    assert_equal("", runtime.model)
    assert_equal("global", runtime.route_source)
  end

  it "returns nil usage and runtime when absent" do
    assert_nil(empty.usage)
    assert_nil(empty.runtime)
  end

  it "reads run_id and error as nil on a sync result" do
    assert_nil(completion.run_id)
    assert_nil(completion.error)
  end

  it "reads run_id and error from an aggregate payload" do
    aggregate = ::HermesAgent::Client::Entities::SessionChatCompletion.new(
      payload.merge("status" => "failed", "run_id" => "run_abc", "error" => "boom")
    )
    assert_equal("run_abc", aggregate.run_id)
    assert_equal("boom", aggregate.error)
  end

  it "answers completed? only for completed" do
    assert_equal(true, with_status("completed").completed?)
    assert_equal(false, with_status("failed").completed?)
    assert_equal(false, empty.completed?)
  end

  it "answers failed? only for failed" do
    assert_equal(true, with_status("failed").failed?)
    assert_equal(false, with_status("completed").failed?)
    assert_equal(false, empty.failed?)
  end

  it "answers incomplete? only for incomplete" do
    assert_equal(true, with_status("incomplete").incomplete?)
    assert_equal(false, with_status("completed").incomplete?)
    assert_equal(false, empty.incomplete?)
  end

  it "answers cancelled? only for cancelled" do
    assert_equal(true, with_status("cancelled").cancelled?)
    assert_equal(false, with_status("completed").cancelled?)
    assert_equal(false, empty.cancelled?)
  end
end

describe ::HermesAgent::Client::Entities::SessionChatMessage do
  it "reads the role and content" do
    message = ::HermesAgent::Client::Entities::SessionChatMessage.new("role" => "assistant", "content" => "hi")
    assert_equal("assistant", message.role)
    assert_equal("hi", message.content)
  end
end

describe ::HermesAgent::Client::Entities::SessionChatUsage do
  it "reads the token counts" do
    usage = ::HermesAgent::Client::Entities::SessionChatUsage.new(
      "input_tokens" => 3, "output_tokens" => 2, "total_tokens" => 5
    )
    assert_equal(3, usage.input_tokens)
    assert_equal(2, usage.output_tokens)
    assert_equal(5, usage.total_tokens)
  end
end

describe "Resources::Sessions#chat" do
  let(:body) do
    {
      "object" => "hermes.session.chat.completion", "status" => "completed", "session_id" => "s1",
      "message" => {"role" => "assistant", "content" => "ok"},
      "usage" => {"input_tokens" => 10, "output_tokens" => 1, "total_tokens" => 11}
    }
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new(body) }
  let(:sessions) { ::HermesAgent::Client::Resources::Sessions.new(transport) }

  it "posts to /api/sessions/{id}/chat" do
    sessions.chat("s1", message: "hello")
    assert_equal("/api/sessions/s1/chat", transport.requested_path)
  end

  it "percent-encodes the id" do
    sessions.chat("a b?c#d%e", message: "hello")
    assert_equal("/api/sessions/a%20b%3Fc%23d%25e/chat", transport.requested_path)
  end

  it "sends only the message when no other keywords are given" do
    sessions.chat("s1", message: "hello")
    assert_equal({message: "hello"}, transport.requested_body)
  end

  it "sends no idempotency or session-key headers" do
    sessions.chat("s1", message: "hello")
    assert_nil(transport.requested_headers)
  end

  it "sends instructions as system_message, and the other keywords" do
    sessions.chat("s1", message: "hello", instructions: "Be brief.", author: {"name" => "Ann"},
                        model: "m", provider: "p", model_options: {"fast" => true})
    expected = {
      message: "hello", system_message: "Be brief.", author: {"name" => "Ann"},
      model: "m", provider: "p", model_options: {"fast" => true}
    }
    assert_equal(expected, transport.requested_body)
  end

  it "passes a content-parts Array through" do
    parts = [{"type" => "text", "text" => "look"}, {"type" => "image_url", "image_url" => {"url" => "data:x"}}]
    sessions.chat("s1", message: parts)
    assert_equal({message: parts}, transport.requested_body)
  end

  it "merges extra fields" do
    sessions.chat("s1", message: "hello", require_model_lock: true)
    assert_equal({message: "hello", require_model_lock: true}, transport.requested_body)
  end

  it "requires message:" do
    assert_raises(::ArgumentError) { sessions.chat("s1") }
  end

  it "has no session_key or idempotency_key keyword" do
    params = sessions.method(:chat).parameters
    refute_includes(params, [:key, :session_key])
    refute_includes(params, [:key, :idempotency_key])
  end

  it "returns a SessionChatCompletion" do
    result = sessions.chat("s1", message: "hello")
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatCompletion, result)
    assert_equal(true, result.completed?)
    assert_equal("ok", result.text)
    assert_equal(11, result.usage.total_tokens)
    assert_nil(result.run_id)
    assert_nil(result.error)
  end
end

describe ::HermesAgent::Client::Entities::SessionChatEvent do
  let(:envelope) { {"session_id" => "s1", "run_id" => "run_abc", "seq" => 3, "ts" => 1_797_529_952.78} }
  let(:runtime) { {"provider" => "", "model" => "", "route_source" => "global"} }

  def event(payload)
    ::HermesAgent::Client::Entities::SessionChatEvent.new(envelope.merge(payload))
  end

  it "reads the event name and envelope" do
    delta = event("event" => "assistant.delta", "message_id" => "msg_1", "delta" => "ok")
    assert_equal("assistant.delta", delta.event)
    assert_equal("s1", delta.session_id)
    assert_equal("run_abc", delta.run_id)
    assert_equal(3, delta.seq)
    assert_in_delta(1_797_529_952.78, delta.ts)
    assert_equal("msg_1", delta.message_id)
    assert_equal("ok", delta.delta)
  end

  it "falls back to message.id for message_id on message.started" do
    started = event("event" => "message.started", "message" => {"id" => "msg_2", "role" => "assistant"})
    assert_equal("msg_2", started.message_id)
  end

  it "returns nil message_id when neither key is present" do
    assert_nil(event("event" => "done").message_id)
    assert_nil(event("event" => "done", "message" => "not a hash").message_id)
  end

  it "reads the assistant.completed content and nilable terminal flags" do
    completed = event("event" => "assistant.completed", "message_id" => "msg_1", "content" => "ok",
                      "completed" => true, "partial" => false, "interrupted" => false,
                      "turn_exit_reason" => "text_response", "pending_steer" => "later")
    assert_equal("ok", completed.content)
    assert_equal(true, completed.completed?)
    assert_equal(false, completed.partial?)
    assert_equal(false, completed.interrupted?)
    assert_equal("text_response", completed.turn_exit_reason)
    assert_equal("later", completed.pending_steer)
  end

  it "returns nil terminal flags on other events" do
    delta = event("event" => "assistant.delta", "delta" => "ok")
    assert_nil(delta.completed?)
    assert_nil(delta.partial?)
    assert_nil(delta.interrupted?)
    assert_nil(delta.turn_exit_reason)
    assert_nil(delta.pending_steer)
  end

  it "reads commentary text and already_streamed?" do
    commentary = event("event" => "assistant.commentary", "text" => "Looking", "already_streamed" => true)
    assert_equal("Looking", commentary.text)
    assert_equal(true, commentary.already_streamed?)
    assert_nil(event("event" => "done").already_streamed?)
  end

  it "reads the tool fields" do
    started = event("event" => "tool.started", "tool_name" => "terminal", "preview" => "date",
                    "args" => {"command" => "date"}, "tool_call_id" => "toolu_015q")
    assert_equal("toolu_015q", started.tool_call_id)
    assert_equal("terminal", started.tool_name)
    assert_equal("date", started.preview)
    assert_equal({"command" => "date"}, started.args)
  end

  it "wraps the run.started user message and runtime" do
    started = event("event" => "run.started", "user_message" => {"role" => "user", "content" => "hi"},
                    "runtime" => runtime)
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatMessage, started.user_message)
    assert_equal("user", started.user_message.role)
    assert_equal("hi", started.user_message.content)
    assert_instance_of(::HermesAgent::Client::Entities::RunRuntime, started.runtime)
    assert_equal("global", started.runtime.route_source)
  end

  it "wraps the run.* messages, usage and runtime" do
    finished = event("event" => "run.completed",
                     "messages" => [{"role" => "assistant", "content" => "ok", "finish_reason" => "stop"}],
                     "usage" => {"input_tokens" => 5, "output_tokens" => 1, "total_tokens" => 6},
                     "runtime" => runtime)
    messages = finished.messages
    assert_equal(1, messages.size)
    assert_instance_of(::HermesAgent::Client::Entities::TranscriptMessage, messages.first)
    assert_equal("ok", messages.first.content)
    assert_equal("stop", messages.first.finish_reason)
    assert_nil(messages.first.id)
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatUsage, finished.usage)
    assert_equal(6, finished.usage.total_tokens)
    assert_instance_of(::HermesAgent::Client::Entities::RunRuntime, finished.runtime)
  end

  it "returns nil for absent nested objects" do
    done = event("event" => "done")
    assert_nil(done.user_message)
    assert_nil(done.messages)
    assert_nil(done.usage)
    assert_nil(done.runtime)
    assert_nil(done.error)
    assert_nil(done.delta)
    assert_nil(done.content)
    assert_nil(done.text)
    assert_nil(done.tool_name)
    assert_nil(done.tool_call_id)
  end

  it "reads the error event's message" do
    assert_equal("boom", event("event" => "error", "message" => "boom").error)
  end

  it "normalizes the approval.request prompt into a RunPrompt" do
    request = event("event" => "approval.request", "execution_generation" => 6, "command" => "rm -rf /tmp/x",
                    "description" => "delete in root path", "request_id" => "279f",
                    "allow_session" => true, "allow_permanent" => true,
                    "created_at" => 1_797_900_000.25, "deadline_at" => 1_797_900_300.25,
                    "choices" => ["once", "session", "always", "deny"], "message_id" => "msg_3")
    prompt = request.prompt
    assert_instance_of(::HermesAgent::Client::Entities::RunPrompt, prompt)
    assert_equal("279f", prompt.prompt_id)
    assert_equal("approval", prompt.kind)
    assert_equal(6, prompt.execution_generation)
    assert_equal("rm -rf /tmp/x", prompt.command)
    assert_equal(1_797_900_000.25, prompt.created_at)
    assert_equal(1_797_900_300.25, prompt.deadline_at)
    assert_equal("msg_3", request.message_id)
  end

  it "returns nil prompt on other events" do
    assert_nil(event("event" => "assistant.delta", "delta" => "x").prompt)
  end
end

describe "Resources::Sessions#stream_chat" do
  # One SSE frame with an event name, the way the server sends session chat.
  def frame(name, payload)
    "event: #{name}\ndata: #{::JSON.generate(payload)}\n\n"
  end

  def env(seq)
    {"session_id" => "s1", "run_id" => "run_abc", "seq" => seq, "ts" => 1.0 + seq}
  end

  let(:runtime) { {"provider" => "", "model" => "", "route_source" => "global"} }
  let(:usage) { {"input_tokens" => 10, "output_tokens" => 2, "total_tokens" => 12} }
  let(:opening) do
    [
      frame("run.started", {"user_message" => {"role" => "user", "content" => "hi"}, "runtime" => runtime}
                           .merge(env(1))),
      frame("message.started", {"message" => {"id" => "msg_1", "role" => "assistant"}}.merge(env(2))),
    ]
  end

  def finish(status, flags = {"completed" => true, "partial" => false, "interrupted" => false})
    [
      frame("assistant.delta", {"message_id" => "msg_1", "delta" => "\n\nok"}.merge(env(3))),
      frame("assistant.completed", {"message_id" => "msg_1", "content" => "ok", "runtime" => runtime}
                                   .merge(flags).merge(env(4))),
      frame("run.#{status}", {"message_id" => "msg_1", "messages" => [{"role" => "assistant", "content" => "ok"}],
                              "usage" => usage, "runtime" => runtime}.merge(flags).merge(env(5))),
      frame("done", env(6)),
    ]
  end

  def sessions_for(chunks, headers = {})
    @transport = ::HermesAgent::Tests::FakeTransport.new({}, chunks, headers)
    ::HermesAgent::Client::Resources::Sessions.new(@transport)
  end

  it "posts to /api/sessions/{id}/chat/stream with a percent-encoded id" do
    sessions_for(opening + finish("completed")).stream_chat("a b?c", message: "hi") { |_e| nil }
    assert_equal("/api/sessions/a%20b%3Fc/chat/stream", @transport.requested_path)
  end

  it "sends the same body as chat, with no stream flag or headers" do
    sessions_for(opening + finish("completed"))
      .stream_chat("s1", message: "hi", instructions: "Be brief.", author: {"name" => "Ann"},
                         model: "m", provider: "p", model_options: {"fast" => true},
                         require_model_lock: true) { |_e| nil }
    expected = {
      message: "hi", system_message: "Be brief.", author: {"name" => "Ann"},
      model: "m", provider: "p", model_options: {"fast" => true}, require_model_lock: true
    }
    assert_equal(expected, @transport.requested_body)
    assert_nil(@transport.requested_headers)
  end

  it "requires message:" do
    assert_raises(::ArgumentError) { sessions_for([]).stream_chat("s1") }
  end

  it "yields SessionChatEvents with their event names, and returns the aggregate" do
    events = []
    result = sessions_for(opening + finish("completed")).stream_chat("s1", message: "hi") { |e| events << e }
    assert(events.all?(::HermesAgent::Client::Entities::SessionChatEvent))
    expected_names = ["run.started", "message.started", "assistant.delta", "assistant.completed",
                      "run.completed", "done"]
    assert_equal(expected_names, events.map(&:event))
    assert_equal("msg_1", events[1].message_id)
    assert_instance_of(::HermesAgent::Client::Entities::SessionChatCompletion, result)
  end

  it "aggregates a completed turn, taking the text from assistant.completed" do
    result = sessions_for(opening + finish("completed")).stream_chat("s1", message: "hi") { |_e| nil }
    assert_equal("hermes.session.chat.completion", result.object)
    assert_equal("completed", result.status)
    assert_equal(true, result.completed?)
    assert_equal("ok", result.text)
    assert_equal("assistant", result.message.role)
    assert_equal(12, result.usage.total_tokens)
    assert_equal("global", result.runtime.route_source)
    assert_equal("s1", result.session_id)
    assert_equal("run_abc", result.run_id)
    assert_nil(result.error)
  end

  it "aggregates a failed turn" do
    flags = {"completed" => false, "partial" => true, "interrupted" => false}
    result = sessions_for(opening + finish("failed", flags)).stream_chat("s1", message: "hi") { |_e| nil }
    assert_equal("failed", result.status)
    assert_equal(true, result.failed?)
    assert_equal("ok", result.text)
    assert_nil(result.error)
  end

  it "aggregates a cancelled turn" do
    flags = {"completed" => false, "partial" => false, "interrupted" => true}
    result = sessions_for(opening + finish("cancelled", flags)).stream_chat("s1", message: "hi") { |_e| nil }
    assert_equal("cancelled", result.status)
    assert_equal(true, result.cancelled?)
  end

  it "takes the session id from the terminal event's envelope" do
    chunks = opening + finish("completed")
    chunks[4] = chunks[4].sub('"session_id":"s1"', '"session_id":"s2"')
    result = sessions_for(chunks).stream_chat("s1", message: "hi") { |_e| nil }
    assert_equal("s2", result.session_id)
  end

  it "aggregates a non-refusal error event as failed with #error, and still yields done" do
    chunks = opening + [frame("error", {"message" => "boom"}.merge(env(3))), frame("done", env(4))]
    events = []
    result = sessions_for(chunks).stream_chat("s1", message: "hi") { |e| events << e }
    assert_equal(["run.started", "message.started", "error", "done"], events.map(&:event))
    assert_equal("boom", events[2].error)
    assert_equal("failed", result.status)
    assert_equal("boom", result.error)
    assert_equal("run_abc", result.run_id)
    assert_equal("s1", result.session_id)
    assert_nil(result.message)
    assert_nil(result.usage)
  end

  it "raises ConflictError on the permission_denied refusal" do
    chunks = opening + [frame("error", {"message" => "permission_denied"}.merge(env(3))), frame("done", env(4))]
    events = []
    error = assert_raises(::HermesAgent::Client::ConflictError) do
      sessions_for(chunks, {"x-hermes-session-id" => "s1"}).stream_chat("s1", message: "hi") { |e| events << e }
    end
    assert_equal(200, error.status)
    assert_equal("permission_denied", error.code)
    assert_equal("permission_denied", error.message)
    assert_equal({"message" => "permission_denied"}.merge(env(3)).merge("event" => "error"),
                 ::JSON.parse(error.body))
    assert_equal({"x-hermes-session-id" => "s1"}, error.headers)
    assert_equal(["run.started", "message.started"], events.map(&:event))
  end

  it "returns nil for a stream cut short before any run.* event" do
    chunks = opening + [frame("assistant.delta", {"message_id" => "msg_1", "delta" => "o"}.merge(env(3)))]
    assert_nil(sessions_for(chunks).stream_chat("s1", message: "hi") { |_e| nil })
  end

  it "returns a Stream without a block, whose result is the aggregate" do
    stream = sessions_for(opening + finish("completed")).stream_chat("s1", message: "hi")
    assert_instance_of(::HermesAgent::Client::Stream, stream)
    names = stream.map(&:event)
    assert_equal("done", names.last)
    assert_equal("ok", stream.result.text)
  end

  it "has no session_key or idempotency_key keyword" do
    params = ::HermesAgent::Client::Resources::Sessions.instance_method(:stream_chat).parameters
    refute_includes(params, [:key, :session_key])
    refute_includes(params, [:key, :idempotency_key])
  end
end

describe "Resources::Sessions#stream_chat approvals" do
  include ::WebMock::API

  before do
    ::WebMock.enable!
    ::WebMock.disable_net_connect!
  end

  after do
    ::WebMock.reset!
    ::WebMock.disable!
  end

  let(:stream_url) { "https://example.test/api/sessions/s1/chat/stream" }
  let(:approval_url) { "https://example.test/v1/runs/run_abc/approval" }
  let(:sse) do
    env = {"session_id" => "s1", "run_id" => "run_abc"}
    approval = {
      "execution_generation" => 6, "command" => "rm -rf /tmp/x", "description" => "delete in root path",
      "request_id" => "279f", "allow_session" => true, "allow_permanent" => true,
      "event" => "approval.request", "message_id" => "msg_1", "choices" => ["once", "session", "always", "deny"]
    }
    [
      ["approval.request", approval.merge(env, "seq" => 1)],
      ["tool.completed", {"tool_name" => "terminal", "preview" => nil, "args" => nil}.merge(env, "seq" => 2)],
      ["assistant.completed", {"content" => "done", "completed" => true}.merge(env, "seq" => 3)],
      ["run.completed", {"completed" => true}.merge(env, "seq" => 4)],
      ["done", env.merge("seq" => 5)],
    ].map { |name, payload| "event: #{name}\ndata: #{::JSON.generate(payload)}\n\n" }.join
  end

  it "approves from inside the block through client.runs" do
    stub_request(:post, stream_url).to_return(status: 200, body: sse,
                                              headers: {"Content-Type" => "text/event-stream"})
    stub_request(:post, approval_url).to_return(
      status: 200, body: '{"run_id":"run_abc","status":"resolved","prompt_id":"279f"}',
      headers: {"Content-Type" => "application/json"}
    )
    client = ::HermesAgent::Client.new(base_url: "https://example.test")
    answers = []
    result = client.sessions.stream_chat("s1", message: "go") do |event|
      next unless event.event == "approval.request"

      answers << client.runs.respond_approval(event.run_id, event.prompt, choice: "once")
    end
    assert_requested(:post, approval_url, times: 1,
                                          body: {request_id: "279f", execution_generation: 6, choice: "once"})
    assert_equal(1, answers.size)
    assert_equal(true, result.completed?)
    assert_equal("done", result.text)
  end

  it "raises NotFoundError for an unknown session before yielding any event" do
    stub_request(:post, "https://example.test/api/sessions/nope/chat/stream").to_return(
      status: 404, body: '{"error":{"message":"Session not found","code":"session_not_found"}}',
      headers: {"Content-Type" => "application/json"}
    )
    client = ::HermesAgent::Client.new(base_url: "https://example.test")
    events = []
    error = assert_raises(::HermesAgent::Client::NotFoundError) do
      client.sessions.stream_chat("nope", message: "go") { |event| events << event }
    end
    assert_equal("session_not_found", error.code)
    assert_empty(events)
  end
end

describe "session chat" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end
    let(:suffix) { ::SecureRandom.hex(6) }

    # Delete a session, ignoring one that is already gone.
    def cleanup(id)
      client.sessions.delete(id)
    rescue ::HermesAgent::Client::NotFoundError
      nil
    end

    # A short sync reply with no tool call.
    it "runs one turn on a session and records it in the transcript" do
      id = "hermes-client-chat-#{suffix}"
      client.sessions.create(id: id)
      begin
        result = client.sessions.chat(id, message: "Reply with just: ok")
        assert_instance_of(::HermesAgent::Client::Entities::SessionChatCompletion, result)
        assert_equal(true, result.completed?)
        assert_equal(id, result.session_id)
        refute_empty(result.text.to_s.strip)
        assert_operator(result.usage.total_tokens, :>, 0)
        assert_nil(result.run_id)

        roles = client.sessions.transcript(id).map(&:role)
        assert_includes(roles, "user")
        assert_includes(roles, "assistant")
      ensure
        cleanup(id)
      end
    end

    # A non-API source is refused before any model call.
    it "refuses a session with a non-API source" do
      id = "hermes-client-chat-cli-#{suffix}"
      client.sessions.create(id: id, source: "cli")
      begin
        error = assert_raises(::HermesAgent::Client::ConflictError) do
          client.sessions.chat(id, message: "Reply with just: ok")
        end
        assert_equal("permission_denied", error.code)
      ensure
        cleanup(id)
      end
    end

    it "raises NotFoundError for an unknown session" do
      assert_raises(::HermesAgent::Client::NotFoundError) do
        client.sessions.chat("hermes-client-missing-#{suffix}", message: "Reply with just: ok")
      end
    end

    # A short streamed reply with no tool call.
    it "streams a text turn" do
      id = "hermes-client-stream-#{suffix}"
      client.sessions.create(id: id)
      begin
        events = []
        result = client.sessions.stream_chat(id, message: "Reply with just: ok") { |event| events << event }
        names = events.map(&:event)
        assert_equal("run.started", names.first)
        assert_equal("done", names.last)
        assert_includes(names, "assistant.delta")
        completed = events.find { |event| event.event == "assistant.completed" }
        assert_instance_of(::HermesAgent::Client::Entities::SessionChatCompletion, result)
        assert_equal(true, result.completed?)
        assert_equal(completed.content, result.text)
        assert_match(/\Arun_/, result.run_id)
        assert_equal(id, result.session_id)
        assert_operator(result.usage.total_tokens, :>, 0)
      ensure
        cleanup(id)
      end
    end

    # One fast, bounded tool call.
    it "streams a tool turn" do
      id = "hermes-client-stream-tool-#{suffix}"
      client.sessions.create(id: id)
      begin
        prompt = "Please run the shell command 'date' in the terminal and tell me the output."
        events = client.sessions.stream_chat(id, message: prompt).to_a
        started = events.find { |event| event.event == "tool.started" }
        refute_nil(started)
        refute_nil(started.tool_name)
        finished = events.find { |event| event.event == "tool.completed" }
        refute_nil(finished)
        refute_nil(finished.tool_name)
      ensure
        cleanup(id)
      end
    end

    # Trips the approval gate and denies from inside the block; never approves.
    it "denies an approval from inside the stream block" do
      id = "hermes-client-stream-deny-#{suffix}"
      client.sessions.create(id: id)
      begin
        answers = []
        result = client.sessions.stream_chat(id, message: ::HermesAgent::Tests::APPROVAL_TRIGGER) do |event|
          next unless event.event == "approval.request"

          answers << client.runs.respond_approval(event.run_id, event.prompt, choice: "deny")
        end
        refute_empty(answers)
        refute_nil(result)
        assert_includes(["completed", "failed"], result.status)
      ensure
        cleanup(id)
      end
    end

    # A non-API source is refused in-band, before any model call.
    it "raises ConflictError when streaming on a session with a non-API source" do
      id = "hermes-client-stream-cli-#{suffix}"
      client.sessions.create(id: id, source: "cli")
      begin
        error = assert_raises(::HermesAgent::Client::ConflictError) do
          client.sessions.stream_chat(id, message: "Reply with just: ok") { |_event| nil }
        end
        assert_equal(200, error.status)
        assert_equal("permission_denied", error.code)
      ensure
        cleanup(id)
      end
    end

    it "raises NotFoundError for an unknown session before streaming" do
      assert_raises(::HermesAgent::Client::NotFoundError) do
        client.sessions.stream_chat("hermes-client-missing-#{suffix}", message: "Reply with just: ok")
      end
    end
  end
end
