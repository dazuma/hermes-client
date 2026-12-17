# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::StreamStatus do
  it "reads the kind and text" do
    status = ::HermesAgent::Client::Entities::StreamStatus.new(
      "kind" => "lifecycle", "text" => "Waiting for the provider..."
    )
    assert_equal("lifecycle", status.kind)
    assert_equal("Waiting for the provider...", status.text)
  end

  it "returns nil for fields when absent" do
    status = ::HermesAgent::Client::Entities::StreamStatus.new({})
    assert_nil(status.kind)
    assert_nil(status.text)
  end
end
