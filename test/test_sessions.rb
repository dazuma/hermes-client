# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::Session do
  let(:payload) do
    {
      "id" => "wf-research-a", "source" => "api_server", "user_id" => "api",
      "model" => "claude-sonnet-5-5", "title" => "Research A",
      "started_at" => 1_797_529_935.3550851, "ended_at" => 1_797_530_000.25, "end_reason" => "done",
      "message_count" => 5, "tool_call_count" => 1, "api_call_count" => 2,
      "input_tokens" => 6, "output_tokens" => 55, "cache_read_tokens" => 28_326,
      "cache_write_tokens" => 2856, "reasoning_tokens" => 0,
      "estimated_cost_usd" => 0.0105346, "actual_cost_usd" => 0.011,
      "parent_session_id" => "wf-parent", "pinned" => true, "archived" => true, "hidden" => true,
      "has_system_prompt" => true, "has_model_config" => true, "is_internal_child" => true,
      "last_active" => 1_797_530_100.5, "preview" => "Tell me about...",
      "_lineage_root_id" => "wf-root"
    }
  end
  let(:session) { ::HermesAgent::Client::Entities::Session.new(payload) }
  let(:empty) { ::HermesAgent::Client::Entities::Session.new({}) }

  it "reads the identity and descriptive fields" do
    assert_equal("wf-research-a", session.id)
    assert_equal("api_server", session.source)
    assert_equal("api", session.user_id)
    assert_equal("claude-sonnet-5-5", session.model)
    assert_equal("Research A", session.title)
    assert_equal("wf-parent", session.parent_session_id)
  end

  it "reads the timestamps as epoch floats" do
    assert_in_delta(1_797_529_935.3550851, session.started_at)
    assert_in_delta(1_797_530_000.25, session.ended_at)
    assert_in_delta(1_797_530_100.5, session.last_active)
  end

  it "reads the end reason and ended?" do
    assert_equal("done", session.end_reason)
    assert_equal(true, session.ended?)
  end

  it "reads the counters" do
    assert_equal(5, session.message_count)
    assert_equal(1, session.tool_call_count)
    assert_equal(2, session.api_call_count)
    assert_equal(6, session.input_tokens)
    assert_equal(55, session.output_tokens)
    assert_equal(28_326, session.cache_read_tokens)
    assert_equal(2856, session.cache_write_tokens)
    assert_equal(0, session.reasoning_tokens)
    assert_in_delta(0.0105346, session.estimated_cost_usd)
    assert_in_delta(0.011, session.actual_cost_usd)
  end

  it "reads the list-only preview" do
    assert_equal("Tell me about...", session.preview)
  end

  it "reads the boolean flags" do
    assert_equal(true, session.pinned?)
    assert_equal(true, session.archived?)
    assert_equal(true, session.hidden?)
    assert_equal(true, session.has_system_prompt?)
    assert_equal(true, session.has_model_config?)
    assert_equal(true, session.internal_child?)
  end

  it "reads false boolean flags as false" do
    falsy = ::HermesAgent::Client::Entities::Session.new(
      "pinned" => false, "archived" => false, "hidden" => false,
      "has_system_prompt" => false, "has_model_config" => false, "is_internal_child" => false
    )
    assert_equal(false, falsy.pinned?)
    assert_equal(false, falsy.archived?)
    assert_equal(false, falsy.hidden?)
    assert_equal(false, falsy.has_system_prompt?)
    assert_equal(false, falsy.has_model_config?)
    assert_equal(false, falsy.internal_child?)
  end

  it "reads strict false booleans when the keys are absent" do
    assert_equal(false, empty.pinned?)
    assert_equal(false, empty.archived?)
    assert_equal(false, empty.hidden?)
    assert_equal(false, empty.has_system_prompt?)
    assert_equal(false, empty.has_model_config?)
    assert_equal(false, empty.internal_child?)
    assert_equal(false, empty.ended?)
  end

  it "is not ended when ended_at is null" do
    live = ::HermesAgent::Client::Entities::Session.new("ended_at" => nil, "end_reason" => nil)
    assert_equal(false, live.ended?)
  end

  it "returns nil for value fields when absent" do
    [:id, :source, :user_id, :model, :title, :started_at, :ended_at, :end_reason,
     :message_count, :tool_call_count, :api_call_count, :input_tokens, :output_tokens,
     :cache_read_tokens, :cache_write_tokens, :reasoning_tokens, :estimated_cost_usd,
     :actual_cost_usd, :parent_session_id, :last_active, :preview].each do |reader|
      assert_nil(empty.public_send(reader), "expected #{reader} to be nil")
    end
  end

  it "leaves _lineage_root_id to raw access" do
    assert_equal("wf-root", session["_lineage_root_id"])
    refute_respond_to(session, :lineage_root_id)
  end

  it "has no navigation methods" do
    refute_respond_to(session, :transcript)
    refute_respond_to(session, :fork)
    refute_respond_to(session, :parent)
  end
end

describe ::HermesAgent::Client::Resources::Sessions do
  let(:session_payload) { {"id" => "s1", "title" => "One", "pinned" => false} }
  let(:envelope) { {"object" => "hermes.session", "session" => session_payload} }
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new(envelope) }
  let(:list_body) do
    {
      "object" => "list",
      "data" => [{"id" => "s1", "last_active" => 1.5, "preview" => "hi"}, {"id" => "s2", "preview" => ""}],
      "limit" => 50, "offset" => 0, "has_more" => false
    }
  end
  let(:list_transport) { ::HermesAgent::Tests::FakeTransport.new(list_body) }

  def sessions(with = transport)
    ::HermesAgent::Client::Resources::Sessions.new(with)
  end

  describe "#list" do
    it "sends the default limit and offset" do
      sessions(list_transport).list
      assert_equal("/api/sessions?limit=50&offset=0", list_transport.requested_path)
    end

    it "sends a given limit and offset" do
      sessions(list_transport).list(limit: 10, offset: 20)
      assert_equal("/api/sessions?limit=10&offset=20", list_transport.requested_path)
    end

    it "sends every filter, booleans spelled true/false" do
      sessions(list_transport).list(source: "cli", include_children: true, title: "My title",
                                    include_hidden: false)
      assert_equal(
        "/api/sessions?limit=50&offset=0&source=cli&include_children=true&title=My+title&include_hidden=false",
        list_transport.requested_path
      )
    end

    it "omits nil filters" do
      sessions(list_transport).list(title: "x")
      assert_equal("/api/sessions?limit=50&offset=0&title=x", list_transport.requested_path)
    end

    it "returns a Page of Session rows" do
      page = sessions(list_transport).list
      assert_instance_of(::HermesAgent::Client::Page, page)
      assert(page.all? { |row| row.is_a?(::HermesAgent::Client::Entities::Session) })
      assert_equal(["s1", "s2"], page.map(&:id))
      assert_in_delta(1.5, page.first.last_active)
      assert_equal("hi", page.first.preview)
      assert_equal(50, page.limit)
      assert_equal(0, page.offset)
      assert_equal(false, page.has_more)
    end

    it "fetches the next page with the same limit and filters" do
      full = {"object" => "list", "data" => [{"id" => "a"}, {"id" => "b"}], "limit" => 2, "offset" => 0}
      paging = ::HermesAgent::Tests::FakeTransport.new(full)
      page = sessions(paging).list(limit: 2, source: "cli")
      page.next_page
      assert_equal("/api/sessions?limit=2&offset=2&source=cli", paging.requested_path)
    end
  end

  describe "#create" do
    it "posts to /api/sessions" do
      sessions.create
      assert_equal("/api/sessions", transport.requested_path)
    end

    it "sends an empty object when no keywords are given" do
      sessions.create
      assert_equal({}, transport.requested_body)
    end

    it "sends every given keyword" do
      sessions.create(id: "s1", title: "One", system_prompt: "Be brief.", model: "m", provider: "p")
      assert_equal({id: "s1", title: "One", system_prompt: "Be brief.", model: "m", provider: "p"},
                   transport.requested_body)
    end

    it "omits nil keywords" do
      sessions.create(id: "s1", title: nil)
      assert_equal({id: "s1"}, transport.requested_body)
    end

    it "merges extra fields" do
      sessions.create(title: "One", source: "cli", require_model_lock: true)
      assert_equal({title: "One", source: "cli", require_model_lock: true}, transport.requested_body)
    end

    it "unwraps the session envelope" do
      result = sessions.create(id: "s1")
      assert_instance_of(::HermesAgent::Client::Entities::Session, result)
      assert_equal(session_payload, result.to_h)
    end
  end

  describe "#get" do
    it "gets /api/sessions/{id}" do
      sessions.get("s1")
      assert_equal("/api/sessions/s1", transport.requested_path)
    end

    it "unwraps the session envelope" do
      result = sessions.get("s1")
      assert_instance_of(::HermesAgent::Client::Entities::Session, result)
      assert_equal("s1", result.id)
      assert_equal("One", result.title)
    end
  end

  describe "id escaping" do
    it "percent-encodes the id as a path segment" do
      sessions.get("a b?c#d%e")
      assert_equal("/api/sessions/a%20b%3Fc%23d%25e", transport.requested_path)
      sessions.update("a?b", title: "x")
      assert_equal("/api/sessions/a%3Fb", transport.requested_path)
      deleted = ::HermesAgent::Tests::FakeTransport.new("deleted" => true)
      sessions(deleted).delete("a#b")
      assert_equal("/api/sessions/a%23b", deleted.requested_path)
    end
  end

  describe "#update" do
    it "patches /api/sessions/{id}" do
      sessions.update("s1", title: "Two")
      assert_equal("/api/sessions/s1", transport.requested_path)
    end

    it "sends every given field" do
      sessions.update("s1", title: "Two", pinned: true, archived: false, hidden: false,
                            unread: true, end_reason: "done")
      assert_equal({title: "Two", pinned: true, archived: false, hidden: false, unread: true, end_reason: "done"},
                   transport.requested_body)
    end

    it "sends an empty object when no keywords are given" do
      sessions.update("s1")
      assert_equal({}, transport.requested_body)
    end

    it "omits nil fields but sends false" do
      sessions.update("s1", pinned: false)
      assert_equal({pinned: false}, transport.requested_body)
    end

    it "sends an empty title, which clears it" do
      sessions.update("s1", title: "")
      assert_equal({title: ""}, transport.requested_body)
    end

    it "merges extra fields" do
      sessions.update("s1", hidden: true, color: "red")
      assert_equal({hidden: true, color: "red"}, transport.requested_body)
    end

    it "unwraps the session envelope" do
      result = sessions.update("s1", title: "Two")
      assert_instance_of(::HermesAgent::Client::Entities::Session, result)
      assert_equal("s1", result.id)
    end
  end

  describe "#delete" do
    let(:deleted) do
      ::HermesAgent::Tests::FakeTransport.new("object" => "hermes.session.deleted", "id" => "s1", "deleted" => true)
    end

    it "deletes /api/sessions/{id}" do
      sessions(deleted).delete("s1")
      assert_equal("/api/sessions/s1", deleted.requested_path)
    end

    it "returns true" do
      assert_equal(true, sessions(deleted).delete("s1"))
    end
  end
end

describe "sessions" do
  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(base_url: "http://127.0.0.1:8642")
    assert_instance_of(::HermesAgent::Client::Resources::Sessions, client.sessions)
  end

  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end
    let(:suffix) { ::SecureRandom.hex(6) }

    # Delete a session, ignoring one that is already gone, so an ensure can
    # clean up after a test that may or may not have deleted it itself.
    def cleanup(id)
      client.sessions.delete(id)
    rescue ::HermesAgent::Client::NotFoundError
      nil
    end

    # Session CRUD makes no LLM call. Every session made here is deleted.
    it "creates, reads, updates, ends, and deletes a session" do
      id = "hermes-client-test-#{suffix}"
      created = client.sessions.create(id: id, title: "hermes-client crud #{suffix}")
      begin
        assert_instance_of(::HermesAgent::Client::Entities::Session, created)
        assert_equal(id, created.id)
        assert_equal("hermes-client crud #{suffix}", created.title)
        assert_equal("api_server", created.source)
        assert_equal(false, created.ended?)
        assert_nil(created.last_active)
        assert_nil(created.preview)

        fetched = client.sessions.get(id)
        assert_equal(id, fetched.id)
        assert_equal(created.title, fetched.title)

        renamed = client.sessions.update(id, title: "hermes-client renamed #{suffix}")
        assert_equal("hermes-client renamed #{suffix}", renamed.title)

        pinned = client.sessions.update(id, pinned: true)
        assert_equal(true, pinned.pinned?)
        unpinned = client.sessions.update(id, pinned: false)
        assert_equal(false, unpinned.pinned?)

        ended = client.sessions.update(id, end_reason: "hermes-client test")
        assert_equal(true, ended.ended?)
        assert_equal("hermes-client test", ended.end_reason)
        refute_nil(ended.ended_at)

        # First end_reason wins.
        again = client.sessions.update(id, end_reason: "something else")
        assert_equal("hermes-client test", again.end_reason)

        assert_equal(true, client.sessions.delete(id))
      ensure
        cleanup(id)
      end
      assert_raises(::HermesAgent::Client::NotFoundError) { client.sessions.get(id) }
    end

    it "finds a session in the list by its exact title" do
      title = "hermes-client list #{suffix}"
      created = client.sessions.create(title: title)
      begin
        page = client.sessions.list(title: title)
        assert_instance_of(::HermesAgent::Client::Page, page)
        rows = page.to_a
        assert_equal([created.id], rows.map(&:id))
        refute_nil(rows.first.last_active)
        assert_equal("", rows.first.preview)
      ensure
        cleanup(created.id)
      end
    end

    it "refuses a second delete and retires the deleted id" do
      id = "hermes-client-retired-#{suffix}"
      client.sessions.create(id: id)
      begin
        assert_equal(true, client.sessions.delete(id))
        assert_raises(::HermesAgent::Client::NotFoundError) { client.sessions.delete(id) }
        error = assert_raises(::HermesAgent::Client::ConflictError) { client.sessions.create(id: id) }
        assert_equal("session_deleted", error.code)
      ensure
        cleanup(id)
      end
    end

    it "reaches a session whose id has URL-special characters" do
      id = "hermes-client odd?#%-#{suffix}"
      created = client.sessions.create(id: id)
      begin
        assert_equal(id, created.id)
        assert_equal(id, client.sessions.get(id).id)
        assert_equal(id, client.sessions.update(id, title: "hermes-client odd #{suffix}").id)
        assert_equal(true, client.sessions.delete(id))
      ensure
        cleanup(id)
      end
    end

    it "lists an archived session only while it is also pinned" do
      title = "hermes-client archived #{suffix}"
      created = client.sessions.create(title: title)
      begin
        archived = client.sessions.update(created.id, archived: true)
        assert_equal(true, archived.archived?)
        refute_includes(client.sessions.list(title: title).map(&:id), created.id)
        refute_includes(client.sessions.list(limit: 200).map(&:id), created.id)

        client.sessions.update(created.id, pinned: true)
        assert_includes(client.sessions.list(limit: 1).map(&:id), created.id)
        client.sessions.update(created.id, pinned: false)
      ensure
        cleanup(created.id)
      end
    end

    it "refuses a duplicate id on create" do
      id = "hermes-client-dup-#{suffix}"
      client.sessions.create(id: id)
      begin
        error = assert_raises(::HermesAgent::Client::ConflictError) { client.sessions.create(id: id) }
        assert_equal("session_exists", error.code)
      ensure
        cleanup(id)
      end
    end
  end
end
