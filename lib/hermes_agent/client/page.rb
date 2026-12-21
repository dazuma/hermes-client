# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    ##
    # One page of a server-paged list.
    #
    # A list method that the server pages makes exactly one request and returns
    # a `Page`. It wraps each row in the resource's entity class and is
    # `Enumerable` over **this page's** rows only (`#each`, `#map`, `#to_a`,
    # ...). To go further, ask for the {#next_page}, or walk every row from
    # this page onward with {#auto_paging_each}.
    #
    #     page = client.sessions.list(limit: 20)
    #     page.each { |session| puts session.id }        # this page only
    #     page.auto_paging_each { |session| ... }        # every page
    #
    # The raw body is available through {#to_h} and {#[]}, and the raw paging
    # fields through {#limit}, {#offset}, {#has_more}, {#next_cursor}, {#order}
    # and {#returned}. Depending on the list, the server puts the paging fields at
    # the top level of the body or under a `pagination` object; the readers
    # look in either place and read `nil` for a field the list lacks.
    #
    # Unlike an {Entity}, a page holds a hook back to its resource so it can
    # fetch further pages.
    #
    class Page
      include ::Enumerable

      ##
      # Wrap one page of a paged list.
      #
      # @param body [Hash] The parsed response body, with string keys. Its
      #     rows are read from `data`, and its paging fields from `pagination`
      #     when that is an object, else from the top level.
      # @param entity_class [Class] The entity class each row is wrapped in.
      # @param params [Hash] The paging parameters and filters (symbol keys)
      #     of the request that produced this page, including `:limit` and
      #     `:offset`, and `:order` where the list takes one. The next page is
      #     fetched with these, `:limit` and `:offset` updated, and
      #     `:before_cursor` added when the server gave a cursor to follow.
      # @param fetcher [#call] Called with a params hash to fetch another page
      #     of the same list; returns a `Page`.
      #
      # @private
      def initialize(body, entity_class:, params:, fetcher:)
        @body = (body || {}).freeze
        @rows = Array(@body["data"]).map { |row| entity_class.new(row) }.freeze
        paging = @body["pagination"]
        @paging = paging.is_a?(::Hash) ? paging : @body
        @params = params.dup.freeze
        @fetcher = fetcher
        freeze
      end

      ##
      # Yield each row of **this page** (no further pages are fetched).
      #
      # @yieldparam row [Entity] A row, wrapped in the list's entity class.
      # @return [self, Enumerator] `self` with a block, or an `Enumerator`
      #     over this page's rows without one.
      #
      def each(&block)
        return enum_for(:each) { @rows.size } unless block
        @rows.each(&block)
        self
      end

      ##
      # Read a raw field of the response body by its server-side (string) key.
      #
      # @param key [String] The field name.
      # @return [Object, nil] The raw value, or `nil` if absent.
      #
      def [](key)
        @body[key]
      end

      ##
      # The full parsed response body (frozen).
      #
      # @return [Hash] The raw response body with string keys.
      #
      def to_h
        @body
      end

      ##
      # The page size: the server's echoed `limit`, else the one requested.
      #
      # @return [Integer, nil]
      #
      def limit
        @paging["limit"] || @params[:limit]
      end

      ##
      # The number of rows skipped before this page: the server's echoed
      # `offset`, else the one requested. It is `0` on a page fetched by
      # cursor, which says nothing about where that page sits.
      #
      # @return [Integer, nil]
      #
      def offset
        @paging["offset"] || @params[:offset]
      end

      ##
      # The server's `has_more` flag, on a list that reports one, else `nil`.
      #
      # **Unreliable on the sessions list:** the server can report `false`
      # while more rows remain (for example when a pinned session falls inside
      # the page). Use {#more?} instead, which never consults this flag. A
      # transcript reports the flag only on a `"latest"` {#order} page from
      # Hermes v1.0 or later.
      #
      # @return [boolean, nil]
      #
      def has_more # rubocop:disable Naming/PredicatePrefix
        @paging["has_more"]
      end

      ##
      # The server's opaque cursor for the page after this one, on a list that
      # reports one, else `nil`. Only a transcript page in `"latest"` {#order}
      # has one, from Hermes v1.0 or later.
      #
      # {#next_page} follows it for you. Read it to resume later without
      # keeping this page: pass it to {Resources::Sessions#transcript} as
      # `before_cursor:`.
      #
      # `nil` does not by itself mean the last page, since an older server
      # sends no cursor at all. Use {#more?} to tell.
      #
      # @return [String, nil]
      #
      def next_cursor
        @paging["next_cursor"]
      end

      ##
      # Which end of the list {#offset} counts from (`"oldest"` or
      # `"latest"`), on a list that reports one, else `nil`. Rows within a
      # page are in the list's natural order either way.
      #
      # @return [String, nil]
      #
      def order
        @paging["order"]
      end

      ##
      # The number of rows the server says it returned, on a list that
      # reports one, else `nil`.
      #
      # @return [Integer, nil]
      #
      def returned
        @paging["returned"]
      end

      ##
      # Whether another page may follow this one.
      #
      # This is the client's own rule, never the server's {#has_more}: `false`
      # when the page holds fewer than {#limit} rows (the window was short, so
      # this is certainly the last page), otherwise `true`. A `true` answer
      # can still lead to an empty next page. It is also `false` when
      # {#limit} is not a positive integer, since paging could not advance.
      #
      # A transcript page in `"latest"` {#order} from Hermes v1.0 or later is
      # the exception: there the answer is exact, and is whether the server
      # gave a {#next_cursor}.
      #
      # On a list that repeats rows on every page (the sessions list appends
      # every pinned session to each page), `true` can persist past the real
      # end: once {#limit} or more repeated rows pad each page, every page
      # looks full. A loop over {#next_page} that stops only on `nil` then
      # never ends; use {#auto_paging_each}, which also stops on a page with
      # no unseen row, or apply that check yourself.
      #
      # @return [boolean]
      #
      def more?
        page_size = limit
        return false unless page_size.is_a?(::Integer) && page_size.positive?
        cursor_paged? ? !next_cursor.nil? : @rows.size >= page_size
      end

      ##
      # Fetch the page after this one: at {#offset} + {#limit}, with the same
      # limit and filters. On a page in `"latest"` {#order}, this moves to
      # older rows.
      #
      # If the server gave a {#next_cursor}, this follows it instead of the
      # offset, so messages that arrive between calls don't shift the pages.
      # Hermes v0.23 gives none, and there a new message can make the next
      # page repeat rows.
      #
      # @return [Page, nil] The next page, or `nil` (without a request) when
      #     {#more?} is `false`.
      # @raise [Error] if the request fails.
      #
      def next_page
        return nil unless more?
        # The server refuses a cursor together with a non-zero offset.
        position = cursor_paged? ? {offset: 0, before_cursor: next_cursor} : {offset: (offset || 0) + limit}
        @fetcher.call(@params.merge(limit: limit, **position))
      end

      ##
      # Yield every row from this page onward, fetching further pages as
      # needed with this page's limit and filters.
      #
      # Rows are **deduped by `id`**: a row whose id was already yielded is
      # skipped. The walk ends after a page for which {#more?} is `false`, or
      # after a page that yields no row not already seen (so a page padded to
      # its limit with repeated rows cannot loop forever).
      #
      # A walk must run oldest-first, so on a page in `"latest"` {#order} this
      # raises `ArgumentError`, whether or not the server gave a cursor. Use
      # {#next_page} to step through such a list by hand.
      #
      # **Limits:**
      #
      # - If {#limit} or more pinned sessions sit next to each other in
      #   last-activity order, a sessions walk can stop early, because a
      #   window can then hold only rows already seen.
      # - A sessions walk is a **best-effort snapshot**. The list is ordered by
      #   last activity, so a session that gets a turn mid-walk jumps to the
      #   front: dedupe absorbs the repeat, but a session can be skipped. The
      #   server offers no cursor or snapshot to prevent this.
      #
      # @yieldparam row [Entity] A row, wrapped in the list's entity class.
      # @return [nil, Enumerator::Lazy] `nil` with a block, or a lazy
      #     enumerator without one; no further page is fetched until it is
      #     iterated that far.
      # @raise [ArgumentError] if this page is in `"latest"` order.
      # @raise [Error] if fetching a page fails.
      #
      def auto_paging_each(&block)
        if latest_order?
          raise ::ArgumentError, "auto_paging_each cannot walk a list in latest order; use next_page"
        end
        return enum_for(:auto_paging_each).lazy unless block
        walk(&block)
        nil
      end

      private

      def latest_order?
        order.to_s == "latest" || @params[:order].to_s == "latest"
      end

      # Whether the server pages this list by cursor. It is the key that
      # counts, not its value: a null cursor marks the last page, while a
      # missing key means the server (v0.23) knows no cursors, and would
      # ignore one and return the newest page again.
      def cursor_paged?
        latest_order? && @paging.key?("next_cursor")
      end

      def walk
        seen = {}
        page = self
        while page
          fresh = false
          page.each do |row|
            id = row["id"]
            unless id.nil?
              next if seen.key?(id)
              seen[id] = true
            end
            fresh = true
            yield row
          end
          page = fresh ? page.next_page : nil
        end
      end
    end
  end
end
