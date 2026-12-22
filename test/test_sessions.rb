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

describe ::HermesAgent::Client::Entities::TranscriptMessage do
  let(:user_row) do
    {
      "id" => 606, "session_id" => "wf-research-a", "role" => "user",
      "content" => "Run the shell command date, then reply with just ok.",
      "tool_call_id" => nil, "tool_calls" => nil, "tool_name" => nil,
      "timestamp" => 1_797_529_951.046559, "token_count" => 12, "finish_reason" => nil,
      "reasoning" => "thinking", "reasoning_content" => "deep thinking",
      "display_kind" => "internal_notification"
    }
  end
  let(:tool_calls) do
    [
      {
        "id" => "toolu_015q", "call_id" => "toolu_015q", "response_item_id" => "fc_toolu_015q",
        "type" => "function", "function" => {"name" => "terminal", "arguments" => "{\"command\": \"date\"}"}
      },
    ]
  end
  let(:call_row) do
    {
      "id" => 608, "session_id" => "wf-research-a", "role" => "assistant", "content" => "",
      "finish_reason" => "tool_calls", "tool_calls" => tool_calls
    }
  end
  let(:tool_row) do
    {
      "id" => 609, "role" => "tool", "tool_call_id" => "toolu_015q", "tool_name" => "terminal",
      "content" => "{\"output\": \"Thu Dec 17\", \"exit_code\": 0, \"error\": null}"
    }
  end
  let(:meta_row) { {"id" => 612, "role" => "session_meta", "content" => nil} }

  def transcript_row(payload)
    ::HermesAgent::Client::Entities::TranscriptMessage.new(payload)
  end

  it "reads every field of a user row" do
    row = transcript_row(user_row)
    assert_equal(606, row.id)
    assert_equal("wf-research-a", row.session_id)
    assert_equal("user", row.role)
    assert_equal("Run the shell command date, then reply with just ok.", row.content)
    assert_nil(row.tool_call_id)
    assert_nil(row.tool_calls)
    assert_nil(row.tool_name)
    assert_in_delta(1_797_529_951.046559, row.timestamp)
    assert_equal(12, row.token_count)
    assert_nil(row.finish_reason)
    assert_equal("thinking", row.reasoning)
    assert_equal("deep thinking", row.reasoning_content)
    assert_equal("internal_notification", row.display_kind)
  end

  it "reads a tool-call row's tool_calls raw" do
    row = transcript_row(call_row)
    assert_equal("assistant", row.role)
    assert_equal("", row.content)
    assert_equal("tool_calls", row.finish_reason)
    assert_equal(tool_calls, row.tool_calls)
    assert_instance_of(::Hash, row.tool_calls.first)
    assert_equal("fc_toolu_015q", row.tool_calls.first["response_item_id"])
  end

  it "reads a tool row" do
    row = transcript_row(tool_row)
    assert_equal("tool", row.role)
    assert_equal("toolu_015q", row.tool_call_id)
    assert_equal("terminal", row.tool_name)
    assert_equal(tool_row["content"], row.content)
  end

  it "reads a session_meta row with nil content" do
    row = transcript_row(meta_row)
    assert_equal(612, row.id)
    assert_equal("session_meta", row.role)
    assert_nil(row.content)
  end

  it "reads the truncation fields of a shortened row" do
    row = transcript_row(tool_row.merge("content_truncated" => true, "content_bytes" => 9001, "content_chars" => 9000))
    assert_equal(true, row.content_truncated?)
    assert_equal(9001, row.content_bytes)
    assert_equal(9000, row.content_chars)
  end

  it "reads a row without the truncation keys as not truncated" do
    row = transcript_row(tool_row)
    assert_equal(false, row.content_truncated?)
    assert_nil(row.content_bytes)
    assert_nil(row.content_chars)
  end

  it "returns nil for every field when absent" do
    empty = transcript_row({})
    [:id, :session_id, :role, :content, :tool_call_id, :tool_calls, :tool_name, :timestamp,
     :token_count, :finish_reason, :reasoning, :reasoning_content, :display_kind].each do |reader|
      assert_nil(empty.public_send(reader), "expected #{reader} to be nil")
    end
  end

  it "has no role predicates" do
    refute_respond_to(transcript_row(user_row), :user?)
    refute_respond_to(transcript_row(user_row), :assistant?)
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

  describe "#transcript" do
    let(:transcript_body) do
      {
        "object" => "list", "session_id" => "s1",
        "data" => [
          {"id" => 606, "role" => "user", "content" => "hi"},
          {"id" => 611, "role" => "assistant", "content" => "ok"},
        ],
        "pagination" => {"limit" => 500, "offset" => 0, "order" => "oldest", "returned" => 2}
      }
    end
    let(:transcript_transport) { ::HermesAgent::Tests::FakeTransport.new(transcript_body) }

    it "sends the default limit, offset and order" do
      sessions(transcript_transport).transcript("s1")
      assert_equal("/api/sessions/s1/messages?limit=500&offset=0&order=oldest", transcript_transport.requested_path)
    end

    it "sends a given limit, offset and order" do
      sessions(transcript_transport).transcript("s1", limit: 2, offset: 4, order: :latest)
      assert_equal("/api/sessions/s1/messages?limit=2&offset=4&order=latest", transcript_transport.requested_path)
    end

    it "passes order through unvalidated, as a string too" do
      sessions(transcript_transport).transcript("s1", order: "sideways")
      assert_equal("/api/sessions/s1/messages?limit=500&offset=0&order=sideways",
                   transcript_transport.requested_path)
    end

    it "sends include_compacted when given and omits it when nil" do
      sessions(transcript_transport).transcript("s1", include_compacted: true)
      assert_equal("/api/sessions/s1/messages?limit=500&offset=0&order=oldest&include_compacted=true",
                   transcript_transport.requested_path)
      sessions(transcript_transport).transcript("s1", include_compacted: false)
      assert_equal("/api/sessions/s1/messages?limit=500&offset=0&order=oldest&include_compacted=false",
                   transcript_transport.requested_path)
    end

    it "percent-encodes the id" do
      sessions(transcript_transport).transcript("a?b#c")
      assert_equal("/api/sessions/a%3Fb%23c/messages?limit=500&offset=0&order=oldest",
                   transcript_transport.requested_path)
    end

    it "returns a Page of TranscriptMessage rows with the pagination fields" do
      page = sessions(transcript_transport).transcript("s1")
      assert_instance_of(::HermesAgent::Client::Page, page)
      assert(page.all? { |row| row.is_a?(::HermesAgent::Client::Entities::TranscriptMessage) })
      assert_equal([606, 611], page.map(&:id))
      assert_equal(500, page.limit)
      assert_equal(0, page.offset)
      assert_equal("oldest", page.order)
      assert_equal(2, page.returned)
      assert_equal("s1", page["session_id"])
      assert_equal(false, page.more?)
    end

    it "fetches the next page with the same limit, order and include_compacted" do
      full = {
        "object" => "list", "data" => [{"id" => 1}, {"id" => 2}],
        "pagination" => {"limit" => 2, "offset" => 0, "order" => "latest", "returned" => 2}
      }
      paging = ::HermesAgent::Tests::FakeTransport.new(full)
      page = sessions(paging).transcript("s1", limit: 2, order: :latest, include_compacted: true)
      page.next_page
      assert_equal("/api/sessions/s1/messages?limit=2&offset=2&order=latest&include_compacted=true",
                   paging.requested_path)
    end

    it "sends tool_preview_chars and keeps it on the next page" do
      full = {
        "object" => "list", "data" => [{"id" => 1}, {"id" => 2}],
        "pagination" => {"limit" => 2, "offset" => 0, "order" => "oldest", "returned" => 2}
      }
      paging = ::HermesAgent::Tests::FakeTransport.new(full)
      page = sessions(paging).transcript("s1", limit: 2, tool_preview_chars: 80)
      assert_equal("/api/sessions/s1/messages?limit=2&offset=0&order=oldest&tool_preview_chars=80",
                   paging.requested_path)
      page.next_page
      assert_equal("/api/sessions/s1/messages?limit=2&offset=2&order=oldest&tool_preview_chars=80",
                   paging.requested_path)
    end

    it "sends before_cursor, defaulting to latest order" do
      sessions(transcript_transport).transcript("s1", limit: 2, before_cursor: "c+1=")
      assert_equal("/api/sessions/s1/messages?limit=2&offset=0&order=latest&before_cursor=c%2B1%3D",
                   transcript_transport.requested_path)
    end

    it "passes a given order through with before_cursor" do
      sessions(transcript_transport).transcript("s1", order: :oldest, before_cursor: "c1")
      assert_equal("/api/sessions/s1/messages?limit=500&offset=0&order=oldest&before_cursor=c1",
                   transcript_transport.requested_path)
    end

    it "follows the server's cursor from a latest-order page" do
      full = {
        "object" => "list", "data" => [{"id" => 1}, {"id" => 2}],
        "pagination" => {
          "limit" => 2, "offset" => 3, "order" => "latest", "returned" => 2, "has_more" => true, "next_cursor" => "c1"
        }
      }
      paging = ::HermesAgent::Tests::FakeTransport.new(full)
      page = sessions(paging).transcript("s1", limit: 2, offset: 3, order: :latest, include_compacted: true)
      page.next_page
      assert_equal("/api/sessions/s1/messages?limit=2&offset=0&order=latest&include_compacted=true&before_cursor=c1",
                   paging.requested_path)
    end

    it "refuses auto_paging_each on a page fetched by cursor" do
      body = {"object" => "list", "data" => [], "pagination" => {}}
      page = sessions(::HermesAgent::Tests::FakeTransport.new(body)).transcript("s1", before_cursor: "c1")
      assert_raises(::ArgumentError) { page.auto_paging_each }
    end

    it "refuses auto_paging_each on a latest-order page" do
      page = sessions(transcript_transport).transcript("s1", order: :latest)
      assert_raises(::ArgumentError) { page.auto_paging_each.to_a }
    end

    it "refuses auto_paging_each on a latest-order page even if the server echoes no order" do
      body = {"object" => "list", "data" => [], "pagination" => {"limit" => 500, "offset" => 0, "returned" => 0}}
      page = sessions(::HermesAgent::Tests::FakeTransport.new(body)).transcript("s1", order: "latest")
      assert_raises(::ArgumentError) { page.auto_paging_each.to_a }
    end
  end

  describe "#transcript_message" do
    let(:message_body) do
      {"object" => "hermes.message", "session_id" => "s1", "data" => {"id" => 609, "role" => "tool", "content" => "x"}}
    end
    let(:message_transport) { ::HermesAgent::Tests::FakeTransport.new(message_body) }

    it "fetches one message and unwraps its data" do
      message = sessions(message_transport).transcript_message("s1", 609)
      assert_equal("/api/sessions/s1/messages/609", message_transport.requested_path)
      assert_instance_of(::HermesAgent::Client::Entities::TranscriptMessage, message)
      assert_equal(609, message.id)
      assert_equal("x", message.content)
    end

    it "percent-encodes both ids" do
      sessions(message_transport).transcript_message("a?b", "6/0")
      assert_equal("/api/sessions/a%3Fb/messages/6%2F0", message_transport.requested_path)
    end
  end

  describe "#fork" do
    let(:child_envelope) do
      {"object" => "hermes.session", "session" => {"id" => "child", "parent_session_id" => "s1"}}
    end
    let(:fork_transport) { ::HermesAgent::Tests::FakeTransport.new(child_envelope) }

    it "posts to /api/sessions/{id}/fork" do
      sessions(fork_transport).fork("s1")
      assert_equal("/api/sessions/s1/fork", fork_transport.requested_path)
    end

    it "percent-encodes the source id" do
      sessions(fork_transport).fork("a b?c")
      assert_equal("/api/sessions/a%20b%3Fc/fork", fork_transport.requested_path)
    end

    it "sends an empty object when no keywords are given" do
      sessions(fork_transport).fork("s1")
      assert_equal({}, fork_transport.requested_body)
    end

    it "sends new_id as id, and title" do
      sessions(fork_transport).fork("s1", new_id: "child", title: "Child")
      assert_equal({id: "child", title: "Child"}, fork_transport.requested_body)
    end

    it "merges extra fields" do
      sessions(fork_transport).fork("s1", title: "Child", color: "red")
      assert_equal({title: "Child", color: "red"}, fork_transport.requested_body)
    end

    it "returns the child session, envelope unwrapped" do
      child = sessions(fork_transport).fork("s1")
      assert_instance_of(::HermesAgent::Client::Entities::Session, child)
      assert_equal("child", child.id)
      assert_equal("s1", child.parent_session_id)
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

    # The file's one LLM turn: a cheap run with no tool call seeds a session's
    # transcript, which is then read, paged and forked. Both the source and
    # the child are deleted.
    it "reads, pages and forks a transcript seeded by one run" do
      id = "hermes-client-transcript-#{suffix}"
      child_id = nil
      client.sessions.create(id: id)
      begin
        run = client.runs.create(input: "Reply with just: ok", session_id: id)
        terminal = client.runs.stream_events(run.run_id) { |_event| nil }
        assert_equal("run.completed", terminal.event)

        page = client.sessions.transcript(id)
        assert_instance_of(::HermesAgent::Client::Page, page)
        rows = page.to_a
        assert(rows.all? { |row| row.is_a?(::HermesAgent::Client::Entities::TranscriptMessage) })
        assert(rows.all? { |row| row.id.is_a?(::Integer) })
        roles = rows.map(&:role)
        assert_includes(roles, "user")
        assert_includes(roles, "assistant")
        assert_operator(roles.index("user"), :<, roles.rindex("assistant"))
        assert_equal(rows.map(&:id).sort, rows.map(&:id))
        assert_equal(false, page.more?)
        assert_equal("oldest", page.order)

        walked = client.sessions.transcript(id, limit: 1).auto_paging_each.to_a
        assert_equal(rows.map(&:id), walked.map(&:id))

        latest = client.sessions.transcript(id, limit: 1, order: :latest)
        assert_equal([rows.last.id], latest.map(&:id))
        assert_raises(::ArgumentError) { latest.auto_paging_each }

        # Stepping back from the newest row reaches every row, by cursor on
        # v1.0 and by offset on v0.23.
        stepped = []
        step = latest
        while step
          stepped.unshift(*step.map(&:id))
          step = step.next_page
        end
        assert_equal(rows.map(&:id), stepped)

        if latest.next_cursor
          resumed = client.sessions.transcript(id, limit: 1, before_cursor: latest.next_cursor)
          assert_equal([rows[-2].id], resumed.map(&:id))
          assert_equal(rows.last, client.sessions.transcript_message(id, rows.last.id))
          error = assert_raises(::HermesAgent::Client::NotFoundError) { client.sessions.transcript_message(id, 0) }
          assert_equal("message_not_found", error.code)
        end

        child = client.sessions.fork(id, title: "hermes-client fork #{suffix}")
        child_id = child.id
        assert_instance_of(::HermesAgent::Client::Entities::Session, child)
        refute_equal(id, child.id)
        assert_equal(id, child.parent_session_id)
        assert_equal("hermes-client fork #{suffix}", child.title)

        child_rows = client.sessions.transcript(child.id).to_a
        assert_equal(rows.map { |row| [row.role, row.content] }, child_rows.map { |row| [row.role, row.content] })
        assert_empty(child_rows.map(&:id) & rows.map(&:id))

        source = client.sessions.get(id)
        assert_equal(true, source.ended?)
        assert_equal("branched", source.end_reason)
      ensure
        cleanup(child_id) if child_id
        cleanup(id)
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
