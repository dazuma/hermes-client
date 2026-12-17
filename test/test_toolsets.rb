# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::Toolset do
  it "reads the toolset fields" do
    toolset = ::HermesAgent::Client::Entities::Toolset.new(
      "name" => "web",
      "label" => "🔍 Web Search & Scraping",
      "description" => "web_search, web_extract",
      "enabled" => true,
      "configured" => true,
      "tools" => ["web_extract", "web_search"]
    )
    assert_equal("web", toolset.name)
    assert_equal("🔍 Web Search & Scraping", toolset.label)
    assert_equal("web_search, web_extract", toolset.description)
    assert_equal(["web_extract", "web_search"], toolset.tools)
    assert_same(true, toolset.enabled?)
    assert_same(true, toolset.configured?)
  end

  it "reads enabled and configured independently" do
    enabled_only = ::HermesAgent::Client::Entities::Toolset.new("enabled" => true, "configured" => false)
    assert_same(true, enabled_only.enabled?)
    assert_same(false, enabled_only.configured?)
    configured_only = ::HermesAgent::Client::Entities::Toolset.new("enabled" => false, "configured" => true)
    assert_same(false, configured_only.enabled?)
    assert_same(true, configured_only.configured?)
  end

  it "reads an empty tools list" do
    toolset = ::HermesAgent::Client::Entities::Toolset.new("name" => "stt", "tools" => [])
    assert_equal([], toolset.tools)
  end

  it "defaults fields when absent" do
    toolset = ::HermesAgent::Client::Entities::Toolset.new({})
    assert_nil(toolset.name)
    assert_nil(toolset.label)
    assert_nil(toolset.description)
    assert_equal([], toolset.tools)
    assert_same(false, toolset.enabled?)
    assert_same(false, toolset.configured?)
  end
end

describe ::HermesAgent::Client::Resources::Toolsets do
  let(:list_payload) do
    {
      "object" => "list",
      "platform" => "api_server",
      "data" => [
        {"name" => "web", "label" => "🔍 Web", "description" => "web_search", "enabled" => true,
         "configured" => true, "tools" => ["web_search"]},
        {"name" => "stt", "label" => "🎙️ Speech-to-Text", "description" => "voice", "enabled" => false,
         "configured" => true, "tools" => []},
      ],
    }
  end

  it "fetches the /v1/toolsets path" do
    transport = ::HermesAgent::Tests::FakeTransport.new(list_payload)
    ::HermesAgent::Client::Resources::Toolsets.new(transport).list
    assert_equal("/v1/toolsets", transport.requested_path)
  end

  it "returns a bare array of Toolset entities, dropping platform" do
    transport = ::HermesAgent::Tests::FakeTransport.new(list_payload)
    toolsets = ::HermesAgent::Client::Resources::Toolsets.new(transport).list
    assert_instance_of(::Array, toolsets)
    assert_equal(2, toolsets.length)
    assert(toolsets.all?(::HermesAgent::Client::Entities::Toolset))
    assert_equal(["web", "stt"], toolsets.map(&:name))
    refute(toolsets.any? { |toolset| toolset.to_h.key?("platform") })
  end

  it "returns an empty array when data is missing" do
    transport = ::HermesAgent::Tests::FakeTransport.new("object" => "list", "platform" => "api_server")
    assert_equal([], ::HermesAgent::Client::Resources::Toolsets.new(transport).list)
  end

  it "returns an empty array when data is not an array" do
    transport = ::HermesAgent::Tests::FakeTransport.new("data" => "nonsense")
    assert_equal([], ::HermesAgent::Client::Resources::Toolsets.new(transport).list)
  end

  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(api_key: nil)
    assert_instance_of(::HermesAgent::Client::Resources::Toolsets, client.toolsets)
    assert_same(client.toolsets, client.toolsets)
  end
end

describe "toolsets" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "lists toolsets from the live gateway" do
      toolsets = client.toolsets.list
      assert_kind_of(::Array, toolsets)
      refute_empty(toolsets)
      toolsets.each do |toolset|
        assert_instance_of(::HermesAgent::Client::Entities::Toolset, toolset)
        assert_kind_of(::String, toolset.name)
        assert_includes([true, false], toolset.enabled?)
        assert_includes([true, false], toolset.configured?)
        assert_kind_of(::Array, toolset.tools)
      end
    end
  end
end
