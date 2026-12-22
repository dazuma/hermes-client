# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::ModelCatalog do
  let(:anthropic_row) do
    {
      "slug" => "anthropic", "name" => "Anthropic", "is_current" => true, "is_user_defined" => false,
      "models" => ["claude-opus-5-5", "claude-sonnet-5-5"], "total_models" => 17,
      "source" => "hermes", "authenticated" => true,
      "capabilities" => {
        "claude-opus-5-5" => {"fast" => true, "reasoning" => true, "ultrafast" => false,
                              "daybreak" => true, "can_disable_reasoning" => true},
        "claude-sonnet-5-5" => {"fast" => false, "reasoning" => true},
      },
      "featured_models" => [],
      "usage" => {
        "windows" => [
          {"label" => "Current week", "used_percent" => 12.5,
           "resets_at" => "2026-12-24T17:00:00+00:00", "scope" => "account"},
        ],
      },
      "pricing" => {
        "claude-sonnet-5-5" => {"input" => "$3.00", "output" => "$15.00", "cache" => "$0.30", "free" => false},
        "claude-opus-5-5" => {"input" => "free", "output" => "free", "cache" => nil, "free" => true},
      }
    }
  end

  let(:user_endpoint_row) do
    {
      "slug" => "custom:my-endpoint", "name" => "My Endpoint", "is_current" => false, "is_user_defined" => true,
      "models" => [], "total_models" => 0, "source" => "user-config", "authenticated" => true,
      "capabilities" => {}, "featured_models" => [],
      "api_url" => "http://10.0.0.5:8000/v1", "native_catalog_empty" => true,
      "aliases" => ["custom:my-endpoint", "my-endpoint"],
      "limit" => {"scope" => "account", "resets_at" => "2026-12-18T00:00:00+00:00"}
    }
  end

  let(:skeleton_row) do
    {
      "slug" => "fireworks", "name" => "Fireworks", "is_current" => false, "is_user_defined" => false,
      "models" => [], "total_models" => 0, "source" => "canonical", "authenticated" => false,
      "capabilities" => {}, "featured_models" => [],
      "auth_type" => "api_key", "key_env" => "FIREWORKS_API_KEY",
      "warning" => "paste FIREWORKS_API_KEY to activate"
    }
  end

  let(:catalog) do
    ::HermesAgent::Client::Entities::ModelCatalog.new(
      "providers" => [anthropic_row, user_endpoint_row, skeleton_row],
      "model" => "claude-sonnet-5-5",
      "provider" => "anthropic"
    )
  end

  it "reads the top-level fields" do
    assert_equal("claude-sonnet-5-5", catalog.model)
    assert_equal("anthropic", catalog.provider)
    assert_equal(3, catalog.providers.length)
    assert(catalog.providers.all?(::HermesAgent::Client::Entities::ModelProvider))
    assert_equal(["anthropic", "custom:my-endpoint", "fireworks"], catalog.providers.map(&:slug))
  end

  it "passes empty model and provider through" do
    empty = ::HermesAgent::Client::Entities::ModelCatalog.new("providers" => [], "model" => "", "provider" => "")
    assert_equal("", empty.model)
    assert_equal("", empty.provider)
    assert_equal([], empty.providers)
  end

  it "returns nil for absent top-level fields" do
    empty = ::HermesAgent::Client::Entities::ModelCatalog.new({})
    assert_nil(empty.providers)
    assert_nil(empty.model)
    assert_nil(empty.provider)
    assert_nil(empty.current_provider)
  end

  it "finds the current provider" do
    current = catalog.current_provider
    assert_instance_of(::HermesAgent::Client::Entities::ModelProvider, current)
    assert_equal("anthropic", current.slug)
  end

  it "returns nil when no provider is current" do
    none = ::HermesAgent::Client::Entities::ModelCatalog.new("providers" => [user_endpoint_row, skeleton_row])
    assert_nil(none.current_provider)
  end

  describe ::HermesAgent::Client::Entities::ModelProvider do
    let(:provider) { ::HermesAgent::Client::Entities::ModelProvider.new(anthropic_row) }

    it "reads the always-present fields" do
      assert_equal("anthropic", provider.slug)
      assert_equal("Anthropic", provider.name)
      assert_equal(["claude-opus-5-5", "claude-sonnet-5-5"], provider.models)
      assert_equal([], provider.featured_models)
      assert_equal(17, provider.total_models)
      assert_equal("hermes", provider.source)
      assert_same(true, provider.current?)
      assert_same(false, provider.user_defined?)
      assert_same(true, provider.authenticated?)
    end

    it "returns nil for the row-kind-specific fields when absent" do
      assert_nil(provider.auth_type)
      assert_nil(provider.key_env)
      assert_nil(provider.warning)
      assert_nil(provider.api_url)
      assert_nil(provider.aliases)
      assert_nil(provider.native_catalog_empty?)
      assert_nil(provider.limit)
    end

    it "reads a user-endpoint row" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new(user_endpoint_row)
      assert_same(true, row.user_defined?)
      assert_same(false, row.current?)
      assert_equal("http://10.0.0.5:8000/v1", row.api_url)
      assert_same(true, row.native_catalog_empty?)
      assert_equal(["custom:my-endpoint", "my-endpoint"], row.aliases)
      assert_equal({}, row.capabilities)
      assert_nil(row.usage)
      assert_nil(row.pricing)
    end

    it "reads a skeleton row" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new(skeleton_row)
      assert_equal("canonical", row.source)
      assert_equal([], row.models)
      assert_same(false, row.authenticated?)
      assert_equal("api_key", row.auth_type)
      assert_equal("FIREWORKS_API_KEY", row.key_env)
      assert_equal("paste FIREWORKS_API_KEY to activate", row.warning)
    end

    it "reads a row whose login expired" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new(
        "slug" => "nous", "source" => "hermes", "authenticated" => false, "models" => [],
        "reauth_required" => true, "reauth_email" => "user@example.com", "warning" => "Sign in again"
      )
      assert_same(true, row.reauth_required?)
      assert_equal("user@example.com", row.reauth_email)
      assert_nil(provider.reauth_required?)
      assert_nil(provider.reauth_email)
    end

    it "treats absent strict booleans as false" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new({})
      assert_same(false, row.current?)
      assert_same(false, row.user_defined?)
      assert_same(false, row.authenticated?)
      assert_nil(row.native_catalog_empty?)
    end

    it "returns nil for every reader of an empty row" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new({})
      [:slug, :name, :models, :featured_models, :total_models, :source, :auth_type, :key_env,
       :warning, :api_url, :aliases, :capabilities, :usage, :limit, :pricing].each do |reader|
        assert_nil(row.public_send(reader), "expected #{reader} to be nil")
      end
    end

    it "wraps capabilities keyed by model id" do
      caps = provider.capabilities
      assert_equal(["claude-opus-5-5", "claude-sonnet-5-5"], caps.keys)
      assert(caps.values.all?(::HermesAgent::Client::Entities::ModelCapabilities))
      opus = caps["claude-opus-5-5"]
      assert_same(true, opus.fast?)
      assert_same(true, opus.reasoning?)
      assert_same(false, opus.ultrafast?)
      assert_same(true, opus.daybreak?)
      assert_same(true, opus.can_disable_reasoning?)
      sonnet = caps["claude-sonnet-5-5"]
      assert_same(false, sonnet.fast?)
      assert_nil(sonnet.ultrafast?)
      assert_nil(sonnet.daybreak?)
      assert_nil(sonnet.can_disable_reasoning?)
    end

    it "reads the context window and reasoning-effort capabilities" do
      caps = ::HermesAgent::Client::Entities::ModelCapabilities.new(
        "context_window" => 900_000, "persistent_reasoning" => true, "reasoning_efforts" => ["none", "low", "high"]
      )
      assert_equal(900_000, caps.context_window)
      assert_same(true, caps.persistent_reasoning?)
      assert_equal(["none", "low", "high"], caps.reasoning_efforts)
      sonnet = provider.capabilities["claude-sonnet-5-5"]
      assert_nil(sonnet.context_window)
      assert_nil(sonnet.persistent_reasoning?)
      assert_nil(sonnet.reasoning_efforts)
    end

    it "treats absent strict capability flags as false" do
      caps = ::HermesAgent::Client::Entities::ModelCapabilities.new({})
      assert_same(false, caps.fast?)
      assert_same(false, caps.reasoning?)
    end

    it "wraps pricing keyed by model id" do
      pricing = provider.pricing
      assert(pricing.values.all?(::HermesAgent::Client::Entities::ModelPricing))
      sonnet = pricing["claude-sonnet-5-5"]
      assert_equal("$3.00", sonnet.input)
      assert_equal("$15.00", sonnet.output)
      assert_equal("$0.30", sonnet.cache)
      assert_same(false, sonnet.free?)
      opus = pricing["claude-opus-5-5"]
      assert_nil(opus.cache)
      assert_same(true, opus.free?)
      assert_same(false, ::HermesAgent::Client::Entities::ModelPricing.new({}).free?)
    end

    it "wraps usage in its windows form" do
      usage = provider.usage
      assert_instance_of(::HermesAgent::Client::Entities::ProviderUsage, usage)
      assert_nil(usage.accounts)
      window = usage.windows.first
      assert_instance_of(::HermesAgent::Client::Entities::ProviderUsageWindow, window)
      assert_equal("Current week", window.label)
      assert_in_delta(12.5, window.used_percent)
      assert_equal("2026-12-24T17:00:00+00:00", window.resets_at)
      assert_equal("account", window.scope)
    end

    it "wraps the last known usage after a failed refresh" do
      usage = ::HermesAgent::Client::Entities::ProviderUsage.new(
        "windows" => [],
        "last_known" => {
          "windows" => [{"label" => "5h", "used_percent" => 40.0, "resets_at" => nil, "scope" => "account"}],
          "as_of" => "2026-12-21T10:00:00+00:00", "expires_at" => "2026-12-21T16:00:00+00:00",
          "reason" => "throttled", "retry_at" => "2026-12-21T10:05:00+00:00"
        }
      )
      assert_equal([], usage.windows)
      known = usage.last_known
      assert_instance_of(::HermesAgent::Client::Entities::ProviderLastKnownUsage, known)
      assert_instance_of(::HermesAgent::Client::Entities::ProviderUsageWindow, known.windows.first)
      assert_equal("5h", known.windows.first.label)
      assert_equal("2026-12-21T10:00:00+00:00", known.as_of)
      assert_equal("2026-12-21T16:00:00+00:00", known.expires_at)
      assert_equal("throttled", known.reason)
      assert_equal("2026-12-21T10:05:00+00:00", known.retry_at)
    end

    it "reads on-demand and unavailable usage" do
      usage = ::HermesAgent::Client::Entities::ProviderUsage.new("on_demand" => true, "unavailable" => true)
      assert_same(true, usage.on_demand?)
      assert_same(true, usage.unavailable?)
      assert_nil(usage.windows)
    end

    it "wraps per-model usage shares" do
      usage = ::HermesAgent::Client::Entities::ProviderUsage.new(
        "windows" => [], "model_shares" => [{"model_id" => "m1", "percent" => 62.5}]
      )
      share = usage.model_shares.first
      assert_instance_of(::HermesAgent::Client::Entities::ProviderModelShare, share)
      assert_equal("m1", share.model_id)
      assert_equal(62.5, share.percent)
    end

    it "returns nil for absent usage fields" do
      usage = provider.usage
      [:last_known, :on_demand?, :model_shares, :unavailable?].each do |reader|
        assert_nil(usage.public_send(reader), "expected #{reader} to be nil")
      end
      known = ::HermesAgent::Client::Entities::ProviderLastKnownUsage.new({})
      [:windows, :as_of, :expires_at, :reason, :retry_at].each do |reader|
        assert_nil(known.public_send(reader), "expected #{reader} to be nil")
      end
    end

    it "wraps usage in its accounts form" do
      usage = ::HermesAgent::Client::Entities::ProviderUsage.new(
        "accounts" => [
          {"id" => "acct-1", "label" => "Primary", "state" => "ok", "resets_at" => "2026-12-20T00:00:00+00:00",
           "windows" => [{"label" => "5h", "used_percent" => 40, "resets_at" => nil, "scope" => "account"}]},
        ]
      )
      assert_nil(usage.windows)
      account = usage.accounts.first
      assert_instance_of(::HermesAgent::Client::Entities::ProviderUsageAccount, account)
      assert_equal("acct-1", account.id)
      assert_equal("Primary", account.label)
      assert_equal("ok", account.state)
      assert_equal("2026-12-20T00:00:00+00:00", account.resets_at)
      window = account.windows.first
      assert_instance_of(::HermesAgent::Client::Entities::ProviderUsageWindow, window)
      assert_equal("5h", window.label)
      assert_equal(40, window.used_percent)
      assert_nil(::HermesAgent::Client::Entities::ProviderUsageAccount.new({}).windows)
    end

    it "wraps a limit in its account scope" do
      limit = ::HermesAgent::Client::Entities::ModelProvider.new(user_endpoint_row).limit
      assert_instance_of(::HermesAgent::Client::Entities::ProviderLimit, limit)
      assert_equal("account", limit.scope)
      assert_equal("2026-12-18T00:00:00+00:00", limit.resets_at)
      assert_nil(limit.models)
    end

    it "wraps a limit in its models scope" do
      limit = ::HermesAgent::Client::Entities::ProviderLimit.new(
        "scope" => "models", "models" => {"claude-opus-5-5" => "2026-12-18T01:00:00+00:00"}
      )
      assert_equal("models", limit.scope)
      assert_nil(limit.resets_at)
      assert_equal({"claude-opus-5-5" => "2026-12-18T01:00:00+00:00"}, limit.models)
    end

    it "returns nil for nested fields of the wrong type" do
      assert_nil(::HermesAgent::Client::Entities::ModelCatalog.new("providers" => "x").providers)
      row = ::HermesAgent::Client::Entities::ModelProvider.new(
        "capabilities" => [], "pricing" => "x", "usage" => [], "limit" => "x"
      )
      assert_nil(row.capabilities)
      assert_nil(row.pricing)
      assert_nil(row.usage)
      assert_nil(row.limit)
      usage = ::HermesAgent::Client::Entities::ProviderUsage.new("windows" => {}, "accounts" => "x")
      assert_nil(usage.windows)
      assert_nil(usage.accounts)
      assert_nil(::HermesAgent::Client::Entities::ProviderUsageAccount.new("windows" => "x").windows)
    end

    it "keeps unmodeled nous fields reachable" do
      row = ::HermesAgent::Client::Entities::ModelProvider.new("slug" => "nous", "free_tier" => true)
      assert_equal(true, row["free_tier"])
    end
  end
end

describe ::HermesAgent::Client::Resources::ModelCatalog do
  let(:payload) do
    {"providers" => [{"slug" => "anthropic", "is_current" => true}], "model" => "m", "provider" => "anthropic"}
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new(payload) }
  let(:resource) { ::HermesAgent::Client::Resources::ModelCatalog.new(transport) }

  it "fetches the bare path when no parameters are given" do
    resource.get
    assert_equal("/api/model/options", transport.requested_path)
  end

  it "sends include_unconfigured" do
    resource.get(include_unconfigured: true)
    assert_equal("/api/model/options?include_unconfigured=true", transport.requested_path)
  end

  it "sends false rather than omitting it" do
    resource.get(include_unconfigured: false)
    assert_equal("/api/model/options?include_unconfigured=false", transport.requested_path)
  end

  it "sends refresh" do
    resource.get(refresh: true)
    assert_equal("/api/model/options?refresh=true", transport.requested_path)
  end

  it "sends both parameters" do
    resource.get(include_unconfigured: false, refresh: false)
    assert_equal("/api/model/options?include_unconfigured=false&refresh=false", transport.requested_path)
  end

  it "returns a ModelCatalog" do
    catalog = resource.get
    assert_instance_of(::HermesAgent::Client::Entities::ModelCatalog, catalog)
    assert_equal("anthropic", catalog.current_provider.slug)
  end

  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(api_key: nil)
    assert_instance_of(::HermesAgent::Client::Resources::ModelCatalog, client.model_catalog)
    assert_same(client.model_catalog, client.model_catalog)
  end
end

describe "model_catalog" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "gets the configured model catalog from the live gateway" do
      catalog = client.model_catalog.get(include_unconfigured: false)
      assert_instance_of(::HermesAgent::Client::Entities::ModelCatalog, catalog)
      assert_kind_of(::String, catalog.model)
      refute_empty(catalog.providers)
      assert(catalog.providers.all?(::HermesAgent::Client::Entities::ModelProvider))
      current = catalog.current_provider
      refute_nil(current)
      assert_same(true, current.authenticated?)
    end
  end
end
