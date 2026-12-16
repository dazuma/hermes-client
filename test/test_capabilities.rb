# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::Auth do
  it "reads the auth fields" do
    auth = ::HermesAgent::Client::Entities::Auth.new("type" => "bearer", "required" => true)
    assert_equal("bearer", auth.type)
    assert_equal(true, auth.required?)
  end

  it "returns nil for fields when absent" do
    auth = ::HermesAgent::Client::Entities::Auth.new({})
    assert_nil(auth.type)
    assert_nil(auth.required?)
  end
end

describe ::HermesAgent::Client::Entities::Runtime do
  it "reads the runtime fields" do
    runtime = ::HermesAgent::Client::Entities::Runtime.new(
      "mode" => "server_agent",
      "tool_execution" => "server",
      "split_runtime" => false,
      "description" => "The API server creates a server-side Hermes AIAgent."
    )
    assert_equal("server_agent", runtime.mode)
    assert_equal("server", runtime.tool_execution)
    assert_equal(false, runtime.split_runtime?)
    assert_equal("The API server creates a server-side Hermes AIAgent.", runtime.description)
  end

  it "returns nil for string fields and false for the boolean flag when absent" do
    runtime = ::HermesAgent::Client::Entities::Runtime.new({})
    assert_nil(runtime.mode)
    assert_nil(runtime.tool_execution)
    assert_equal(false, runtime.split_runtime?)
    assert_nil(runtime.description)
  end
end

describe ::HermesAgent::Client::Entities::RunsIdempotency do
  it "reads the runs idempotency fields" do
    idempotency = ::HermesAgent::Client::Entities::RunsIdempotency.new(
      "supported" => true, "durable" => true, "retention_seconds" => 86_400
    )
    assert_equal(true, idempotency.supported?)
    assert_equal(true, idempotency.durable?)
    assert_equal(86_400, idempotency.retention_seconds)
  end

  it "defaults absent flags to false and the retention to nil" do
    idempotency = ::HermesAgent::Client::Entities::RunsIdempotency.new({})
    assert_equal(false, idempotency.supported?)
    assert_equal(false, idempotency.durable?)
    assert_nil(idempotency.retention_seconds)
  end
end

describe ::HermesAgent::Client::Entities::Features do
  # The v0.23.6 `features` body from the wire reference.
  let(:features_hash) do
    {
      "chat_completions" => true,
      "chat_completions_streaming" => true,
      "responses_api" => true,
      "responses_streaming" => true,
      "run_submission" => true,
      "runs_idempotency" => {"supported" => true, "durable" => true, "retention_seconds" => 86_400},
      "run_status" => true,
      "run_events_sse" => true,
      "run_stop" => true,
      "run_steer" => true,
      "run_approval_response" => true,
      "tool_progress_events" => true,
      "approval_events" => true,
      "session_resources" => true,
      "model_options" => true,
      "session_chat" => true,
      "session_chat_streaming" => true,
      "session_fork" => true,
      "session_model_lock" => true,
      "reasoning_streaming" => true,
      "admin_config_rw" => false,
      "jobs_admin" => false,
      "memory_write_api" => false,
      "skills_api" => true,
      "audio_api" => false,
      "realtime_voice" => false,
      "session_continuity_header" => "X-Hermes-Session-Id",
      "session_key_header" => "X-Hermes-Session-Key",
      "run_unknown_resolution" => true,
      "cors" => false,
    }
  end

  it "reads each boolean feature flag" do
    features = ::HermesAgent::Client::Entities::Features.new(features_hash)
    assert_equal(true, features.chat_completions?)
    assert_equal(true, features.chat_completions_streaming?)
    assert_equal(true, features.responses_api?)
    assert_equal(true, features.responses_streaming?)
    assert_equal(true, features.run_submission?)
    assert_equal(true, features.run_status?)
    assert_equal(true, features.run_events_sse?)
    assert_equal(true, features.run_stop?)
    assert_equal(true, features.run_approval_response?)
    assert_equal(true, features.tool_progress_events?)
    assert_equal(true, features.approval_events?)
    assert_equal(false, features.cors?)
  end

  it "reads each boolean feature flag added in v0.23" do
    features = ::HermesAgent::Client::Entities::Features.new(features_hash)
    assert_equal(true, features.run_steer?)
    assert_equal(true, features.run_unknown_resolution?)
    assert_equal(true, features.session_resources?)
    assert_equal(true, features.model_options?)
    assert_equal(true, features.session_chat?)
    assert_equal(true, features.session_chat_streaming?)
    assert_equal(true, features.session_fork?)
    assert_equal(true, features.session_model_lock?)
    assert_equal(true, features.reasoning_streaming?)
    assert_equal(false, features.admin_config_rw?)
    assert_equal(false, features.jobs_admin?)
    assert_equal(false, features.memory_write_api?)
    assert_equal(true, features.skills_api?)
    assert_equal(false, features.audio_api?)
    assert_equal(false, features.realtime_voice?)
  end

  it "wraps runs_idempotency in a RunsIdempotency entity" do
    features = ::HermesAgent::Client::Entities::Features.new(features_hash)
    idempotency = features.runs_idempotency
    assert_instance_of(::HermesAgent::Client::Entities::RunsIdempotency, idempotency)
    assert_equal(true, idempotency.durable?)
    assert_equal(86_400, idempotency.retention_seconds)
  end

  it "reads the session header names" do
    features = ::HermesAgent::Client::Entities::Features.new(features_hash)
    assert_equal("X-Hermes-Session-Id", features.session_continuity_header)
    assert_equal("X-Hermes-Session-Key", features.session_key_header)
  end

  it "defaults absent boolean features to false and absent other fields to nil" do
    features = ::HermesAgent::Client::Entities::Features.new({})
    assert_equal(false, features.chat_completions?)
    assert_equal(false, features.cors?)
    assert_equal(false, features.run_steer?)
    assert_equal(false, features.run_unknown_resolution?)
    assert_equal(false, features.session_resources?)
    assert_equal(false, features.model_options?)
    assert_equal(false, features.session_chat?)
    assert_equal(false, features.session_chat_streaming?)
    assert_equal(false, features.session_fork?)
    assert_equal(false, features.session_model_lock?)
    assert_equal(false, features.reasoning_streaming?)
    assert_equal(false, features.admin_config_rw?)
    assert_equal(false, features.jobs_admin?)
    assert_equal(false, features.memory_write_api?)
    assert_equal(false, features.skills_api?)
    assert_equal(false, features.audio_api?)
    assert_equal(false, features.realtime_voice?)
    assert_nil(features.runs_idempotency)
    assert_nil(features.session_continuity_header)
    assert_nil(features.session_key_header)
  end
end

describe ::HermesAgent::Client::Entities::Endpoint do
  it "reads the method and path, exposing method as http_method" do
    endpoint = ::HermesAgent::Client::Entities::Endpoint.new("method" => "GET", "path" => "/v1/models")
    assert_equal("GET", endpoint.http_method)
    assert_equal("/v1/models", endpoint.path)
  end

  it "does not shadow Object#method" do
    endpoint = ::HermesAgent::Client::Entities::Endpoint.new("method" => "GET", "path" => "/v1/models")
    assert_kind_of(::Method, endpoint.method(:path))
  end

  it "returns nil for fields when absent" do
    endpoint = ::HermesAgent::Client::Entities::Endpoint.new({})
    assert_nil(endpoint.http_method)
    assert_nil(endpoint.path)
  end
end

describe ::HermesAgent::Client::Entities::Capabilities do
  # Abridged from the wire reference's v0.23.6 `/v1/capabilities` body; the
  # endpoints map is complete.
  let(:payload) do
    {
      "object" => "hermes.api_server.capabilities",
      "platform" => "hermes-agent",
      "model" => "hermes-test",
      "auth" => {"type" => "bearer", "required" => true},
      "runtime" => {"mode" => "server_agent", "tool_execution" => "server", "split_runtime" => false},
      "features" => {
        "chat_completions" => true,
        "runs_idempotency" => {"supported" => true, "durable" => true, "retention_seconds" => 86_400},
        "run_steer" => true,
        "cors" => false,
      },
      "endpoints" => {
        "health" => {"method" => "GET", "path" => "/health"},
        "health_detailed" => {"method" => "GET", "path" => "/health/detailed"},
        "models" => {"method" => "GET", "path" => "/v1/models"},
        "model_options" => {"method" => "GET", "path" => "/api/model/options"},
        "chat_completions" => {"method" => "POST", "path" => "/v1/chat/completions"},
        "responses" => {"method" => "POST", "path" => "/v1/responses"},
        "runs" => {"method" => "POST", "path" => "/v1/runs"},
        "run_status" => {"method" => "GET", "path" => "/v1/runs/{run_id}"},
        "run_events" => {"method" => "GET", "path" => "/v1/runs/{run_id}/events"},
        "run_approval" => {"method" => "POST", "path" => "/v1/runs/{run_id}/approval"},
        "run_steer" => {"method" => "POST", "path" => "/v1/runs/{run_id}/steer"},
        "run_unknown_resolution" => {"method" => "POST", "path" => "/v1/runs/{run_id}/resolve-unknown"},
        "run_stop" => {"method" => "POST", "path" => "/v1/runs/{run_id}/stop"},
        "skills" => {"method" => "GET", "path" => "/v1/skills"},
        "toolsets" => {"method" => "GET", "path" => "/v1/toolsets"},
        "sessions" => {"method" => "GET", "path" => "/api/sessions"},
        "session_create" => {"method" => "POST", "path" => "/api/sessions"},
        "session" => {"method" => "GET", "path" => "/api/sessions/{session_id}"},
        "session_update" => {"method" => "PATCH", "path" => "/api/sessions/{session_id}"},
        "session_delete" => {"method" => "DELETE", "path" => "/api/sessions/{session_id}"},
        "session_messages" => {"method" => "GET", "path" => "/api/sessions/{session_id}/messages"},
        "session_fork" => {"method" => "POST", "path" => "/api/sessions/{session_id}/fork"},
        "session_chat" => {"method" => "POST", "path" => "/api/sessions/{session_id}/chat"},
        "session_chat_stream" => {"method" => "POST", "path" => "/api/sessions/{session_id}/chat/stream"},
        "session_model_lock" => {"method" => "POST", "path" => "/api/sessions/{session_id}/model"},
      },
    }
  end

  it "reads the scalar fields" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    assert_equal("hermes.api_server.capabilities", caps.object)
    assert_equal("hermes-agent", caps.platform)
    assert_equal("hermes-test", caps.model)
  end

  it "wraps auth in an Auth entity" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    assert_instance_of(::HermesAgent::Client::Entities::Auth, caps.auth)
    assert_equal("bearer", caps.auth.type)
  end

  it "wraps runtime in a Runtime entity" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    assert_instance_of(::HermesAgent::Client::Entities::Runtime, caps.runtime)
    assert_equal("server_agent", caps.runtime.mode)
  end

  it "wraps features in a Features entity" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    assert_instance_of(::HermesAgent::Client::Entities::Features, caps.features)
    assert_equal(true, caps.features.chat_completions?)
    assert_equal(true, caps.features.run_steer?)
    assert_equal(true, caps.features.runs_idempotency.supported?)
  end

  it "wraps each endpoint value in an Endpoint entity, keyed by name" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    endpoints = caps.endpoints
    assert_kind_of(::Hash, endpoints)
    assert_equal(payload["endpoints"].keys, endpoints.keys)
    assert(endpoints.values.all?(::HermesAgent::Client::Entities::Endpoint))
    assert_equal("/v1/runs", endpoints["runs"].path)
    assert_equal("POST", endpoints["runs"].http_method)
  end

  it "wraps the v0.23 run-control and session routes" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    endpoints = caps.endpoints
    assert_equal("/v1/runs/{run_id}/steer", endpoints["run_steer"].path)
    assert_equal("/v1/runs/{run_id}/resolve-unknown", endpoints["run_unknown_resolution"].path)
    assert_equal("PATCH", endpoints["session_update"].http_method)
    assert_equal("/api/sessions/{session_id}/chat/stream", endpoints["session_chat_stream"].path)
  end

  it "exposes the raw payload via to_h" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new(payload)
    assert_equal("/v1/models", caps.to_h["endpoints"]["models"]["path"])
  end

  it "returns nil for fields when absent" do
    caps = ::HermesAgent::Client::Entities::Capabilities.new({})
    assert_nil(caps.object)
    assert_nil(caps.platform)
    assert_nil(caps.model)
    assert_nil(caps.auth)
    assert_nil(caps.runtime)
    assert_nil(caps.features)
    assert_nil(caps.endpoints)
  end
end

describe ::HermesAgent::Client::Resources::Capabilities do
  let(:transport) do
    ::HermesAgent::Tests::FakeTransport.new("object" => "hermes.api_server.capabilities")
  end

  it "fetches the /v1/capabilities path" do
    ::HermesAgent::Client::Resources::Capabilities.new(transport).get
    assert_equal("/v1/capabilities", transport.requested_path)
  end

  it "wraps the response in a Capabilities entity" do
    caps = ::HermesAgent::Client::Resources::Capabilities.new(transport).get
    assert_instance_of(::HermesAgent::Client::Entities::Capabilities, caps)
    assert_equal("hermes.api_server.capabilities", caps.object)
  end
end

describe "capabilities" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "advertises capabilities from the live gateway" do
      caps = client.capabilities.get
      assert_equal("hermes.api_server.capabilities", caps.object)
      assert_equal("bearer", caps.auth.type)
      refute_nil(caps.runtime.mode)
      assert_equal(true, caps.features.chat_completions?)
      models = caps.endpoints["models"]
      assert_instance_of(::HermesAgent::Client::Entities::Endpoint, models)
      assert_equal("/v1/models", models.path)
    end

    it "advertises the v0.23 run features from the live gateway" do
      caps = client.capabilities.get
      assert_equal(true, caps.features.run_steer?)
      assert_instance_of(::HermesAgent::Client::Entities::RunsIdempotency, caps.features.runs_idempotency)
      assert_equal(true, caps.features.runs_idempotency.supported?)
      assert_equal("/v1/runs/{run_id}/steer", caps.endpoints["run_steer"].path)
    end
  end
end
