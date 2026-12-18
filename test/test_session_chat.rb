# frozen_string_literal: true

require "helper"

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

    # The file's one LLM turn: a short reply with no tool call.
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
  end
end
