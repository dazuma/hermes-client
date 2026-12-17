# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::Skill do
  it "reads the skill fields" do
    skill = ::HermesAgent::Client::Entities::Skill.new(
      "name" => "apple-notes",
      "description" => "Manage Apple Notes via memo CLI: create, search, edit.",
      "category" => "apple"
    )
    assert_equal("apple-notes", skill.name)
    assert_equal("Manage Apple Notes via memo CLI: create, search, edit.", skill.description)
    assert_equal("apple", skill.category)
  end

  it "reads a null category as nil" do
    skill = ::HermesAgent::Client::Entities::Skill.new("name" => "top", "description" => "", "category" => nil)
    assert_nil(skill.category)
    assert_equal("", skill.description)
  end

  it "returns nil for fields when absent" do
    skill = ::HermesAgent::Client::Entities::Skill.new({})
    assert_nil(skill.name)
    assert_nil(skill.description)
    assert_nil(skill.category)
  end
end

describe ::HermesAgent::Client::Resources::Skills do
  let(:list_payload) do
    {
      "object" => "list",
      "data" => [
        {"name" => "apple-notes", "description" => "Manage Apple Notes.", "category" => "apple"},
        {"name" => "claude-code", "description" => "Delegate coding.", "category" => "autonomous-ai-agents"},
      ],
    }
  end

  it "fetches the /v1/skills path" do
    transport = ::HermesAgent::Tests::FakeTransport.new(list_payload)
    ::HermesAgent::Client::Resources::Skills.new(transport).list
    assert_equal("/v1/skills", transport.requested_path)
  end

  it "returns an array of Skill entities" do
    transport = ::HermesAgent::Tests::FakeTransport.new(list_payload)
    skills = ::HermesAgent::Client::Resources::Skills.new(transport).list
    assert_kind_of(::Array, skills)
    assert_equal(2, skills.length)
    assert(skills.all?(::HermesAgent::Client::Entities::Skill))
    assert_equal(["apple-notes", "claude-code"], skills.map(&:name))
  end

  it "returns an empty array when data is missing" do
    transport = ::HermesAgent::Tests::FakeTransport.new("object" => "list")
    assert_equal([], ::HermesAgent::Client::Resources::Skills.new(transport).list)
  end

  it "returns an empty array when data is not an array" do
    transport = ::HermesAgent::Tests::FakeTransport.new("data" => "nonsense")
    assert_equal([], ::HermesAgent::Client::Resources::Skills.new(transport).list)
  end

  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(api_key: nil)
    assert_instance_of(::HermesAgent::Client::Resources::Skills, client.skills)
    assert_same(client.skills, client.skills)
  end
end

describe "skills" do
  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    it "lists skills from the live gateway" do
      skills = client.skills.list
      assert_kind_of(::Array, skills)
      skills.each do |skill|
        assert_instance_of(::HermesAgent::Client::Entities::Skill, skill)
        assert_kind_of(::String, skill.name)
      end
    end
  end
end
