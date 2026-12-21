# frozen_string_literal: true

require "helper"
require "webmock"

describe ::HermesAgent::Client::Entities::ChatMessage do
  it "reads the role and content" do
    message = ::HermesAgent::Client::Entities::ChatMessage.new("role" => "assistant", "content" => "Hi there.")
    assert_equal("assistant", message.role)
    assert_equal("Hi there.", message.content)
  end

  it "reads the reasoning_content" do
    message = ::HermesAgent::Client::Entities::ChatMessage.new(
      "role" => "assistant", "content" => "42", "reasoning_content" => "Thinking.\n\nDone."
    )
    assert_equal("Thinking.\n\nDone.", message.reasoning_content)
  end

  it "returns nil for fields when absent" do
    message = ::HermesAgent::Client::Entities::ChatMessage.new({})
    assert_nil(message.role)
    assert_nil(message.content)
    assert_nil(message.reasoning_content)
  end
end

describe ::HermesAgent::Client::Entities::ChatOutcome do
  it "reads the flags, error, and error_code" do
    outcome = ::HermesAgent::Client::Entities::ChatOutcome.new(
      "completed" => false, "partial" => true, "failed" => false,
      "error" => "Output truncated", "error_code" => "output_truncated"
    )
    assert_equal(false, outcome.completed?)
    assert_equal(true, outcome.partial?)
    assert_equal(false, outcome.failed?)
    assert_equal("Output truncated", outcome.error)
    assert_equal("output_truncated", outcome.error_code)
  end

  it "returns false for the flags and nil for the strings when absent" do
    outcome = ::HermesAgent::Client::Entities::ChatOutcome.new({})
    assert_equal(false, outcome.completed?)
    assert_equal(false, outcome.partial?)
    assert_equal(false, outcome.failed?)
    assert_nil(outcome.error)
    assert_nil(outcome.error_code)
  end
end

describe ::HermesAgent::Client::Entities::ChatStreamError do
  it "reads the message and type" do
    error = ::HermesAgent::Client::Entities::ChatStreamError.new("message" => "boom", "type" => "agent_error")
    assert_equal("boom", error.message)
    assert_equal("agent_error", error.type)
  end

  it "returns nil for fields when absent" do
    error = ::HermesAgent::Client::Entities::ChatStreamError.new({})
    assert_nil(error.message)
    assert_nil(error.type)
  end
end

describe ::HermesAgent::Client::Entities::ChatUsage do
  it "reads the token counts" do
    usage = ::HermesAgent::Client::Entities::ChatUsage.new(
      "prompt_tokens" => 13_950, "completion_tokens" => 3, "total_tokens" => 13_953
    )
    assert_equal(13_950, usage.prompt_tokens)
    assert_equal(3, usage.completion_tokens)
    assert_equal(13_953, usage.total_tokens)
  end

  it "returns nil for fields when absent" do
    usage = ::HermesAgent::Client::Entities::ChatUsage.new({})
    assert_nil(usage.prompt_tokens)
    assert_nil(usage.completion_tokens)
    assert_nil(usage.total_tokens)
  end
end

describe ::HermesAgent::Client::Entities::ChatChoice do
  choice_hash = {
    "index" => 0,
    "message" => {"role" => "assistant", "content" => "Hi there."},
    "finish_reason" => "stop",
  }

  it "reads the index and finish_reason" do
    choice = ::HermesAgent::Client::Entities::ChatChoice.new(choice_hash)
    assert_equal(0, choice.index)
    assert_equal("stop", choice.finish_reason)
  end

  it "wraps the message in a ChatMessage entity" do
    choice = ::HermesAgent::Client::Entities::ChatChoice.new(choice_hash)
    assert_instance_of(::HermesAgent::Client::Entities::ChatMessage, choice.message)
    assert_equal("Hi there.", choice.message.content)
  end

  it "returns nil for fields when absent" do
    choice = ::HermesAgent::Client::Entities::ChatChoice.new({})
    assert_nil(choice.index)
    assert_nil(choice.finish_reason)
    assert_nil(choice.message)
  end
end

describe ::HermesAgent::Client::Entities::ChatCompletion do
  payload = {
    "id" => "chatcmpl-abc123",
    "object" => "chat.completion",
    "created" => 1_779_403_951,
    "model" => "hermes-test",
    "choices" => [
      {"index" => 0, "message" => {"role" => "assistant", "content" => "Hello there."}, "finish_reason" => "stop"},
    ],
    "usage" => {"prompt_tokens" => 13_950, "completion_tokens" => 3, "total_tokens" => 13_953},
  }

  it "reads the scalar fields" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    assert_equal("chatcmpl-abc123", completion.id)
    assert_equal("chat.completion", completion.object)
    assert_equal(1_779_403_951, completion.created)
    assert_equal("hermes-test", completion.model)
  end

  it "wraps each choice in a ChatChoice entity" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    choices = completion.choices
    assert_kind_of(::Array, choices)
    assert_equal(1, choices.length)
    assert_instance_of(::HermesAgent::Client::Entities::ChatChoice, choices.first)
    assert_equal("Hello there.", choices.first.message.content)
  end

  it "wraps usage in a ChatUsage entity" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    assert_instance_of(::HermesAgent::Client::Entities::ChatUsage, completion.usage)
    assert_equal(13_953, completion.usage.total_tokens)
  end

  it "exposes the raw payload via to_h" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    assert_equal("Hello there.", completion.to_h["choices"][0]["message"]["content"])
  end

  it "returns nil for fields when absent" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new({})
    assert_nil(completion.id)
    assert_nil(completion.object)
    assert_nil(completion.created)
    assert_nil(completion.model)
    assert_nil(completion.choices)
    assert_nil(completion.usage)
    assert_nil(completion.hermes)
    assert_nil(completion.error)
  end

  it "wraps the hermes outcome and the stream error" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(
      payload.merge("hermes" => {"completed" => false, "partial" => false, "failed" => true,
                                 "error" => "boom", "error_code" => "agent_error"},
                    "error" => {"message" => "boom", "type" => "agent_error"})
    )
    assert_instance_of(::HermesAgent::Client::Entities::ChatOutcome, completion.hermes)
    assert_equal(true, completion.hermes.failed?)
    assert_instance_of(::HermesAgent::Client::Entities::ChatStreamError, completion.error)
    assert_equal("agent_error", completion.error.type)
  end
end

describe "ChatCompletion session headers" do
  payload = {"object" => "chat.completion"}

  it "exposes session_id and session_key supplied from response headers" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(
      payload, session_id: "sid-1", session_key: "skey-1"
    )
    assert_equal("sid-1", completion.session_id)
    assert_equal("skey-1", completion.session_key)
  end

  it "defaults the session readers to nil" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    assert_nil(completion.session_id)
    assert_nil(completion.session_key)
  end

  it "keeps the session values out of the body payload (to_h)" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.new(
      payload, session_id: "sid-1", session_key: "skey-1"
    )
    assert_equal(payload, completion.to_h)
    refute(completion.to_h.key?("session_id"))
    refute(completion.to_h.key?("session_key"))
  end

  it "factors the session values into equality and hash" do
    base = ::HermesAgent::Client::Entities::ChatCompletion.new(payload, session_id: "s", session_key: "k")
    same = ::HermesAgent::Client::Entities::ChatCompletion.new(payload, session_id: "s", session_key: "k")
    diff_id = ::HermesAgent::Client::Entities::ChatCompletion.new(payload, session_id: "other", session_key: "k")
    body_only = ::HermesAgent::Client::Entities::ChatCompletion.new(payload)
    assert_equal(base, same)
    assert_equal(base.hash, same.hash)
    refute_equal(base, diff_id)
    refute_equal(base, body_only)
  end
end

describe ::HermesAgent::Client::Entities::ChatCompletionChunk do
  let(:role_chunk) do
    {
      "id" => "chatcmpl-1", "object" => "chat.completion.chunk", "created" => 1, "model" => "hermes-test",
      "choices" => [{"index" => 0, "delta" => {"role" => "assistant"}, "finish_reason" => nil}]
    }
  end
  let(:content_chunk) do
    {
      "object" => "chat.completion.chunk",
      "choices" => [{"index" => 0, "delta" => {"content" => "Hello"}, "finish_reason" => nil}],
    }
  end
  let(:final_chunk) do
    {
      "object" => "chat.completion.chunk",
      "choices" => [{"index" => 0, "delta" => {}, "finish_reason" => "stop"}],
      "usage" => {"prompt_tokens" => 1, "completion_tokens" => 2, "total_tokens" => 3},
    }
  end

  it "reads the scalar fields" do
    chunk = ::HermesAgent::Client::Entities::ChatCompletionChunk.new(role_chunk)
    assert_equal("chatcmpl-1", chunk.id)
    assert_equal("chat.completion.chunk", chunk.object)
    assert_equal(1, chunk.created)
    assert_equal("hermes-test", chunk.model)
  end

  it "exposes the incremental content as delta and the role" do
    assert_equal("assistant", ::HermesAgent::Client::Entities::ChatCompletionChunk.new(role_chunk).role)
    assert_equal("Hello", ::HermesAgent::Client::Entities::ChatCompletionChunk.new(content_chunk).delta)
  end

  it "returns nil delta when the chunk carries no content" do
    assert_nil(::HermesAgent::Client::Entities::ChatCompletionChunk.new(role_chunk).delta)
  end

  it "exposes finish_reason and usage on the final chunk" do
    chunk = ::HermesAgent::Client::Entities::ChatCompletionChunk.new(final_chunk)
    assert_equal("stop", chunk.finish_reason)
    assert_instance_of(::HermesAgent::Client::Entities::ChatUsage, chunk.usage)
    assert_equal(3, chunk.usage.total_tokens)
  end

  it "exposes the reasoning delta separately from the content delta" do
    chunk = ::HermesAgent::Client::Entities::ChatCompletionChunk.new(
      "choices" => [{"index" => 0, "delta" => {"reasoning_content" => "Hmm"}, "finish_reason" => nil}]
    )
    assert_equal("Hmm", chunk.reasoning_delta)
    assert_nil(chunk.delta)
  end

  it "wraps the hermes outcome and error on a failed final chunk" do
    chunk = ::HermesAgent::Client::Entities::ChatCompletionChunk.new(
      "choices" => [{"index" => 0, "delta" => {}, "finish_reason" => "error"}],
      "error" => {"message" => "boom", "type" => "agent_error"},
      "hermes" => {"completed" => false, "partial" => true, "failed" => true,
                   "error" => "boom", "error_code" => "agent_error"}
    )
    assert_instance_of(::HermesAgent::Client::Entities::ChatOutcome, chunk.hermes)
    assert_equal(true, chunk.hermes.partial?)
    assert_equal("agent_error", chunk.hermes.error_code)
    assert_instance_of(::HermesAgent::Client::Entities::ChatStreamError, chunk.error)
    assert_equal("boom", chunk.error.message)
  end

  it "returns nil for fields when absent" do
    chunk = ::HermesAgent::Client::Entities::ChatCompletionChunk.new({})
    assert_nil(chunk.id)
    assert_nil(chunk.delta)
    assert_nil(chunk.reasoning_delta)
    assert_nil(chunk.role)
    assert_nil(chunk.finish_reason)
    assert_nil(chunk.usage)
    assert_nil(chunk.hermes)
    assert_nil(chunk.error)
  end
end

describe ::HermesAgent::Client::Entities::ChatToolProgress do
  let(:running) do
    {
      "tool" => "search_files",
      "emoji" => "🔎",
      "label" => "*",
      "toolCallId" => "call_6941aca4c0eb",
      "status" => "running",
    }
  end
  let(:completed) do
    {"tool" => "search_files", "toolCallId" => "call_6941aca4c0eb", "status" => "completed"}
  end

  it "reads the tool, emoji, and label" do
    event = ::HermesAgent::Client::Entities::ChatToolProgress.new(running)
    assert_equal("search_files", event.tool)
    assert_equal("🔎", event.emoji)
    assert_equal("*", event.label)
  end

  it "reads the tool_call_id from the camelCase toolCallId wire field" do
    event = ::HermesAgent::Client::Entities::ChatToolProgress.new(running)
    assert_equal("call_6941aca4c0eb", event.tool_call_id)
  end

  it "reads the status and exposes running?/completed? predicates" do
    running_event = ::HermesAgent::Client::Entities::ChatToolProgress.new(running)
    assert_equal("running", running_event.status)
    assert_equal(true, running_event.running?)
    assert_equal(false, running_event.completed?)

    completed_event = ::HermesAgent::Client::Entities::ChatToolProgress.new(completed)
    assert_equal("completed", completed_event.status)
    assert_equal(false, completed_event.running?)
    assert_equal(true, completed_event.completed?)
  end

  it "returns nil for emoji and label on a completed frame, which omits them" do
    event = ::HermesAgent::Client::Entities::ChatToolProgress.new(completed)
    assert_nil(event.emoji)
    assert_nil(event.label)
  end

  it "returns nil/false for fields and predicates when absent" do
    event = ::HermesAgent::Client::Entities::ChatToolProgress.new({})
    assert_nil(event.tool)
    assert_nil(event.emoji)
    assert_nil(event.label)
    assert_nil(event.tool_call_id)
    assert_nil(event.status)
    assert_equal(false, event.running?)
    assert_equal(false, event.completed?)
  end
end

describe ::HermesAgent::Client::Entities::ChatApprovalRequest do
  # The frame as observed on a live chat stream (2026-12-14): the gateway
  # rewrites the prompt, dropping `kind` and renaming `prompt_id` to
  # `request_id`.
  let(:frame) do
    {
      "execution_generation" => 1,
      "command" => "rm -rf /tmp/hermes_client_approval_probe",
      "description" => "recursive delete",
      "request_id" => "90b6c0de",
      "allow_session" => true,
      "allow_permanent" => true,
      "event" => "approval.request",
      "run_id" => "chatcmpl-abc123",
      "timestamp" => 1_765_000_000.5,
      "session_id" => "sess-1",
      "choices" => ["once", "session", "always", "deny"],
    }
  end
  let(:request) { ::HermesAgent::Client::Entities::ChatApprovalRequest.new(frame) }

  it "reads the envelope fields" do
    assert_equal("approval.request", request.event)
    assert_equal("chatcmpl-abc123", request.run_id)
    assert_equal("sess-1", request.session_id)
    assert_equal(1_765_000_000.5, request.timestamp)
  end

  it "normalizes the prompt into a RunPrompt with prompt_id and kind" do
    prompt = request.prompt
    assert_instance_of(::HermesAgent::Client::Entities::RunPrompt, prompt)
    assert_equal("90b6c0de", prompt.prompt_id)
    assert_equal("approval", prompt.kind)
    assert_equal(true, prompt.approval?)
    assert_equal(1, prompt.execution_generation)
    assert_equal("rm -rf /tmp/hermes_client_approval_probe", prompt.command)
    assert_equal("recursive delete", prompt.description)
    assert_equal(["once", "session", "always", "deny"], prompt.choices)
  end

  it "carries the deadline fields onto the prompt" do
    timed = ::HermesAgent::Client::Entities::ChatApprovalRequest.new(
      frame.merge("created_at" => 1_797_900_000.25, "deadline_at" => 1_797_900_300.25)
    )
    assert_equal(1_797_900_000.25, timed.prompt.created_at)
    assert_equal(1_797_900_300.25, timed.prompt.deadline_at)
    assert_nil(timed.prompt.remaining_s)
  end

  it "keeps the raw request_id and allow flags in to_h" do
    assert_equal("90b6c0de", request.to_h["request_id"])
    assert_equal(true, request.to_h["allow_session"])
    assert_equal(true, request["allow_permanent"])
    refute(request.to_h.key?("prompt_id"))
  end

  it "keeps a prompt_id and kind the frame already carries" do
    runs_style = ::HermesAgent::Client::Entities::ChatApprovalRequest.new(
      "prompt_id" => "p7", "kind" => "approval", "execution_generation" => 2
    )
    assert_equal("p7", runs_style.prompt.prompt_id)
    assert_equal("approval", runs_style.prompt.kind)
  end

  it "returns nil for envelope fields when absent, and still builds an approval prompt" do
    empty = ::HermesAgent::Client::Entities::ChatApprovalRequest.new({})
    assert_nil(empty.event)
    assert_nil(empty.run_id)
    assert_nil(empty.session_id)
    assert_nil(empty.timestamp)
    assert_nil(empty.prompt.prompt_id)
    assert_equal(true, empty.prompt.approval?)
  end
end

describe "ChatCompletion.from_chunks" do
  let(:chunks) do
    [
      {"id" => "chatcmpl-1", "object" => "chat.completion.chunk", "created" => 7, "model" => "hermes-test",
       "choices" => [{"index" => 0, "delta" => {"role" => "assistant"}, "finish_reason" => nil}]},
      {"object" => "chat.completion.chunk",
       "choices" => [{"index" => 0, "delta" => {"content" => "Hello"}, "finish_reason" => nil}]},
      {"object" => "chat.completion.chunk",
       "choices" => [{"index" => 0, "delta" => {"content" => " world"}, "finish_reason" => "stop"}],
       "usage" => {"prompt_tokens" => 1, "completion_tokens" => 2, "total_tokens" => 3}},
    ].map { |hash| ::HermesAgent::Client::Entities::ChatCompletionChunk.new(hash) }
  end

  it "reconstructs a ChatCompletion from streamed chunks" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(chunks)
    assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
    assert_equal("chatcmpl-1", completion.id)
    assert_equal("chat.completion", completion.object)
    assert_equal(7, completion.created)
    assert_equal("hermes-test", completion.model)
  end

  it "assembles the message from the deltas" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(chunks)
    choice = completion.choices.first
    assert_equal("assistant", choice.message.role)
    assert_equal("Hello world", choice.message.content)
    assert_equal("stop", choice.finish_reason)
  end

  it "carries the usage from the final chunk" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(chunks)
    assert_equal(3, completion.usage.total_tokens)
  end

  it "returns an empty-content completion for no chunks" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks([])
    assert_equal("", completion.choices.first.message.content)
  end

  it "carries session headers passed to it onto the assembled completion" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(
      chunks, session_id: "sid-1", session_key: "skey-1"
    )
    assert_equal("sid-1", completion.session_id)
    assert_equal("skey-1", completion.session_key)
  end

  it "ignores non-chunk events such as ChatToolProgress when assembling" do
    mixed = [
      ::HermesAgent::Client::Entities::ChatToolProgress.new("tool" => "search_files", "status" => "running"),
      ::HermesAgent::Client::Entities::ChatCompletionChunk.new(
        "id" => "c1", "object" => "chat.completion.chunk", "created" => 4, "model" => "m",
        "choices" => [{"index" => 0, "delta" => {"role" => "assistant", "content" => "Hi"}, "finish_reason" => "stop"}]
      ),
      ::HermesAgent::Client::Entities::ChatToolProgress.new("tool" => "search_files", "status" => "completed"),
    ]
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(mixed)
    assert_equal("c1", completion.id)
    assert_equal("assistant", completion.choices.first.message.role)
    assert_equal("Hi", completion.choices.first.message.content)
  end

  it "omits reasoning_content, hermes, and error on a clean turn without reasoning" do
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(chunks)
    refute(completion.to_h["choices"].first["message"].key?("reasoning_content"))
    refute(completion.to_h.key?("hermes"))
    refute(completion.to_h.key?("error"))
    assert_nil(completion.choices.first.message.reasoning_content)
    assert_nil(completion.hermes)
    assert_nil(completion.error)
  end

  it "concatenates the reasoning deltas, without a separator, apart from the content" do
    reasoning = [
      {"choices" => [{"index" => 0, "delta" => {"role" => "assistant"}}]},
      {"choices" => [{"index" => 0, "delta" => {"reasoning_content" => "Let me "}}]},
      {"choices" => [{"index" => 0, "delta" => {"reasoning_content" => "think."}}]},
      {"choices" => [{"index" => 0, "delta" => {"content" => "42"}, "finish_reason" => "stop"}]},
    ].map { |hash| ::HermesAgent::Client::Entities::ChatCompletionChunk.new(hash) }
    message = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(reasoning).choices.first.message
    assert_equal("Let me think.", message.reasoning_content)
    assert_equal("42", message.content)
  end

  it "copies the last chunk-level hermes and error onto the assembled completion" do
    hermes = {"completed" => false, "partial" => true, "failed" => true, "error" => "boom",
              "error_code" => "agent_error"}
    error = {"message" => "boom", "type" => "agent_error"}
    failed = chunks.first(2) + [
      ::HermesAgent::Client::Entities::ChatCompletionChunk.new(
        "choices" => [{"index" => 0, "delta" => {}, "finish_reason" => "error"}],
        "error" => error, "hermes" => hermes
      ),
    ]
    completion = ::HermesAgent::Client::Entities::ChatCompletion.from_chunks(failed)
    assert_equal(hermes, completion.to_h["hermes"])
    assert_equal(error, completion.to_h["error"])
    assert_equal(true, completion.hermes.partial?)
    assert_equal("agent_error", completion.error.type)
    assert_equal("error", completion.choices.first.finish_reason)
    assert_equal("Hello", completion.choices.first.message.content)
  end
end

describe ::HermesAgent::Client::Resources::Chat do
  let(:transport) do
    ::HermesAgent::Tests::FakeTransport.new("object" => "chat.completion")
  end

  let(:messages) { [{role: "user", content: "hello"}] }

  it "posts to the /v1/chat/completions path" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    assert_equal("/v1/chat/completions", transport.requested_path)
  end

  it "sends the messages in the request body" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    assert_equal(messages, transport.requested_body[:messages])
  end

  it "omits model, provider, and model_options when not given" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    refute(transport.requested_body.key?(:model))
    refute(transport.requested_body.key?(:provider))
    refute(transport.requested_body.key?(:model_options))
  end

  it "sends model, provider, and model_options when given" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(
      messages: messages, model: "fast", provider: "openrouter", model_options: {reasoning_effort: "low"}
    )
    assert_equal("fast", transport.requested_body[:model])
    assert_equal("openrouter", transport.requested_body[:provider])
    assert_equal({reasoning_effort: "low"}, transport.requested_body[:model_options])
  end

  it "merges extra keyword arguments into the body" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages, temperature: 0.2)
    assert_in_delta(0.2, transport.requested_body[:temperature])
  end

  it "wraps the response in a ChatCompletion entity" do
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
    assert_equal("chat.completion", completion.object)
  end

  it "sends the idempotency_key as an Idempotency-Key request header" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages, idempotency_key: "abc-123")
    assert_equal("abc-123", transport.requested_headers["Idempotency-Key"])
  end

  it "omits the Idempotency-Key header when no idempotency_key is given" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    refute(transport.requested_headers.key?("Idempotency-Key")) if transport.requested_headers
  end

  it "sends the idempotency key alongside session headers" do
    ::HermesAgent::Client::Resources::Chat.new(transport).create(
      messages: messages, session_id: "sid-1", idempotency_key: "abc-123"
    )
    assert_equal("sid-1", transport.requested_headers["X-Hermes-Session-ID"])
    assert_equal("abc-123", transport.requested_headers["Idempotency-Key"])
  end

  it "returns a soft partial with its hermes outcome rather than raising" do
    partial = ::HermesAgent::Tests::FakeTransport.new(
      "object" => "chat.completion",
      "choices" => [{"index" => 0, "message" => {"role" => "assistant", "content" => "Partial answer"},
                     "finish_reason" => "length"}],
      "hermes" => {"completed" => false, "partial" => true, "failed" => false,
                   "error" => "", "error_code" => "output_truncated"}
    )
    completion = ::HermesAgent::Client::Resources::Chat.new(partial).create(messages: messages)
    assert_equal("length", completion.choices.first.finish_reason)
    assert_equal("Partial answer", completion.choices.first.message.content)
    assert_equal(true, completion.hermes.partial?)
    assert_equal(false, completion.hermes.completed?)
    assert_equal("output_truncated", completion.hermes.error_code)
    assert_nil(completion.error)
  end

  it "leaves hermes and error nil on a clean completion and reads reasoning_content" do
    clean = ::HermesAgent::Tests::FakeTransport.new(
      "object" => "chat.completion",
      "choices" => [{"index" => 0, "finish_reason" => "stop",
                     "message" => {"role" => "assistant", "content" => "42", "reasoning_content" => "A\n\nB"}}]
    )
    completion = ::HermesAgent::Client::Resources::Chat.new(clean).create(messages: messages)
    assert_nil(completion.hermes)
    assert_nil(completion.error)
    assert_equal("A\n\nB", completion.choices.first.message.reasoning_content)
  end
end

describe "Resources::Chat#create agent_incomplete" do
  include ::WebMock::API

  before do
    ::WebMock.enable!
    ::WebMock.disable_net_connect!
  end

  after do
    ::WebMock.reset!
    ::WebMock.disable!
  end

  let(:url) { "https://example.test/v1/chat/completions" }
  let(:body) do
    '{"error":{"message":"Agent did not complete","type":"server_error","code":"agent_incomplete",' \
      '"hermes":{"completed":false,"partial":true,"failed":false}}}'
  end

  it "raises ServerError with code agent_incomplete on a 502 and does not retry it" do
    stub_request(:post, url).to_return(status: 502, body: body)
    client = ::HermesAgent::Client.new(base_url: "https://example.test", max_retries: 2)
    error = assert_raises(::HermesAgent::Client::ServerError) do
      client.chat.create(messages: [{role: "user", content: "hi"}], idempotency_key: "k1")
    end
    assert_equal(502, error.status)
    assert_equal("agent_incomplete", error.code)
    assert_equal(true, error.error["hermes"]["partial"])
    assert_requested(:post, url, times: 1)
  end
end

describe "Resources::Chat#stream_create" do
  let(:stream_chunks) do
    [
      "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hello\"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\" world\"},\"finish_reason\":\"stop\"}]," \
      "\"usage\":{\"prompt_tokens\":1,\"completion_tokens\":2,\"total_tokens\":3}}\n\n",
      "data: [DONE]\n\n",
    ]
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new({}, stream_chunks) }
  let(:messages) { [{role: "user", content: "hello"}] }

  it "posts to /v1/chat/completions with stream enabled and the messages" do
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).result
    assert_equal("/v1/chat/completions", transport.requested_path)
    assert_equal(messages, transport.requested_body[:messages])
    assert_equal(true, transport.requested_body[:stream])
  end

  it "sends model, provider, and model_options when given" do
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(
      messages: messages, model: "fast", provider: "openrouter", model_options: {fast: true}
    ).result
    assert_equal("fast", transport.requested_body[:model])
    assert_equal("openrouter", transport.requested_body[:provider])
    assert_equal({fast: true}, transport.requested_body[:model_options])
  end

  it "omits model, provider, and model_options when not given" do
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).result
    refute(transport.requested_body.key?(:model))
    refute(transport.requested_body.key?(:provider))
    refute(transport.requested_body.key?(:model_options))
  end

  it "declares model, provider, and model_options keywords on #create and #stream_create" do
    [:create, :stream_create].each do |name|
      params = ::HermesAgent::Client::Resources::Chat.instance_method(name).parameters
      [:model, :provider, :model_options].each { |kw| assert_includes(params, [:key, kw]) }
    end
  end

  it "yields ChatCompletionChunk events and returns the assembled ChatCompletion (block form)" do
    deltas = []
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) do |event|
      assert_instance_of(::HermesAgent::Client::Entities::ChatCompletionChunk, event)
      deltas << event.delta
    end
    assert_equal([nil, "Hello", " world"], deltas)
    assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
    assert_equal("Hello world", completion.choices.first.message.content)
    assert_equal(3, completion.usage.total_tokens)
  end

  it "returns a Stream the caller can iterate (enumerator form)" do
    stream = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages)
    assert_instance_of(::HermesAgent::Client::Stream, stream)
    text = stream.each.filter_map(&:delta).join
    assert_equal("Hello world", text)
    assert_equal("Hello world", stream.result.choices.first.message.content)
  end
end

describe "Resources::Chat#stream_create idempotency" do
  let(:role_chunk) do
    "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\"},\"finish_reason\":null}]}\n\n"
  end
  let(:conflict_chunk) do
    "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"error\"}]," \
      "\"error\":{\"message\":\"admission_conflict\",\"type\":\"AuthorityRefusal\"}," \
      "\"hermes\":{\"completed\":false,\"partial\":false,\"failed\":true}}\n\n"
  end
  let(:stop_chunk) do
    "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hi\"},\"finish_reason\":\"stop\"}]}\n\n"
  end
  let(:conflict_transport) do
    ::HermesAgent::Tests::FakeTransport.new({}, [role_chunk, conflict_chunk, "data: [DONE]\n\n"])
  end
  let(:messages) { [{role: "user", content: "hello"}] }

  it "sends the idempotency_key as an Idempotency-Key header alongside session headers" do
    transport = ::HermesAgent::Tests::FakeTransport.new({}, [stop_chunk, "data: [DONE]\n\n"])
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(
      messages: messages, session_id: "sid-1", idempotency_key: "abc-123"
    ).result
    assert_equal({"X-Hermes-Session-ID" => "sid-1", "Idempotency-Key" => "abc-123"}, transport.requested_headers)
  end

  it "raises ConflictError after the role chunk when the key conflicts (block form)" do
    seen = []
    error = assert_raises(::HermesAgent::Client::ConflictError) do
      ::HermesAgent::Client::Resources::Chat.new(conflict_transport).stream_create(
        messages: messages, idempotency_key: "abc-123"
      ) { |event| seen << event }
    end
    assert_equal(["assistant"], seen.map(&:role))
    assert_equal("admission_conflict", error.code)
    assert_equal(200, error.status)
    assert_equal("admission_conflict", error.message)
    assert_equal("AuthorityRefusal", error.error["type"])
    assert_equal("AuthorityRefusal", ::JSON.parse(error.body)["error"]["type"])
  end

  it "raises ConflictError after the role chunk when the key conflicts (enumerator form)" do
    stream = ::HermesAgent::Client::Resources::Chat.new(conflict_transport).stream_create(
      messages: messages, idempotency_key: "abc-123"
    )
    enum = stream.each
    assert_equal("assistant", enum.next.role)
    error = assert_raises(::HermesAgent::Client::ConflictError) { enum.next }
    assert_equal("admission_conflict", error.code)
  end

  it "carries the stream's response headers onto the ConflictError" do
    transport = ::HermesAgent::Tests::FakeTransport.new(
      {}, [role_chunk, conflict_chunk, "data: [DONE]\n\n"], {"x-hermes-session-id" => "sid-9"}
    )
    error = assert_raises(::HermesAgent::Client::ConflictError) do
      ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).result
    end
    assert_equal("sid-9", error.headers["x-hermes-session-id"])
  end

  it "does not raise on an in-band failure chunk of another error type" do
    agent_error_chunk = conflict_chunk.sub("admission_conflict", "boom").sub("AuthorityRefusal", "agent_error")
    transport = ::HermesAgent::Tests::FakeTransport.new({}, [role_chunk, agent_error_chunk, "data: [DONE]\n\n"])
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).result
    assert_equal("error", completion.choices.first.finish_reason)
  end

  it "does not raise on a normal final chunk" do
    transport = ::HermesAgent::Tests::FakeTransport.new({}, [role_chunk, stop_chunk, "data: [DONE]\n\n"])
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(
      messages: messages, idempotency_key: "abc-123"
    ).result
    assert_equal("Hi", completion.choices.first.message.content)
  end
end

describe "Resources::Chat#stream_create reasoning and in-band failure" do
  let(:frames) do
    [
      "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"reasoning_content\":\"Weighing \"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"reasoning_content\":\"options.\"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\"So far: \"},\"finish_reason\":null}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"error\"}]," \
      "\"error\":{\"message\":\"provider died\",\"type\":\"agent_error\"}," \
      "\"hermes\":{\"completed\":false,\"partial\":true,\"failed\":true,\"error\":\"provider died\"," \
      "\"error_code\":\"agent_error\"}}\n\n",
      "data: [DONE]\n\n",
    ]
  end
  let(:messages) { [{role: "user", content: "hello"}] }

  it "returns the partial turn with reasoning, error, and hermes rather than raising" do
    transport = ::HermesAgent::Tests::FakeTransport.new({}, frames)
    reasoning = []
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) do |event|
      reasoning << event.reasoning_delta if event.reasoning_delta
    end
    assert_equal(["Weighing ", "options."], reasoning)
    choice = completion.choices.first
    assert_equal("Weighing options.", choice.message.reasoning_content)
    assert_equal("So far: ", choice.message.content)
    assert_equal("error", choice.finish_reason)
    assert_equal("provider died", completion.error.message)
    assert_equal("agent_error", completion.error.type)
    assert_equal(true, completion.hermes.failed?)
    assert_equal("agent_error", completion.hermes.error_code)
  end

  it "leaves error and hermes nil after a bare finish_reason error chunk" do
    bare = "data: {\"object\":\"chat.completion.chunk\"," \
           "\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"error\"}]}\n\n"
    transport = ::HermesAgent::Tests::FakeTransport.new({}, frames.first(4) + [bare, "data: [DONE]\n\n"])
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).result
    assert_equal("error", completion.choices.first.finish_reason)
    assert_nil(completion.error)
    assert_nil(completion.hermes)
  end
end

describe "Resources::Chat#stream_create with tool progress" do
  let(:tool_stream_chunks) do
    [
      "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\"},\"finish_reason\":null}]}\n\n",
      "event: hermes.tool.progress\ndata: {\"tool\":\"search_files\",\"emoji\":\"🔎\",\"label\":\"*\"," \
      "\"toolCallId\":\"call_1\",\"status\":\"running\"}\n\n",
      "event: hermes.tool.progress\ndata: {\"tool\":\"search_files\",\"toolCallId\":\"call_1\"," \
      "\"status\":\"completed\"}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hello\"},\"finish_reason\":\"stop\"}]," \
      "\"usage\":{\"prompt_tokens\":1,\"completion_tokens\":2,\"total_tokens\":3}}\n\n",
      "data: [DONE]\n\n",
    ]
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new({}, tool_stream_chunks) }
  let(:messages) { [{role: "user", content: "list my files"}] }

  it "routes named frames to ChatToolProgress and text frames to ChatCompletionChunk" do
    classes = []
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) do |event|
      classes << event.class
    end
    assert_equal(
      [::HermesAgent::Client::Entities::ChatCompletionChunk,
       ::HermesAgent::Client::Entities::ChatToolProgress,
       ::HermesAgent::Client::Entities::ChatToolProgress,
       ::HermesAgent::Client::Entities::ChatCompletionChunk],
      classes
    )
  end

  it "exposes the tool-progress details on the yielded ChatToolProgress events" do
    progress = []
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) do |event|
      progress << event if event.is_a?(::HermesAgent::Client::Entities::ChatToolProgress)
    end
    assert_equal("search_files", progress.first.tool)
    assert_equal("*", progress.first.label)
    assert_equal("call_1", progress.first.tool_call_id)
    assert(progress.first.running?)
    assert(progress.last.completed?)
  end

  it "assembles the completion from text chunks only, ignoring tool-progress frames" do
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) { |_event| nil }
    assert_equal("Hello", completion.choices.first.message.content)
    assert_equal("assistant", completion.choices.first.message.role)
    assert_equal(3, completion.usage.total_tokens)
  end
end

describe "Resources::Chat#stream_create frame routing" do
  let(:frames) do
    [
      "data: {\"id\":\"chatcmpl-abc\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\"},\"finish_reason\":null}]}\n\n",
      "event: hermes.tool.progress\ndata: {\"tool\":\"terminal\",\"toolCallId\":\"call_1\"," \
      "\"status\":\"running\"}\n\n",
      "event: approval.request\ndata: {\"execution_generation\":1,\"command\":\"rm -rf /tmp/x\"," \
      "\"description\":\"recursive delete\",\"request_id\":\"90b6\",\"allow_session\":true," \
      "\"allow_permanent\":true,\"event\":\"approval.request\",\"run_id\":\"chatcmpl-abc\"," \
      "\"timestamp\":1.5,\"session_id\":\"s1\",\"choices\":[\"once\",\"session\",\"always\",\"deny\"]}\n\n",
      "event: hermes.status\ndata: {\"kind\":\"lifecycle\",\"text\":\"Waiting for the provider\"}\n\n",
      "event: hermes.future\ndata: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"not text\"}}]}\n\n",
      "data: {\"object\":\"chat.completion.chunk\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Denied.\"},\"finish_reason\":\"stop\"}]}\n\n",
      "data: [DONE]\n\n",
    ]
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new({}, frames) }
  let(:messages) { [{role: "user", content: "delete it"}] }

  it "routes each frame by its event name" do
    classes = []
    ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) do |event|
      classes << event.class
    end
    assert_equal(
      [::HermesAgent::Client::Entities::ChatCompletionChunk,
       ::HermesAgent::Client::Entities::ChatToolProgress,
       ::HermesAgent::Client::Entities::ChatApprovalRequest,
       ::HermesAgent::Client::Entities::StreamStatus,
       ::HermesAgent::Client::Entity,
       ::HermesAgent::Client::Entities::ChatCompletionChunk],
      classes
    )
  end

  it "passes an unrecognized named frame through as a plain Entity" do
    events = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).to_a
    unknown = events.find { |event| event.instance_of?(::HermesAgent::Client::Entity) }
    assert_equal("not text", unknown["choices"].first["delta"]["content"])
  end

  it "exposes the approval prompt and status details" do
    events = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages).to_a
    approval = events.find { |event| event.is_a?(::HermesAgent::Client::Entities::ChatApprovalRequest) }
    assert_equal("chatcmpl-abc", approval.run_id)
    assert_equal("90b6", approval.prompt.prompt_id)
    status = events.find { |event| event.is_a?(::HermesAgent::Client::Entities::StreamStatus) }
    assert_equal("lifecycle", status.kind)
  end

  it "assembles the completion content from the chunks only" do
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(messages: messages) { nil }
    assert_equal("Denied.", completion.choices.first.message.content)
    assert_equal("stop", completion.choices.first.finish_reason)
  end
end

describe "Resources::Chat session headers" do
  let(:messages) { [{role: "user", content: "hello"}] }

  it "sends session_id and session_key as request headers on #create" do
    transport = ::HermesAgent::Tests::FakeTransport.new("object" => "chat.completion")
    ::HermesAgent::Client::Resources::Chat.new(transport).create(
      messages: messages, session_id: "sid-1", session_key: "skey-1"
    )
    assert_equal("sid-1", transport.requested_headers["X-Hermes-Session-ID"])
    assert_equal("skey-1", transport.requested_headers["X-Hermes-Session-Key"])
  end

  it "omits session request headers when neither is given" do
    transport = ::HermesAgent::Tests::FakeTransport.new("object" => "chat.completion")
    ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    assert(transport.requested_headers.nil? || transport.requested_headers.empty?)
  end

  it "reads the response session headers onto the completion from #create" do
    transport = ::HermesAgent::Tests::FakeTransport.new(
      {"object" => "chat.completion"}, [],
      {"x-hermes-session-id" => "sid-2", "x-hermes-session-key" => "skey-2"}
    )
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).create(messages: messages)
    assert_equal("sid-2", completion.session_id)
    assert_equal("skey-2", completion.session_key)
  end

  it "sends session headers and carries response session headers onto the assembled stream completion" do
    chunks = [
      "data: {\"id\":\"c1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\"," \
      "\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"hi\"}," \
      "\"finish_reason\":\"stop\"}]}\n\n",
      "data: [DONE]\n\n",
    ]
    transport = ::HermesAgent::Tests::FakeTransport.new({}, chunks, {"x-hermes-session-id" => "sid-3"})
    completion = ::HermesAgent::Client::Resources::Chat.new(transport).stream_create(
      messages: messages, session_id: "sid-3"
    ).result
    assert_equal("sid-3", transport.requested_headers["X-Hermes-Session-ID"])
    assert_equal("sid-3", completion.session_id)
  end
end

describe "chat" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "completes a chat turn against the live gateway" do
      completion = client.chat.create(messages: [{role: "user", content: "Say hello in exactly two words."}])
      assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
      assert_equal("chat.completion", completion.object)
      choice = completion.choices.first
      assert_equal("assistant", choice.message.role)
      refute_empty(choice.message.content)
    end

    it "streams a chat turn against the live gateway" do
      deltas = []
      completion = client.chat.stream_create(messages: [{role: "user", content: "Count: one two three"}]) do |event|
        # A situational hermes.status notice may interleave; only chunks carry text.
        next if event.is_a?(::HermesAgent::Client::Entities::StreamStatus)

        assert_instance_of(::HermesAgent::Client::Entities::ChatCompletionChunk, event)
        deltas << event.delta
      end
      assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
      streamed_text = deltas.compact.join
      refute_empty(streamed_text)
      assert_equal(streamed_text, completion.choices.first.message.content)
    end

    it "surfaces tool-progress events on a tool-executing stream against the live gateway" do
      # The `date` command runs a single fast tool, unlike a directory listing
      # (which triggers a slow, timeout-prone search_files scan).
      prompt = "Please run the shell command 'date' in the terminal and tell me the output."
      progress = []
      chunks = []
      completion = client.chat.stream_create(messages: [{role: "user", content: prompt}]) do |event|
        case event
        when ::HermesAgent::Client::Entities::ChatToolProgress then progress << event
        when ::HermesAgent::Client::Entities::ChatCompletionChunk then chunks << event
        end
      end

      refute_empty(progress, "expected at least one hermes.tool.progress event")
      refute_nil(progress.first.tool)
      refute_nil(progress.first.tool_call_id)
      assert(progress.any?(&:running?), "expected a running event")
      assert(progress.any?(&:completed?), "expected a completed event")

      # Tool frames are routed out of the assembled text, which still arrives
      # via ordinary chunks.
      assert_instance_of(::HermesAgent::Client::Entities::ChatCompletion, completion)
      refute_empty(chunks)
      refute_empty(completion.choices.first.message.content)
    end

    it "denies a chat approval from inside the stream block on the same client" do
      requests = []
      answers = []
      completion = client.chat.stream_create(
        messages: [{role: "user", content: ::HermesAgent::Tests::APPROVAL_TRIGGER}]
      ) do |event|
        next unless event.is_a?(::HermesAgent::Client::Entities::ChatApprovalRequest)

        requests << event
        answers << client.runs.respond_approval(event.run_id, event.prompt, choice: "deny")
      end

      assert_equal(1, requests.size)
      request = requests.first
      assert_match(/\Achatcmpl-/, request.run_id)
      assert_equal(true, request.prompt.approval?)
      refute_nil(request.prompt.prompt_id)
      assert_includes(request.prompt.command, "rm -rf /tmp/hermes_client_approval_probe")
      assert_equal(true, answers.first.resolved?)
      assert_equal(request.prompt.prompt_id, answers.first.prompt_id)
      assert_equal("stop", completion.choices.first.finish_reason)

      # Once the turn has ended, the chatcmpl id no longer resolves.
      error = assert_raises(::HermesAgent::Client::ConflictError) do
        client.runs.respond_approval(request.run_id, request.prompt, choice: "deny")
      end
      assert_equal("not_found", error.code)
    end

    it "returns a server-generated session id and no session key when none is sent" do
      completion = client.chat.create(messages: [{role: "user", content: "Say hello."}])
      refute_nil(completion.session_id, "expected the server to generate a session id")
      refute_empty(completion.session_id)
      assert_nil(completion.session_key, "expected no session key when none was sent")
    end

    it "echoes the supplied session_id and session_key back on the completion" do
      session_id = "sid-#{::SecureRandom.hex(8)}"
      session_key = "skey-#{::SecureRandom.hex(8)}"
      completion = client.chat.create(
        messages: [{role: "user", content: "Say hello."}],
        session_id: session_id, session_key: session_key
      )
      assert_equal(session_id, completion.session_id)
      assert_equal(session_key, completion.session_key)
    end

    it "carries the session id onto the assembled completion when streaming" do
      session_id = "sid-#{::SecureRandom.hex(8)}"
      completion = client.chat.stream_create(
        messages: [{role: "user", content: "Count: one two three"}],
        session_id: session_id
      ) { |_event| nil }
      assert_equal(session_id, completion.session_id)
    end

    it "replays a repeated create carrying the same Idempotency-Key" do
      key = ::SecureRandom.uuid
      # An open-ended, high-temperature prompt makes content equality meaningful:
      # a non-deduplicated re-run would almost certainly differ.
      messages = [{role: "user", content: "Invent one surprising sentence about the sea. Be unpredictable."}]
      first = client.chat.create(messages: messages, idempotency_key: key, temperature: 1.3)
      second = client.chat.create(messages: messages, idempotency_key: key, temperature: 1.3)
      # The cached agent result is replayed, so the content is identical — yet the
      # dedup is otherwise transparent: the response id is regenerated per call.
      assert_equal(first.choices.first.message.content, second.choices.first.message.content)
      refute_equal(first.id, second.id, "expected the replayed completion to carry a freshly regenerated id")
    end
  end
end
