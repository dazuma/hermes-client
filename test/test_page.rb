# frozen_string_literal: true

require "helper"
require "hermes_agent/client/page"

describe ::HermesAgent::Client::Page do
  # A row entity class standing in for a resource's own (e.g. Session).
  let(:row_class) do
    ::Class.new(::HermesAgent::Client::Entity) do
      def id = self["id"]
    end
  end

  # A stub fetch hook: records each params hash it is given and returns the
  # next canned body (wrapped in a Page that reuses this same hook).
  let(:fetched) { [] }
  let(:bodies) { [] }
  let(:fetcher) do
    lambda do |params|
      fetched << params
      body = bodies.shift or raise "unexpected fetch: #{params.inspect}"
      ::HermesAgent::Client::Page.new(body, entity_class: row_class, params: params, fetcher: fetcher)
    end
  end

  # A sessions-list-style body: paging fields at the top level.
  def list_body(ids, limit:, offset: 0, has_more: nil)
    body = {"object" => "list", "data" => ids.map { |id| {"id" => id} }, "limit" => limit, "offset" => offset}
    body["has_more"] = has_more unless has_more.nil?
    body
  end

  # A transcript-style body: paging fields under `pagination`.
  def transcript_body(ids, limit:, offset: 0, order: "oldest")
    {
      "object" => "list",
      "session_id" => "s1",
      "data" => ids.map { |id| {"id" => id} },
      "pagination" => {"limit" => limit, "offset" => offset, "order" => order, "returned" => ids.size},
    }
  end

  # A v1.0 latest-order transcript body: `pagination` also has `has_more` and
  # `next_cursor`, whose key is present even when null (the last page).
  def cursor_body(ids, limit:, cursor:)
    body = transcript_body(ids, limit: limit, order: "latest")
    body["pagination"].merge!("has_more" => !cursor.nil?, "next_cursor" => cursor)
    body
  end

  def make_page(body, params)
    ::HermesAgent::Client::Page.new(body, entity_class: row_class, params: params, fetcher: fetcher)
  end

  describe "rows" do
    let(:page) { make_page(list_body(["a", "b", "c"], limit: 3), {limit: 3, offset: 0}) }

    it "wraps each row in the given entity class" do
      assert(page.all? { |row| row.instance_of?(row_class) })
      assert_equal(["a", "b", "c"], page.map(&:id))
    end

    it "enumerates only this page's rows, without fetching" do
      assert_equal(3, page.to_a.size)
      assert_equal(3, page.count)
      assert_empty(fetched)
    end

    it "returns an Enumerator from each without a block" do
      assert_kind_of(::Enumerator, page.each)
      assert_equal(["a", "b", "c"], page.each.map(&:id))
    end

    it "treats a body without data as an empty page" do
      page = make_page({"object" => "list", "limit" => 3, "offset" => 0}, {limit: 3, offset: 0})
      assert_equal([], page.to_a)
    end
  end

  describe "raw body access" do
    let(:body) { list_body(["a"], limit: 2, has_more: false) }
    let(:page) { make_page(body, {limit: 2, offset: 0}) }

    it "returns the raw body from to_h" do
      assert_equal(body, page.to_h)
    end

    it "reads a raw field with []" do
      assert_equal("list", page["object"])
      assert_nil(page["missing"])
    end
  end

  describe "paging-field readers" do
    it "reads the top-level idiom (sessions list)" do
      page = make_page(list_body(["a"], limit: 2, offset: 4, has_more: true), {limit: 2, offset: 4})
      assert_equal(2, page.limit)
      assert_equal(4, page.offset)
      assert_equal(true, page.has_more)
      assert_nil(page.order)
      assert_nil(page.returned)
    end

    it "reads the pagination idiom (transcript)" do
      page = make_page(transcript_body(["a", "b"], limit: 5, offset: 10, order: "latest"), {limit: 5, offset: 10})
      assert_equal(5, page.limit)
      assert_equal(10, page.offset)
      assert_equal("latest", page.order)
      assert_equal(2, page.returned)
      assert_nil(page.has_more)
    end

    it "falls back to the request params for limit and offset absent from the body" do
      page = make_page({"data" => [{"id" => "a"}]}, {limit: 7, offset: 14})
      assert_equal(7, page.limit)
      assert_equal(14, page.offset)
    end
  end

  describe "#more?" do
    it "is true at exactly limit rows" do
      assert_predicate(make_page(list_body(["a", "b"], limit: 2), {limit: 2, offset: 0}), :more?)
    end

    it "is false below limit rows" do
      refute_predicate(make_page(list_body(["a"], limit: 2), {limit: 2, offset: 0}), :more?)
    end

    it "is true on a full page even when has_more is false (pinned-row false negative)" do
      assert_predicate(make_page(list_body(["a", "b"], limit: 2, has_more: false), {limit: 2, offset: 0}), :more?)
    end

    it "is false on a short page even when has_more is true" do
      refute_predicate(make_page(list_body(["a"], limit: 2, has_more: true), {limit: 2, offset: 0}), :more?)
    end

    it "is true on a page padded past limit by pinned rows" do
      assert_predicate(make_page(list_body(["a", "b", "p"], limit: 2), {limit: 2, offset: 0}), :more?)
    end

    it "is false when limit is not positive" do
      refute_predicate(make_page(list_body([], limit: 0, has_more: true), {limit: 0, offset: 0}), :more?)
    end

    it "uses the transcript's rows the same way" do
      assert_predicate(make_page(transcript_body(["a", "b"], limit: 2), {limit: 2, offset: 0, order: "oldest"}), :more?)
      refute_predicate(make_page(transcript_body(["a"], limit: 2), {limit: 2, offset: 0, order: "oldest"}), :more?)
    end
  end

  describe "#next_page" do
    it "fetches at offset + limit, keeping limit and filters" do
      page = make_page(list_body(["a", "b"], limit: 2, offset: 4), {limit: 2, offset: 4, archived: true, title: "x"})
      bodies << list_body(["c"], limit: 2, offset: 6)
      nxt = page.next_page
      assert_equal([{limit: 2, offset: 6, archived: true, title: "x"}], fetched)
      assert_instance_of(::HermesAgent::Client::Page, nxt)
      assert_equal(["c"], nxt.map(&:id))
    end

    it "uses the server's effective limit when it differs from the request" do
      page = make_page(list_body(["a", "b"], limit: 2), {limit: 500, offset: 0})
      bodies << list_body([], limit: 2, offset: 2)
      page.next_page
      assert_equal([{limit: 2, offset: 2}], fetched)
    end

    it "returns nil without fetching at the end" do
      page = make_page(list_body(["a"], limit: 2), {limit: 2, offset: 0})
      assert_nil(page.next_page)
      assert_empty(fetched)
    end

    it "works from a latest-order transcript page" do
      params = {limit: 2, offset: 0, order: "latest"}
      page = make_page(transcript_body(["d", "e"], limit: 2, order: "latest"), params)
      bodies << transcript_body(["b", "c"], limit: 2, offset: 2, order: "latest")
      nxt = page.next_page
      assert_equal([{limit: 2, offset: 2, order: "latest"}], fetched)
      assert_equal(["b", "c"], nxt.map(&:id))
    end
  end

  describe "cursor paging (v1.0 latest-order transcript)" do
    let(:params) { {limit: 2, offset: 0, order: :latest} }

    it "reads next_cursor, nil when null or absent" do
      assert_equal("c1", make_page(cursor_body(["d", "e"], limit: 2, cursor: "c1"), params).next_cursor)
      assert_nil(make_page(cursor_body(["d", "e"], limit: 2, cursor: nil), params).next_cursor)
      assert_nil(make_page(transcript_body(["d", "e"], limit: 2, order: "latest"), params).next_cursor)
    end

    it "follows the server's cursor, resetting the offset and keeping the other params" do
      page = make_page(cursor_body(["d", "e"], limit: 2, cursor: "c1"),
                       params.merge(offset: 3, include_compacted: true, tool_preview_chars: 80))
      bodies << cursor_body(["b", "c"], limit: 2, cursor: "c2")
      bodies << cursor_body(["a"], limit: 2, cursor: nil)
      second = page.next_page
      third = second.next_page
      expected = {limit: 2, offset: 0, order: :latest, include_compacted: true, tool_preview_chars: 80}
      assert_equal([expected.merge(before_cursor: "c1"), expected.merge(before_cursor: "c2")], fetched)
      assert_equal(["a"], third.map(&:id))
      assert_nil(third.next_page)
    end

    it "treats a null cursor as the last page, even on a full page" do
      page = make_page(cursor_body(["a", "b"], limit: 2, cursor: nil), params)
      refute_predicate(page, :more?)
      assert_nil(page.next_page)
      assert_empty(fetched)
    end

    it "has more when a cursor is given, even on a short page" do
      assert_predicate(make_page(cursor_body(["a"], limit: 2, cursor: "c1"), params), :more?)
    end

    it "has no more when limit is not positive, whatever the cursor" do
      page = make_page(cursor_body([], limit: 0, cursor: "c1"), params.merge(limit: 0))
      refute_predicate(page, :more?)
    end

    it "pages by offset, sending no cursor, when the key is missing (v0.23)" do
      page = make_page(transcript_body(["d", "e"], limit: 2, order: "latest"), params)
      bodies << transcript_body(["b", "c"], limit: 2, offset: 2, order: "latest")
      page.next_page
      assert_equal([{limit: 2, offset: 2, order: :latest}], fetched)
    end

    it "ignores a cursor on a list that is not in latest order" do
      body = list_body(["a", "b"], limit: 2).merge("next_cursor" => nil)
      page = make_page(body, {limit: 2, offset: 0})
      bodies << list_body(["c"], limit: 2, offset: 2)
      assert_predicate(page, :more?)
      page.next_page
      assert_equal([{limit: 2, offset: 2}], fetched)
    end

    it "still refuses auto_paging_each" do
      page = make_page(cursor_body(["d", "e"], limit: 2, cursor: "c1"), params)
      assert_raises(::ArgumentError) { page.auto_paging_each }
    end
  end

  describe "#auto_paging_each" do
    it "walks every row from this page onward" do
      page = make_page(list_body(["a", "b"], limit: 2), {limit: 2, offset: 0})
      bodies << list_body(["c", "d"], limit: 2, offset: 2)
      bodies << list_body(["e"], limit: 2, offset: 4)
      ids = []
      page.auto_paging_each { |row| ids << row.id }
      assert_equal(["a", "b", "c", "d", "e"], ids)
      assert_equal([{limit: 2, offset: 2}, {limit: 2, offset: 4}], fetched)
    end

    it "walks a transcript in oldest order" do
      params = {limit: 2, offset: 0, order: :oldest}
      page = make_page(transcript_body(["a", "b"], limit: 2), params)
      bodies << transcript_body(["c"], limit: 2, offset: 2)
      assert_equal(["a", "b", "c"], page.auto_paging_each.map(&:id).to_a)
    end

    it "dedupes rows repeated across pages by id (pinned rows on every page)" do
      page = make_page(list_body(["a", "b", "p"], limit: 2), {limit: 2, offset: 0})
      bodies << list_body(["c", "d", "p"], limit: 2, offset: 2)
      bodies << list_body(["e", "p"], limit: 2, offset: 4)
      bodies << list_body(["p"], limit: 2, offset: 6)
      ids = []
      page.auto_paging_each { |row| ids << row.id }
      assert_equal(["a", "b", "p", "c", "d", "e"], ids)
      assert_equal(3, fetched.size)
    end

    it "stops on a full page that holds only seen ids" do
      page = make_page(list_body(["a", "b"], limit: 2), {limit: 2, offset: 0})
      bodies << list_body(["a", "b"], limit: 2, offset: 2)
      ids = []
      page.auto_paging_each { |row| ids << row.id }
      assert_equal(["a", "b"], ids)
      assert_equal(1, fetched.size)
    end

    it "stops on an empty full-looking page" do
      page = make_page(list_body(["a", "b"], limit: 2), {limit: 2, offset: 0})
      bodies << list_body([], limit: 2, offset: 2)
      assert_equal(["a", "b"], page.auto_paging_each.map(&:id).to_a)
      assert_equal(1, fetched.size)
    end

    it "returns a lazy Enumerator without a block, fetching only when iterated" do
      page = make_page(list_body(["a", "b"], limit: 2), {limit: 2, offset: 0})
      bodies << list_body(["c"], limit: 2, offset: 2)
      enum = page.auto_paging_each
      assert_kind_of(::Enumerator::Lazy, enum)
      assert_empty(fetched)
      assert_equal(["a", "b"], enum.first(2).map(&:id))
      assert_empty(fetched)
      assert_equal(["a", "b", "c"], enum.map(&:id).to_a)
      assert_equal(1, fetched.size)
    end

    it "raises ArgumentError on a latest-order page" do
      page = make_page(transcript_body(["d", "e"], limit: 2, order: "latest"), {limit: 2, offset: 0, order: :latest})
      assert_raises(::ArgumentError) { page.auto_paging_each { |_row| nil } }
      assert_raises(::ArgumentError) { page.auto_paging_each }
      assert_empty(fetched)
    end

    it "raises ArgumentError when only the request params say latest" do
      page = make_page({"data" => [{"id" => "d"}]}, {limit: 2, offset: 0, order: "latest"})
      assert_raises(::ArgumentError) { page.auto_paging_each }
    end

    it "refuses to walk a latest page that next_page can still step from" do
      page = make_page(transcript_body(["d", "e"], limit: 2, order: "latest"), {limit: 2, offset: 0, order: "latest"})
      bodies << transcript_body(["b", "c"], limit: 2, offset: 2, order: "latest")
      assert_raises(::ArgumentError) { page.auto_paging_each }
      assert_equal(["b", "c"], page.next_page.map(&:id))
    end

    it "returns nil with a block" do
      page = make_page(list_body(["a"], limit: 2), {limit: 2, offset: 0})
      assert_nil(page.auto_paging_each { |_row| nil })
    end

    it "always yields rows without an id, which count as unseen" do
      page = make_page({"data" => [{"x" => 1}, {"x" => 2}], "limit" => 2, "offset" => 0}, {limit: 2, offset: 0})
      bodies << {"data" => [{"x" => 1}], "limit" => 2, "offset" => 2}
      assert_equal([1, 2, 1], page.auto_paging_each.map { |row| row["x"] }.to_a)
      assert_equal(1, fetched.size)
    end
  end

  describe "missing or null paging fields" do
    it "falls back to the request params when the body's limit and offset are null" do
      page = make_page({"data" => [{"id" => "a"}], "limit" => nil, "offset" => nil}, {limit: 1, offset: 3})
      assert_equal(1, page.limit)
      assert_equal(3, page.offset)
      assert_predicate(page, :more?)
    end

    it "has no more when limit is absent from both body and params" do
      page = make_page({"data" => [{"id" => "a"}]}, {offset: 0})
      refute_predicate(page, :more?)
      assert_nil(page.next_page)
    end
  end
end
