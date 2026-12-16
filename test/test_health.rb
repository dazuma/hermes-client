# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::Health do
  it "reads the status, platform, and version fields" do
    health = ::HermesAgent::Client::Entities::Health.new(
      "status" => "ok", "platform" => "hermes-agent", "version" => "0.23.6"
    )
    assert_equal("ok", health.status)
    assert_equal("hermes-agent", health.platform)
    assert_equal("0.23.6", health.version)
  end

  it "returns nil for fields when absent" do
    health = ::HermesAgent::Client::Entities::Health.new({})
    assert_nil(health.status)
    assert_nil(health.platform)
    assert_nil(health.version)
  end
end

describe ::HermesAgent::Client::Entities::HealthDailyMetrics do
  it "reads the daily metrics fields" do
    metrics = ::HermesAgent::Client::Entities::HealthDailyMetrics.new(
      "day" => "2026-12-07", "requests" => 3, "messages" => 2, "tokens" => 120, "latency_p95_ms" => 42.5
    )
    assert_equal("2026-12-07", metrics.day)
    assert_equal(3, metrics.requests)
    assert_equal(2, metrics.messages)
    assert_equal(120, metrics.tokens)
    assert_equal(42.5, metrics.latency_p95_ms)
  end

  it "returns nil for fields when absent" do
    metrics = ::HermesAgent::Client::Entities::HealthDailyMetrics.new({})
    assert_nil(metrics.day)
    assert_nil(metrics.requests)
    assert_nil(metrics.messages)
    assert_nil(metrics.tokens)
    assert_nil(metrics.latency_p95_ms)
  end
end

describe ::HermesAgent::Client::Entities::ApiServerMetrics do
  let(:metrics_hash) do
    {
      "host" => "127.0.0.1",
      "port" => 10_099,
      "active_runs" => 1,
      "stored_runs" => 4,
      "last_request_at" => nil,
      "last_heartbeat" => "2026-12-07T01:58:36.578973+00:00",
      "metrics_today" => {"day" => "2026-12-07", "requests" => 0},
    }
  end

  it "reads the scalar fields" do
    metrics = ::HermesAgent::Client::Entities::ApiServerMetrics.new(metrics_hash)
    assert_equal("127.0.0.1", metrics.host)
    assert_equal(10_099, metrics.port)
    assert_equal(1, metrics.active_runs)
    assert_equal(4, metrics.stored_runs)
    assert_nil(metrics.last_request_at)
    assert_equal("2026-12-07T01:58:36.578973+00:00", metrics.last_heartbeat)
  end

  it "wraps metrics_today in a HealthDailyMetrics entity" do
    metrics = ::HermesAgent::Client::Entities::ApiServerMetrics.new(metrics_hash)
    assert_instance_of(::HermesAgent::Client::Entities::HealthDailyMetrics, metrics.metrics_today)
    assert_equal("2026-12-07", metrics.metrics_today.day)
  end

  it "returns nil for fields when absent" do
    metrics = ::HermesAgent::Client::Entities::ApiServerMetrics.new({})
    assert_nil(metrics.host)
    assert_nil(metrics.port)
    assert_nil(metrics.active_runs)
    assert_nil(metrics.stored_runs)
    assert_nil(metrics.last_request_at)
    assert_nil(metrics.last_heartbeat)
    assert_nil(metrics.metrics_today)
  end
end

describe ::HermesAgent::Client::Entities::HealthCheck do
  it "reads the disk check fields" do
    check = ::HermesAgent::Client::Entities::HealthCheck.new(
      "status" => "ok", "used_percent" => 80.0, "free_bytes" => 398_054_875_136
    )
    assert_equal("ok", check.status)
    assert_equal(80.0, check.used_percent)
    assert_equal(398_054_875_136, check.free_bytes)
  end

  it "reads the gateway check fields" do
    check = ::HermesAgent::Client::Entities::HealthCheck.new(
      "status" => "ok", "state" => "running", "connected_platforms" => 1, "platforms" => 1
    )
    assert_equal("running", check.state)
    assert_equal(1, check.connected_platforms)
    assert_equal(1, check.platforms)
  end

  it "reads the background_queues check fields" do
    check = ::HermesAgent::Client::Entities::HealthCheck.new(
      "status" => "ok", "active_api_runs" => 2, "process_completions" => 3, "active_delegations" => 4
    )
    assert_equal(2, check.active_api_runs)
    assert_equal(3, check.process_completions)
    assert_equal(4, check.active_delegations)
  end

  it "returns nil for fields a check does not carry" do
    check = ::HermesAgent::Client::Entities::HealthCheck.new({"status" => "ok"})
    assert_equal("ok", check.status)
    assert_nil(check.used_percent)
    assert_nil(check.free_bytes)
    assert_nil(check.state)
    assert_nil(check.connected_platforms)
    assert_nil(check.platforms)
    assert_nil(check.active_api_runs)
    assert_nil(check.process_completions)
    assert_nil(check.active_delegations)
  end
end

describe ::HermesAgent::Client::Entities::HealthReadiness do
  let(:readiness_hash) do
    {
      "status" => "ok",
      "checks" => {
        "state_db" => {"status" => "ok"},
        "disk" => {"status" => "ok", "used_percent" => 80.0, "free_bytes" => 398_054_875_136},
      },
    }
  end

  it "reads the status" do
    readiness = ::HermesAgent::Client::Entities::HealthReadiness.new(readiness_hash)
    assert_equal("ok", readiness.status)
  end

  it "wraps each check value in a HealthCheck entity, keyed by name" do
    readiness = ::HermesAgent::Client::Entities::HealthReadiness.new(readiness_hash)
    checks = readiness.checks
    assert_kind_of(::Hash, checks)
    assert_equal(["state_db", "disk"], checks.keys)
    assert_instance_of(::HermesAgent::Client::Entities::HealthCheck, checks["disk"])
    assert_equal(80.0, checks["disk"].used_percent)
  end

  it "returns nil for fields when absent" do
    readiness = ::HermesAgent::Client::Entities::HealthReadiness.new({})
    assert_nil(readiness.status)
    assert_nil(readiness.checks)
  end
end

describe ::HermesAgent::Client::Entities::PlatformStatus do
  let(:status_hash) do
    {
      "state" => "connected",
      "error_code" => nil,
      "error_message" => nil,
      "updated_at" => "2026-12-07T01:58:28.760938+00:00",
      "writer_pid" => 76_816,
      "writer_start_time" => 179_660_870_565,
      "needs_attention" => false,
      "retrying_since" => nil,
      "listener_base" => "http://127.0.0.1:10099",
      "metrics" => {"host" => "127.0.0.1", "port" => 10_099},
    }
  end

  it "reads the per-platform fields" do
    status = ::HermesAgent::Client::Entities::PlatformStatus.new(status_hash)
    assert_equal("connected", status.state)
    assert_nil(status.error_code)
    assert_nil(status.error_message)
    assert_equal("2026-12-07T01:58:28.760938+00:00", status.updated_at)
    assert_equal(76_816, status.writer_pid)
    assert_equal(179_660_870_565, status.writer_start_time)
    assert_equal(false, status.needs_attention?)
    assert_nil(status.retrying_since)
    assert_equal("http://127.0.0.1:10099", status.listener_base)
  end

  it "wraps metrics in an ApiServerMetrics entity" do
    status = ::HermesAgent::Client::Entities::PlatformStatus.new(status_hash)
    assert_instance_of(::HermesAgent::Client::Entities::ApiServerMetrics, status.metrics)
    assert_equal(10_099, status.metrics.port)
  end

  it "returns nil for fields when absent" do
    status = ::HermesAgent::Client::Entities::PlatformStatus.new({})
    assert_nil(status.state)
    assert_nil(status.error_code)
    assert_nil(status.error_message)
    assert_nil(status.updated_at)
    assert_nil(status.writer_pid)
    assert_nil(status.writer_start_time)
    assert_nil(status.needs_attention?)
    assert_nil(status.retrying_since)
    assert_nil(status.listener_base)
    assert_nil(status.metrics)
  end
end

describe ::HermesAgent::Client::Entities::HealthDetails do
  # Refreshed from the wire reference's v0.23 `/health/detailed` example.
  let(:api_server_metrics) do
    {
      "host" => "127.0.0.1",
      "port" => 10_099,
      "active_runs" => 0,
      "stored_runs" => 0,
      "last_request_at" => nil,
      "last_heartbeat" => "2026-12-07T01:58:36.578973+00:00",
      "metrics_today" => {
        "day" => "2026-12-07", "requests" => 0, "messages" => 0, "tokens" => 0, "latency_p95_ms" => nil
      },
    }
  end
  let(:detailed) do
    {
      "status" => "ok",
      "readiness" => {
        "status" => "ok",
        "checks" => {
          "state_db" => {"status" => "ok"},
          "session_store" => {"status" => "ok"},
          "config" => {"status" => "ok"},
          "model" => {"status" => "ok"},
          "disk" => {"status" => "ok", "used_percent" => 80.0, "free_bytes" => 398_054_875_136},
          "gateway" => {"status" => "ok", "state" => "running", "connected_platforms" => 1, "platforms" => 1},
          "background_queues" => {
            "status" => "ok", "active_api_runs" => 0, "process_completions" => 0, "active_delegations" => 0
          },
        },
      },
      "platform" => "hermes-agent",
      "version" => "0.23.6",
      "gateway_state" => "running",
      "platforms" => {
        "api_server" => {
          "state" => "connected",
          "error_code" => nil,
          "error_message" => nil,
          "updated_at" => "2026-12-07T01:58:28.760938+00:00",
          "writer_pid" => 76_816,
          "writer_start_time" => 179_660_870_565,
          "needs_attention" => false,
          "retrying_since" => nil,
          "listener_base" => "http://127.0.0.1:10099",
          "metrics" => api_server_metrics,
        },
      },
      "api_server" => api_server_metrics,
      "metrics_today" => api_server_metrics["metrics_today"],
      "last_heartbeat" => "2026-12-07T01:58:36.578973+00:00",
      "active_agents" => 0,
      "gateway_busy" => false,
      "gateway_drainable" => true,
      "exit_reason" => nil,
      "updated_at" => "2026-12-07T01:58:30.249297+00:00",
      "pid" => 76_816,
    }
  end

  it "is independent of the Health entity" do
    refute_operator(::HermesAgent::Client::Entities::HealthDetails, :<,
                    ::HermesAgent::Client::Entities::Health)
  end

  it "reads the scalar detailed fields" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    assert_equal("ok", health.status)
    assert_equal("hermes-agent", health.platform)
    assert_equal("0.23.6", health.version)
    assert_equal("running", health.gateway_state)
    assert_equal(0, health.active_agents)
    assert_nil(health.exit_reason)
    assert_equal("2026-12-07T01:58:30.249297+00:00", health.updated_at)
    assert_equal(76_816, health.pid)
    assert_equal("2026-12-07T01:58:36.578973+00:00", health.last_heartbeat)
  end

  it "reads the gateway state flags" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    assert_equal(false, health.gateway_busy?)
    assert_equal(true, health.gateway_drainable?)
  end

  it "wraps readiness in a HealthReadiness entity" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    readiness = health.readiness
    assert_instance_of(::HermesAgent::Client::Entities::HealthReadiness, readiness)
    assert_equal("ok", readiness.status)
    assert_equal(1, readiness.checks["gateway"].connected_platforms)
    assert_equal(0, readiness.checks["background_queues"].active_delegations)
  end

  it "wraps api_server in an ApiServerMetrics entity" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    assert_instance_of(::HermesAgent::Client::Entities::ApiServerMetrics, health.api_server)
    assert_equal("127.0.0.1", health.api_server.host)
    assert_equal("2026-12-07", health.api_server.metrics_today.day)
  end

  it "wraps metrics_today in a HealthDailyMetrics entity" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    assert_instance_of(::HermesAgent::Client::Entities::HealthDailyMetrics, health.metrics_today)
    assert_equal(0, health.metrics_today.requests)
    assert_nil(health.metrics_today.latency_p95_ms)
  end

  it "wraps each platform value in a PlatformStatus entity" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    platforms = health.platforms
    assert_kind_of(::Hash, platforms)
    assert_equal(["api_server"], platforms.keys)
    api_server = platforms["api_server"]
    assert_instance_of(::HermesAgent::Client::Entities::PlatformStatus, api_server)
    assert_equal("connected", api_server.state)
    assert_equal(10_099, api_server.metrics.port)
  end

  it "exposes the raw platforms hash via to_h" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new(detailed)
    assert_equal("connected", health.to_h["platforms"]["api_server"]["state"])
  end

  it "returns nil for detailed fields when absent" do
    health = ::HermesAgent::Client::Entities::HealthDetails.new({})
    assert_nil(health.status)
    assert_nil(health.platform)
    assert_nil(health.version)
    assert_nil(health.readiness)
    assert_nil(health.gateway_state)
    assert_nil(health.platforms)
    assert_nil(health.api_server)
    assert_nil(health.metrics_today)
    assert_nil(health.last_heartbeat)
    assert_nil(health.active_agents)
    assert_nil(health.gateway_busy?)
    assert_nil(health.gateway_drainable?)
    assert_nil(health.exit_reason)
    assert_nil(health.updated_at)
    assert_nil(health.pid)
  end
end

describe ::HermesAgent::Client::Resources::Health do
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new({"status" => "ok"}) }

  it "checks the root /health path" do
    ::HermesAgent::Client::Resources::Health.new(transport).check
    assert_equal("/health", transport.requested_path)
  end

  it "wraps the response in a Health entity" do
    health = ::HermesAgent::Client::Resources::Health.new(transport).check
    assert_instance_of(::HermesAgent::Client::Entities::Health, health)
    assert_equal("ok", health.status)
  end

  it "fetches the /health/detailed path" do
    ::HermesAgent::Client::Resources::Health.new(transport).detailed
    assert_equal("/health/detailed", transport.requested_path)
  end

  it "wraps the detailed response in a HealthDetails entity" do
    health = ::HermesAgent::Client::Resources::Health.new(transport).detailed
    assert_instance_of(::HermesAgent::Client::Entities::HealthDetails, health)
  end
end

describe "health" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:keyless_client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}", api_key: nil)
    end

    let(:authenticated_client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "reports an ok status from the live gateway without an API key" do
      health = keyless_client.health.check
      assert_equal("ok", health.status)
      refute_nil(health.version)
    end

    it "exposes the raw payload via to_h" do
      health = keyless_client.health.check
      assert_equal("ok", health.to_h["status"])
    end

    it "reports detailed status from the live gateway" do
      health = authenticated_client.health.detailed
      assert_equal("ok", health.status)
      refute_nil(health.version)
      refute_nil(health.gateway_state)
      assert_kind_of(::Integer, health.active_agents)
      readiness = health.readiness
      assert_instance_of(::HermesAgent::Client::Entities::HealthReadiness, readiness)
      refute_nil(readiness.status)
      assert_instance_of(::HermesAgent::Client::Entities::HealthCheck, readiness.checks["disk"])
      api_server = health.platforms["api_server"]
      assert_instance_of(::HermesAgent::Client::Entities::PlatformStatus, api_server)
    end

    it "rejects a detailed health check without an API key" do
      assert_raises(::HermesAgent::Client::AuthenticationError) do
        keyless_client.health.detailed
      end
    end
  end
end
