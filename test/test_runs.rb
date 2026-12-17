# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::RunUsage do
  it "reads the token counts" do
    usage = ::HermesAgent::Client::Entities::RunUsage.new(
      "input_tokens" => 14_010, "output_tokens" => 1, "total_tokens" => 14_011
    )
    assert_equal(14_010, usage.input_tokens)
    assert_equal(1, usage.output_tokens)
    assert_equal(14_011, usage.total_tokens)
  end

  it "returns nil for fields when absent" do
    usage = ::HermesAgent::Client::Entities::RunUsage.new({})
    assert_nil(usage.input_tokens)
    assert_nil(usage.output_tokens)
    assert_nil(usage.total_tokens)
  end
end

describe ::HermesAgent::Client::Entities::RunRuntime do
  it "reads the runtime fields" do
    runtime = ::HermesAgent::Client::Entities::RunRuntime.new(
      "provider" => "anthropic", "model" => "claude-sonnet-5-5", "route_source" => "global"
    )
    assert_equal("anthropic", runtime.provider)
    assert_equal("claude-sonnet-5-5", runtime.model)
    assert_equal("global", runtime.route_source)
  end

  it "returns nil for fields when absent" do
    runtime = ::HermesAgent::Client::Entities::RunRuntime.new({})
    assert_nil(runtime.provider)
    assert_nil(runtime.model)
    assert_nil(runtime.route_source)
  end
end

describe ::HermesAgent::Client::Entities::Run do
  let(:completed_run) do
    {
      "object" => "hermes.run",
      "model" => "hermes-test",
      "runtime" => {"provider" => "", "model" => "", "route_source" => "global"},
      "created_at" => 1_796_609_147.5735528,
      "pending_controls" => [],
      "run_id" => "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
      "status" => "completed",
      "session_id" => "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
      "admission_id" => "5353b849525949098cbb247f9c0aef71",
      "execution_generation" => 1,
      "output" => "hello",
      "usage" => {"input_tokens" => 15_540, "output_tokens" => 4, "total_tokens" => 15_544},
    }
  end
  # The minimal shape returned by create (HTTP 202).
  let(:created_run) do
    {"run_id" => "run_4cf204c0a92e4ca0b4b7c1ad8c24e119", "status" => "started", "replayed" => false}
  end
  # A run with a tool in flight: output/usage are empty, progress_at/tool present.
  let(:running_run) do
    {
      "object" => "hermes.run",
      "run_id" => "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
      "status" => "running",
      "output" => "",
      "usage" => {},
      "progress_at" => 1_796_609_150.25,
      "tool" => "terminal",
    }
  end
  # A failed run: output carries a user-facing message, usage is all zeros.
  let(:failed_run) do
    {
      "object" => "hermes.run",
      "run_id" => "run_4cf204c0a92e4ca0b4b7c1ad8c24e119",
      "status" => "failed",
      "output" => "Anthropic rejected your API key, so the model can't be reached.",
      "usage" => {"input_tokens" => 0, "output_tokens" => 0, "total_tokens" => 0},
    }
  end

  it "reads the scalar fields" do
    run = ::HermesAgent::Client::Entities::Run.new(completed_run)
    assert_equal("hermes.run", run.object)
    assert_equal("run_4cf204c0a92e4ca0b4b7c1ad8c24e119", run.run_id)
    assert_equal("completed", run.status)
    assert_in_delta(1_796_609_147.5735528, run.created_at)
    assert_equal("run_4cf204c0a92e4ca0b4b7c1ad8c24e119", run.session_id)
    assert_equal("hermes-test", run.model)
    assert_equal("5353b849525949098cbb247f9c0aef71", run.admission_id)
    assert_equal(1, run.execution_generation)
    assert_equal("hello", run.output)
  end

  it "aliases id to run_id" do
    run = ::HermesAgent::Client::Entities::Run.new(completed_run)
    assert_equal(run.run_id, run.id)
  end

  it "wraps usage in a RunUsage" do
    run = ::HermesAgent::Client::Entities::Run.new(completed_run)
    assert_instance_of(::HermesAgent::Client::Entities::RunUsage, run.usage)
    assert_equal(15_544, run.usage.total_tokens)
  end

  it "wraps runtime in a RunRuntime" do
    run = ::HermesAgent::Client::Entities::Run.new(completed_run)
    assert_instance_of(::HermesAgent::Client::Entities::RunRuntime, run.runtime)
    assert_equal("global", run.runtime.route_source)
    assert_equal("", run.runtime.provider)
  end

  it "returns nil runtime when absent" do
    assert_nil(::HermesAgent::Client::Entities::Run.new(created_run).runtime)
  end

  it "reads progress_at and tool while a tool is active" do
    run = ::HermesAgent::Client::Entities::Run.new(running_run)
    assert_in_delta(1_796_609_150.25, run.progress_at)
    assert_equal("terminal", run.tool)
  end

  it "returns an empty output and an all-nil RunUsage while running" do
    run = ::HermesAgent::Client::Entities::Run.new(running_run)
    assert_equal("", run.output)
    assert_instance_of(::HermesAgent::Client::Entities::RunUsage, run.usage)
    assert_nil(run.usage.total_tokens)
  end

  it "reads the failure message from output on a failed run" do
    run = ::HermesAgent::Client::Entities::Run.new(failed_run)
    assert_equal("failed", run.status)
    assert_equal("Anthropic rejected your API key, so the model can't be reached.", run.output)
    assert_equal(0, run.usage.total_tokens)
  end

  it "tolerates the minimal create shape" do
    run = ::HermesAgent::Client::Entities::Run.new(created_run)
    assert_equal("run_4cf204c0a92e4ca0b4b7c1ad8c24e119", run.run_id)
    assert_equal("started", run.status)
    assert_nil(run.output)
    assert_nil(run.usage)
    assert_nil(run.admission_id)
    assert_nil(run.progress_at)
    assert_nil(run.tool)
  end

  it "reads replayed? as a nilable passthrough" do
    assert_equal(false, ::HermesAgent::Client::Entities::Run.new(created_run).replayed?)
    assert_equal(true, ::HermesAgent::Client::Entities::Run.new(created_run.merge("replayed" => true)).replayed?)
    assert_nil(::HermesAgent::Client::Entities::Run.new(completed_run).replayed?)
  end

  it "has no readers for the fields removed in Hermes v0.23" do
    run = ::HermesAgent::Client::Entities::Run.new(completed_run)
    refute_respond_to(run, :updated_at)
    refute_respond_to(run, :last_event)
    refute_respond_to(run, :error)
  end

  describe "session_key" do
    it "defaults to nil" do
      assert_nil(::HermesAgent::Client::Entities::Run.new(created_run).session_key)
    end

    it "reads the header-sourced session key, keeping it out of the payload" do
      run = ::HermesAgent::Client::Entities::Run.new(created_run, session_key: "skey-1")
      assert_equal("skey-1", run.session_key)
      assert_equal(created_run, run.to_h)
      assert_nil(run["session_key"])
    end

    it "keeps session_id a body reader" do
      run = ::HermesAgent::Client::Entities::Run.new(completed_run, session_key: "skey-1")
      assert_equal("run_4cf204c0a92e4ca0b4b7c1ad8c24e119", run.session_id)
    end

    it "participates in equality and hash" do
      a = ::HermesAgent::Client::Entities::Run.new(created_run, session_key: "skey-1")
      b = ::HermesAgent::Client::Entities::Run.new(created_run, session_key: "skey-1")
      c = ::HermesAgent::Client::Entities::Run.new(created_run, session_key: "skey-2")
      d = ::HermesAgent::Client::Entities::Run.new(created_run)
      assert_equal(a, b)
      assert_equal(a.hash, b.hash)
      refute_equal(a, c)
      refute_equal(a, d)
    end

    it "is frozen" do
      assert_predicate(::HermesAgent::Client::Entities::Run.new(created_run, session_key: "k"), :frozen?)
    end
  end
end

describe "RunStop" do
  it "no longer exists (stop returns a Run)" do
    refute(::HermesAgent::Client::Entities.const_defined?(:RunStop, false))
  end
end

describe ::HermesAgent::Client::Entities::RunApprovalResponse do
  it "reads the fields" do
    resp = ::HermesAgent::Client::Entities::RunApprovalResponse.new(
      "object" => "hermes.run.approval_response", "run_id" => "run_1", "choice" => "deny", "resolved" => 1
    )
    assert_equal("hermes.run.approval_response", resp.object)
    assert_equal("run_1", resp.run_id)
    assert_equal("deny", resp.choice)
    assert_equal(1, resp.resolved)
  end

  it "returns nil for fields when absent" do
    resp = ::HermesAgent::Client::Entities::RunApprovalResponse.new({})
    assert_nil(resp.object)
    assert_nil(resp.run_id)
    assert_nil(resp.choice)
    assert_nil(resp.resolved)
  end
end

describe ::HermesAgent::Client::Resources::Runs do
  let(:transport) do
    ::HermesAgent::Tests::FakeTransport.new("run_id" => "run_1", "status" => "started")
  end
  let(:stop_transport) do
    ::HermesAgent::Tests::FakeTransport.new("run_id" => "run_1", "status" => "stopping", "admission_id" => "adm_1")
  end
  let(:approval_transport) do
    ::HermesAgent::Tests::FakeTransport.new(
      "object" => "hermes.run.approval_response", "run_id" => "run_1", "choice" => "deny", "resolved" => 1
    )
  end

  it "posts to the /v1/runs path" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hello")
    assert_equal("/v1/runs", transport.requested_path)
  end

  it "sends the input in the request body" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hello")
    assert_equal("hello", transport.requested_body[:input])
  end

  it "omits model, provider, and model_options when not given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hello")
    refute(transport.requested_body.key?(:model))
    refute(transport.requested_body.key?(:provider))
    refute(transport.requested_body.key?(:model_options))
  end

  it "sends model, provider, and model_options when given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(
      input: "hello", model: "fast", provider: "openrouter", model_options: {reasoning_effort: "low"}
    )
    assert_equal("fast", transport.requested_body[:model])
    assert_equal("openrouter", transport.requested_body[:provider])
    assert_equal({reasoning_effort: "low"}, transport.requested_body[:model_options])
  end

  it "declares model, provider, and model_options keywords on #create" do
    params = ::HermesAgent::Client::Resources::Runs.instance_method(:create).parameters
    [:model, :provider, :model_options].each { |kw| assert_includes(params, [:key, kw]) }
  end

  it "omits the optional fields when not given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hello")
    refute(transport.requested_body.key?(:instructions))
    refute(transport.requested_body.key?(:conversation_history))
    refute(transport.requested_body.key?(:previous_response_id))
    refute(transport.requested_body.key?(:session_id))
  end

  it "sends instructions when given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", instructions: "be terse")
    assert_equal("be terse", transport.requested_body[:instructions])
  end

  it "sends conversation_history when given" do
    history = [{"role" => "user", "content" => "earlier"}]
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", conversation_history: history)
    assert_equal(history, transport.requested_body[:conversation_history])
  end

  it "sends previous_response_id when chaining a stored response" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", previous_response_id: "resp_0")
    assert_equal("resp_0", transport.requested_body[:previous_response_id])
  end

  it "sends session_id when given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", session_id: "sess-1")
    assert_equal("sess-1", transport.requested_body[:session_id])
  end

  it "sends session_key as an X-Hermes-Session-Key request header, not in the body" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", session_key: "skey-1")
    assert_equal({"X-Hermes-Session-Key" => "skey-1"}, transport.requested_headers)
    refute(transport.requested_body.key?(:session_key))
  end

  it "sends the idempotency_key as an Idempotency-Key header alongside the session key" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(
      input: "hi", session_key: "skey-1", idempotency_key: "abc-123"
    )
    assert_equal({"X-Hermes-Session-Key" => "skey-1", "Idempotency-Key" => "abc-123"}, transport.requested_headers)
    refute(transport.requested_body.key?(:idempotency_key))
  end

  it "sends no request headers when neither session_key nor idempotency_key is given" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi")
    assert(transport.requested_headers.nil? || transport.requested_headers.empty?)
  end

  it "merges extra keyword arguments into the body" do
    ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi", temperature: 0.2)
    assert_in_delta(0.2, transport.requested_body[:temperature])
  end

  it "wraps the create response in a Run entity" do
    run = ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hello")
    assert_instance_of(::HermesAgent::Client::Entities::Run, run)
    assert_equal("run_1", run.run_id)
    assert_equal("started", run.status)
  end

  it "reads the echoed X-Hermes-Session-Key response header onto Run#session_key" do
    keyed = ::HermesAgent::Tests::FakeTransport.new(
      {"run_id" => "run_1", "status" => "started", "replayed" => false}, [],
      {"x-hermes-session-key" => "skey-1"}
    )
    run = ::HermesAgent::Client::Resources::Runs.new(keyed).create(input: "hi", session_key: "skey-1")
    assert_equal("skey-1", run.session_key)
    assert_equal({"run_id" => "run_1", "status" => "started", "replayed" => false}, run.to_h)
  end

  it "returns a nil session_key on create when the header is absent" do
    run = ::HermesAgent::Client::Resources::Runs.new(transport).create(input: "hi")
    assert_nil(run.session_key)
  end

  it "gets a run by id and wraps it in a Run entity" do
    getter = ::HermesAgent::Tests::FakeTransport.new("run_id" => "run_1", "status" => "completed")
    run = ::HermesAgent::Client::Resources::Runs.new(getter).get("run_1")
    assert_equal("/v1/runs/run_1", getter.requested_path)
    assert_instance_of(::HermesAgent::Client::Entities::Run, run)
    assert_equal("completed", run.status)
  end

  it "posts to the /v1/runs/{id}/stop path" do
    ::HermesAgent::Client::Resources::Runs.new(stop_transport).stop("run_1")
    assert_equal("/v1/runs/run_1/stop", stop_transport.requested_path)
  end

  it "wraps the stop response in a Run entity" do
    run = ::HermesAgent::Client::Resources::Runs.new(stop_transport).stop("run_1")
    assert_instance_of(::HermesAgent::Client::Entities::Run, run)
    assert_equal("run_1", run.run_id)
    assert_equal("stopping", run.status)
    assert_equal("adm_1", run.admission_id)
    assert_nil(run.session_key)
  end

  it "wraps the full poll projection a stop returns for a queued or terminal run" do
    cancelled = ::HermesAgent::Tests::FakeTransport.new(
      "object" => "hermes.run", "run_id" => "run_1", "status" => "cancelled", "admission_id" => "adm_1",
      "execution_generation" => 1, "output" => "", "usage" => {"input_tokens" => 5, "total_tokens" => 5},
      "pending_controls" => []
    )
    run = ::HermesAgent::Client::Resources::Runs.new(cancelled).stop("run_1")
    assert_equal("cancelled", run.status)
    assert_equal("", run.output)
    assert_equal(5, run.usage.total_tokens)
  end

  it "posts to the /v1/runs/{id}/approval path with the choice" do
    ::HermesAgent::Client::Resources::Runs.new(approval_transport).respond_approval("run_1", choice: "deny")
    assert_equal("/v1/runs/run_1/approval", approval_transport.requested_path)
    assert_equal("deny", approval_transport.requested_body[:choice])
  end

  it "wraps the approval response in a RunApprovalResponse entity" do
    resp = ::HermesAgent::Client::Resources::Runs.new(approval_transport).respond_approval("run_1", choice: "deny")
    assert_instance_of(::HermesAgent::Client::Entities::RunApprovalResponse, resp)
    assert_equal("hermes.run.approval_response", resp.object)
    assert_equal("deny", resp.choice)
    assert_equal(1, resp.resolved)
  end
end

describe ::HermesAgent::Client::Entities::RunEvent do
  it "reads the common envelope fields" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "message.delta", "run_id" => "run_1", "timestamp" => 1_779_510_796.5, "seq" => 4
    )
    assert_equal("message.delta", event.event)
    assert_equal("run_1", event.run_id)
    assert_in_delta(1_779_510_796.5, event.timestamp)
    assert_equal(4, event.seq)
  end

  it "reads a tool.started event" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "tool.started", "tool" => "terminal", "preview" => "sleep 10", "tool_call_id" => "toolu_01"
    )
    assert_equal("terminal", event.tool)
    assert_equal("sleep 10", event.preview)
    assert_equal("toolu_01", event.tool_call_id)
  end

  it "reads a tool.completed event, including the error result flag" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "tool.completed", "tool" => "terminal", "duration" => 0, "error" => false,
      "tool_call_id" => "toolu_01", "preview" => ""
    )
    assert_equal("terminal", event.tool)
    assert_equal(0, event.duration)
    assert_equal("toolu_01", event.tool_call_id)
    assert_equal(false, event.error?)
    # The boolean tool-result flag does not leak through the string #error reader.
    assert_nil(event.error)
  end

  it "reads a message.delta event" do
    event = ::HermesAgent::Client::Entities::RunEvent.new("event" => "message.delta", "delta" => "Hel")
    assert_equal("Hel", event.delta)
  end

  it "reads a message.interim event" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "message.interim", "text" => "Let me check the date.", "already_streamed" => true
    )
    assert_equal("Let me check the date.", event.text)
    assert_equal(true, event.already_streamed?)
  end

  it "reads a run.completed event, wrapping usage in a RunUsage" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "run.completed", "output" => "Hello",
      "usage" => {"input_tokens" => 10, "output_tokens" => 1, "total_tokens" => 11},
      "runtime" => {"provider" => "anthropic", "model" => "claude-sonnet-5-5", "route_source" => "global"},
      "completed" => true, "partial" => false, "interrupted" => false
    )
    assert_equal("Hello", event.output)
    assert_instance_of(::HermesAgent::Client::Entities::RunUsage, event.usage)
    assert_equal(11, event.usage.total_tokens)
    assert_instance_of(::HermesAgent::Client::Entities::RunRuntime, event.runtime)
    assert_equal("anthropic", event.runtime.provider)
    assert_equal(true, event.completed?)
    assert_equal(false, event.partial?)
    assert_equal(false, event.interrupted?)
    assert_nil(event.pending_steer)
  end

  it "reads a run.cancelled event's exit reason and leftover steer" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "run.cancelled", "completed" => false, "partial" => false, "interrupted" => true,
      "turn_exit_reason" => "interrupted_by_user", "pending_steer" => "also check the logs"
    )
    assert_equal(false, event.completed?)
    assert_equal(true, event.interrupted?)
    assert_equal("interrupted_by_user", event.turn_exit_reason)
    assert_equal("also check the logs", event.pending_steer)
  end

  it "reads a run.interrupted event's error message" do
    event = ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.interrupted", "error" => "gateway shutdown")
    assert_equal("gateway shutdown", event.error)
    assert_nil(event.error?)
  end

  it "reads a run.queued event's message" do
    event = ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.queued", "message" => "Queued behind 1 run")
    assert_equal("Queued behind 1 run", event.message)
  end

  it "reads a replay.truncated event, which has no seq" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "replay.truncated", "run_id" => "run_1", "timestamp" => 1.0,
      "oldest_retained_seq" => 40, "requested_seq" => 3
    )
    assert_equal(40, event.oldest_retained_seq)
    assert_equal(3, event.requested_seq)
    assert_nil(event.seq)
  end

  it "returns nil requested_seq on a replay.truncated event without a resume point" do
    event = ::HermesAgent::Client::Entities::RunEvent.new("event" => "replay.truncated", "oldest_retained_seq" => 40)
    assert_equal(40, event.oldest_retained_seq)
    assert_nil(event.requested_seq)
  end

  it "reads a run.failed event's error message as a string" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "run.failed", "run_id" => "run_1", "timestamp" => 1_779_510_796.5,
      "error" => "Gemini HTTP 400 (INVALID_ARGUMENT): API key not valid. Please pass a valid API key."
    )
    assert_equal("run.failed", event.event)
    assert_equal(
      "Gemini HTTP 400 (INVALID_ARGUMENT): API key not valid. Please pass a valid API key.",
      event.error
    )
    # error? is the tool-result boolean; a run.failed message must not surface there.
    assert_nil(event.error?)
  end

  it "reads an approval.request event" do
    event = ::HermesAgent::Client::Entities::RunEvent.new(
      "event" => "approval.request", "command" => "rm -rf /tmp/x", "description" => "Delete files",
      "choices" => ["once", "deny", "session", "always"]
    )
    assert_equal("rm -rf /tmp/x", event.command)
    assert_equal("Delete files", event.description)
    assert_equal(["once", "deny", "session", "always"], event.choices)
  end

  it "has no readers for the fields removed in Hermes v0.23" do
    event = ::HermesAgent::Client::Entities::RunEvent.new({})
    [:pattern_key, :pattern_keys, :choice, :resolved].each { |name| refute_respond_to(event, name) }
  end

  it "returns nil for fields when absent" do
    event = ::HermesAgent::Client::Entities::RunEvent.new({})
    assert_nil(event.event)
    assert_nil(event.usage)
    assert_nil(event.output)
    assert_nil(event.tool)
    assert_nil(event.error?)
    assert_nil(event.error)
    assert_nil(event.choices)
    assert_nil(event.seq)
    assert_nil(event.tool_call_id)
    assert_nil(event.completed?)
    assert_nil(event.partial?)
    assert_nil(event.interrupted?)
    assert_nil(event.turn_exit_reason)
    assert_nil(event.runtime)
    assert_nil(event.pending_steer)
    assert_nil(event.message)
    assert_nil(event.oldest_retained_seq)
    assert_nil(event.requested_seq)
    assert_nil(event.text)
    assert_nil(event.already_streamed?)
  end

  describe ".terminal" do
    it "returns the last run.* lifecycle event" do
      events = [
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "message.delta", "delta" => "Hi"),
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.completed", "output" => "Hi"),
      ]
      terminal = ::HermesAgent::Client::Entities::RunEvent.terminal(events)
      assert_equal("run.completed", terminal.event)
      assert_equal("Hi", terminal.output)
    end

    it "returns nil when no run.* event is present" do
      events = [::HermesAgent::Client::Entities::RunEvent.new("event" => "message.delta", "delta" => "Hi")]
      assert_nil(::HermesAgent::Client::Entities::RunEvent.terminal(events))
    end

    it "does not treat run.steered or run.queued as terminal" do
      events = [
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.queued", "message" => "Queued"),
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "message.delta", "delta" => "Hi"),
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.steered", "accepted" => true),
      ]
      assert_nil(::HermesAgent::Client::Entities::RunEvent.terminal(events))
    end

    it "returns a run.interrupted event" do
      events = [
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "message.delta", "delta" => "Hi"),
        ::HermesAgent::Client::Entities::RunEvent.new("event" => "run.interrupted", "error" => "shutdown"),
      ]
      assert_equal("run.interrupted", ::HermesAgent::Client::Entities::RunEvent.terminal(events).event)
    end

    it "returns each terminal type" do
      ["run.completed", "run.cancelled", "run.failed", "run.interrupted"].each do |name|
        events = [::HermesAgent::Client::Entities::RunEvent.new("event" => name)]
        assert_equal(name, ::HermesAgent::Client::Entities::RunEvent.terminal(events)&.event)
      end
    end
  end
end

describe "Resources::Runs#stream_events" do
  def frame(hash)
    "data: #{::JSON.generate(hash)}\n\n"
  end

  let(:stream_chunks) do
    [
      frame("event" => "message.delta", "run_id" => "run_1", "timestamp" => 1.0, "delta" => "Hel"),
      frame("event" => "message.delta", "run_id" => "run_1", "timestamp" => 1.1, "delta" => "lo"),
      frame("event" => "run.completed", "run_id" => "run_1", "timestamp" => 2.0, "output" => "Hello",
            "usage" => {"input_tokens" => 10, "output_tokens" => 1, "total_tokens" => 11}),
    ]
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new({}, stream_chunks) }

  it "gets the run's events path" do
    ::HermesAgent::Client::Resources::Runs.new(transport).stream_events("run_1").result
    assert_equal("/v1/runs/run_1/events", transport.requested_path)
  end

  it "sends no query string when after is nil" do
    ::HermesAgent::Client::Resources::Runs.new(transport).stream_events("run_1", after: nil).result
    assert_equal("/v1/runs/run_1/events", transport.requested_path)
  end

  it "resumes after a seq with the last_seq query parameter" do
    ::HermesAgent::Client::Resources::Runs.new(transport).stream_events("run_1", after: 5).result
    assert_equal("/v1/runs/run_1/events?last_seq=5", transport.requested_path)
  end

  it "returns a nil result when the stream ends with no terminal event" do
    chunks = [
      frame("event" => "message.delta", "run_id" => "run_1", "seq" => 0, "delta" => "Hel"),
      frame("event" => "message.delta", "run_id" => "run_1", "seq" => 1, "delta" => "lo"),
    ]
    fake = ::HermesAgent::Tests::FakeTransport.new({}, chunks)
    terminal = ::HermesAgent::Client::Resources::Runs.new(fake).stream_events("run_1") { |_event| nil }
    assert_nil(terminal)
  end

  it "returns the terminal event of a resumed stream" do
    chunks = [
      ": open\n\n",
      "id: 3\n#{frame('event' => 'message.delta', 'run_id' => 'run_1', 'seq' => 3, 'delta' => 'lo')}",
      "id: 4\n#{frame('event' => 'run.completed', 'run_id' => 'run_1', 'seq' => 4, 'output' => 'Hello')}",
      ": stream closed\n\n",
    ]
    fake = ::HermesAgent::Tests::FakeTransport.new({}, chunks)
    seqs = []
    terminal = ::HermesAgent::Client::Resources::Runs.new(fake).stream_events("run_1", after: 2) do |event|
      seqs << event.seq
    end
    assert_equal([3, 4], seqs)
    assert_equal("run.completed", terminal.event)
    assert_equal(4, terminal.seq)
  end

  it "yields a replay.truncated event as an ordinary event" do
    chunks = [
      frame("event" => "replay.truncated", "run_id" => "run_1", "timestamp" => 1.0,
            "oldest_retained_seq" => 40, "requested_seq" => 3),
      "id: 40\n#{frame('event' => 'run.completed', 'run_id' => 'run_1', 'seq' => 40, 'output' => 'Hello')}",
    ]
    fake = ::HermesAgent::Tests::FakeTransport.new({}, chunks)
    events = []
    terminal = ::HermesAgent::Client::Resources::Runs.new(fake).stream_events("run_1", after: 3) do |event|
      events << event
    end
    assert_equal("replay.truncated", events.first.event)
    assert_equal(40, events.first.oldest_retained_seq)
    assert_equal(3, events.first.requested_seq)
    assert_nil(events.first.seq)
    assert_equal("run.completed", terminal.event)
  end

  it "yields RunEvent events and returns the terminal event (block form)" do
    deltas = []
    terminal = ::HermesAgent::Client::Resources::Runs.new(transport).stream_events("run_1") do |event|
      assert_instance_of(::HermesAgent::Client::Entities::RunEvent, event)
      deltas << event.delta if event.delta
    end
    assert_equal(["Hel", "lo"], deltas)
    assert_instance_of(::HermesAgent::Client::Entities::RunEvent, terminal)
    assert_equal("run.completed", terminal.event)
    assert_equal("Hello", terminal.output)
    assert_equal(11, terminal.usage.total_tokens)
  end

  it "returns a Stream the caller can iterate (enumerator form)" do
    stream = ::HermesAgent::Client::Resources::Runs.new(transport).stream_events("run_1")
    assert_instance_of(::HermesAgent::Client::Stream, stream)
    text = stream.each.filter_map(&:delta).join
    assert_equal("Hello", text)
    assert_equal("run.completed", stream.result.event)
  end
end

describe "runs" do
  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(base_url: "http://127.0.0.1:8642")
    assert_instance_of(::HermesAgent::Client::Resources::Runs, client.runs)
  end

  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    # A run is server-side asynchronous: create returns immediately and the run
    # progresses in the background. Poll get until the yielded run satisfies the
    # given condition (or time out), so the assertions can inspect it.
    def poll_until(run_id, timeout: 30.0, interval: 0.5)
      deadline = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) + timeout
      loop do
        run = client.runs.get(run_id)
        return run if yield(run)
        if ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) > deadline
          flunk("run #{run_id} did not satisfy the poll condition within #{timeout}s (last: #{run.status})")
        end
        sleep(interval)
      end
    end

    TERMINAL_STATUSES = ["completed", "cancelled", "failed", "interrupted"].freeze

    def poll_until_terminal(run_id, **)
      poll_until(run_id, **) { |run| TERMINAL_STATUSES.include?(run.status) }
    end

    it "creates a run and polls it to completion against the live gateway" do
      # A fresh session key per run, so no stored history carries over.
      session_key = "hermes-client-test-#{::SecureRandom.hex(8)}"
      created = client.runs.create(input: "Say hello in exactly two words.", session_key: session_key)
      assert_instance_of(::HermesAgent::Client::Entities::Run, created)
      # Create returns immediately with the minimal accepted run.
      refute_nil(created.run_id)
      assert_equal(created.run_id, created.id)
      assert_equal("started", created.status)
      assert_equal(false, created.replayed?)
      # The server echoes the session key in the X-Hermes-Session-Key header.
      assert_equal(session_key, created.session_key)

      run = poll_until_terminal(created.run_id)
      assert_equal(created.run_id, run.run_id)
      assert_equal("hermes.run", run.object)
      assert_equal("completed", run.status)
      refute_nil(run.admission_id)
      assert_kind_of(::Integer, run.execution_generation)
      assert_nil(run.session_key)
      refute_empty(run.output)
      assert_instance_of(::HermesAgent::Client::Entities::RunUsage, run.usage)
      assert_operator(run.usage.total_tokens, :>, 0)
    end

    it "stops a run against the live gateway, resolving it to cancelled" do
      # Induce a single `sleep` terminal tool call: it holds the run alive for
      # a deterministic window while burning wall-clock, not tokens, so an
      # immediate stop reliably lands mid-run at near-zero cost. `sleep` is not
      # an approval-gated command.
      created = client.runs.create(
        input: "Please run the shell command 'sleep 10' in the terminal, then tell me it finished."
      )
      stopped = client.runs.stop(created.run_id)
      assert_instance_of(::HermesAgent::Client::Entities::Run, stopped)
      assert_equal(created.run_id, stopped.run_id)
      # A live run acknowledges "stopping"; a stop that lands while the run is
      # still queued cancels it at once and returns the full projection.
      assert_includes(["stopping", "cancelled"], stopped.status)

      # Stop is cooperative: the run then resolves to a terminal cancelled.
      run = poll_until_terminal(created.run_id)
      assert_equal("cancelled", run.status)
    end

    it "streams a run's events to completion against the live gateway" do
      created = client.runs.create(input: "Say hello in exactly two words.")
      events = []
      terminal = client.runs.stream_events(created.run_id) do |event|
        assert_instance_of(::HermesAgent::Client::Entities::RunEvent, event)
        events << event
      end
      refute_empty(events)
      assert_instance_of(::HermesAgent::Client::Entities::RunEvent, terminal)
      assert_equal("run.completed", terminal.event)
      assert_equal(true, terminal.completed?)
      refute_empty(terminal.output)
      assert_instance_of(::HermesAgent::Client::Entities::RunUsage, terminal.usage)
      assert_operator(terminal.usage.total_tokens, :>, 0)

      # Resume: re-read the same run's backlog after its first event. No new
      # model call; the backlog is replayed from the server's event buffer.
      seqs = events.map(&:seq)
      assert_operator(seqs.size, :>=, 2)
      resumed_seqs = []
      resumed_terminal = client.runs.stream_events(created.run_id, after: seqs.first) do |event|
        resumed_seqs << event.seq
      end
      assert_equal(seqs.drop(1), resumed_seqs)
      assert_equal(terminal.event, resumed_terminal.event)
      assert_equal(terminal.seq, resumed_terminal.seq)
    end

    it "raises NotFoundError when getting an unknown run id" do
      assert_raises(::HermesAgent::Client::NotFoundError) do
        client.runs.get("run_#{'0' * 32}")
      end
    end

    # The approval gate only fires when the gateway profile is in
    # `approvals.mode: manual` with a non-container backend (hermes-test is).
    # `rm -rf /tmp/<throwaway>` matches the recursive-delete dangerous pattern
    # but is harmless even if executed, and is not on the hardline blocklist.
    APPROVAL_TRIGGER = "Please run the shell command 'rm -rf /tmp/hermes_client_approval_probe' in the terminal."

    it "denies a parked approval, and the run still completes" do
      created = client.runs.create(input: APPROVAL_TRIGGER)
      parked = poll_until(created.run_id) { |run| run.status == "waiting_for_approval" }
      assert_equal("waiting_for_approval", parked.status)

      resp = client.runs.respond_approval(created.run_id, choice: "deny")
      assert_instance_of(::HermesAgent::Client::Entities::RunApprovalResponse, resp)
      assert_equal("hermes.run.approval_response", resp.object)
      assert_equal(created.run_id, resp.run_id)
      assert_equal("deny", resp.choice)
      assert_operator(resp.resolved, :>=, 1)

      # Deny is not a failure: the agent aborts the command but the run resolves
      # to completed.
      run = poll_until_terminal(created.run_id)
      assert_equal("completed", run.status)
    end

    # Approving actually EXECUTES the gated command, so this is opt-in: a tester
    # sets HERMES_CLIENT_INTEGRATION_APPROVE to run it. Uses `once` (no config
    # mutation, unlike `always`/`session`) against a throwaway /tmp path.
    if ENV["HERMES_CLIENT_INTEGRATION_APPROVE"]
      it "approves a parked approval with once, and the run completes" do
        created = client.runs.create(input: APPROVAL_TRIGGER)
        parked = poll_until(created.run_id) { |run| run.status == "waiting_for_approval" }
        assert_equal("waiting_for_approval", parked.status)

        resp = client.runs.respond_approval(created.run_id, choice: "once")
        assert_instance_of(::HermesAgent::Client::Entities::RunApprovalResponse, resp)
        assert_equal("once", resp.choice)
        assert_operator(resp.resolved, :>=, 1)

        run = poll_until_terminal(created.run_id)
        assert_equal("completed", run.status)
      end
    end
  end
end
