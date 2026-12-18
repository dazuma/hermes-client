# frozen_string_literal: true

require "uri"

require "hermes_agent/client/entities/session"
require "hermes_agent/client/page"

module HermesAgent
  class Client
    module Resources
      ##
      # The sessions resource: the gateway's stored conversations
      # (`/api/sessions`). Every turn from every surface lands in one session;
      # this resource lists, creates, reads, updates and deletes them.
      #
      # Note this resource lives under `/api/sessions`, **not** `/v1`. None of
      # these calls makes an LLM call.
      #
      # The session model lock (`POST /api/sessions/{id}/model`) is not
      # wrapped; `create`'s `model:` / `provider:` keywords set the same
      # unconfirmed lock.
      #
      class Sessions
        ##
        # Create the resource.
        #
        # @param transport [Transport] The transport used to issue requests.
        #
        # @private
        def initialize(transport)
          @transport = transport
        end

        ##
        # List sessions, most recently active first. Makes exactly one request
        # and returns one {Page}; use {Page#next_page} or
        # {Page#auto_paging_each} to go further.
        #
        # **Archived sessions are never listed** by any filter, **unless they are
        # also pinned**: every pinned session is appended to every page. Hidden
        # sessions are left out unless `include_hidden: true` is given
        # together with `title:`.
        #
        # **Pinned sessions are appended to every page**, after the page's
        # window, so a page can hold more than `limit` rows and repeats them;
        # the server's `has_more` is unreliable as a result. See {Page} for how
        # paging copes. The list has no total count.
        #
        # The filters are passed through as given: the client does not check
        # them.
        #
        # @param limit [Integer] The page size (default 50; the server clamps
        #     it to 200, and silently replaces an invalid value with 50).
        # @param offset [Integer] The number of rows to skip (default 0).
        # @param source [String, nil] Only sessions from this source (exact
        #     match, e.g. `"api_server"` or `"cli"`); an unknown source gives an
        #     empty list. Omitted when `nil`.
        # @param include_children [Boolean, nil] Whether to also list delegate
        #     (subagent) children and compression continuations. Forks are
        #     listed either way. Omitted when `nil` (the server default is
        #     `false`).
        # @param title [String, nil] Only the session with this exact (trimmed)
        #     title. Omitted when `nil`.
        # @param include_hidden [Boolean, nil] Whether to include hidden
        #     sessions. **Honored only together with `title:`**; ignored
        #     otherwise. Omitted when `nil`.
        # @return [Page<Entities::Session>] One page of sessions. Each row also
        #     carries {Entities::Session#last_active} and
        #     {Entities::Session#preview}.
        # @raise [APIError] If the server returns a non-2xx response.
        #
        def list(limit: 50, offset: 0, source: nil, include_children: nil, title: nil, include_hidden: nil)
          params = {
            limit: limit, offset: offset, source: source,
            include_children: include_children, title: title, include_hidden: include_hidden
          }.compact
          body = @transport.get("/api/sessions?#{::URI.encode_www_form(params)}")
          fetcher = ->(next_params) { list(**next_params) }
          Page.new(body, entity_class: Entities::Session, params: params, fetcher: fetcher)
        end

        ##
        # Create a session. Every keyword is optional; with none, the server
        # mints an id and creates an empty, untitled session.
        #
        # `source` is deliberately not a keyword: the server silently turns an
        # unknown value into `"api_server"`, and a non-API source (such as
        # `"cli"`) makes the server refuse every later API turn on the session.
        # It, `require_model_lock` and `model_options` stay reachable through
        # `extra`.
        #
        # **"Bot Chat" trap:** a create with `title: "Bot Chat"` and no `id:`
        # is diverted to the server's peer-DM "Bot Chat" path, which behaves
        # differently and fails with its own errors (such as `400
        # bot_chat_parameters_unsupported`).
        #
        # @param id [String, nil] The session id; the server mints one when
        #     omitted. Surrounding whitespace is stripped. At most 256
        #     characters, with no line breaks or NUL, and no `..`, `/`, `\`
        #     or leading drive letter (such as `C:`). Other characters (`?`,
        #     `#`, spaces, ...) are allowed; the client escapes ids in paths.
        #     **A deleted session's id is retired for good** and cannot be
        #     reused. Omitted when `nil`.
        # @param title [String, nil] The title, which must not be in use by a
        #     live session. Omitted when `nil`.
        # @param system_prompt [String, nil] A system prompt stored for later
        #     turns (never read back; see
        #     {Entities::Session#has_system_prompt?}). Omitted when `nil`.
        # @param model [String, nil] A model for the session (`provider::model`
        #     is split). The server stores it, with `provider:`, as an
        #     **unconfirmed model lock** that only session chat reads; chat,
        #     Responses and runs turns ignore it. Omitted when `nil`.
        # @param provider [String, nil] A provider for the session's model lock
        #     (see `model:`). Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        # @return [Entities::Session] The created session.
        # @raise [ConflictError] If the id is in use (`409 session_exists`) or
        #     belonged to a deleted session (`409 session_deleted`).
        # @raise [BadRequestError] On invalid input (`400`): a bad id
        #     (`invalid_session_id`), a title already in use (`invalid_title`;
        #     nothing is created), or a non-string system prompt
        #     (`invalid_system_prompt`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(id: nil, title: nil, system_prompt: nil, model: nil, provider: nil, **extra)
          body = {id: id, title: title, system_prompt: system_prompt, model: model, provider: provider}.compact
          body.merge!(extra)
          Entities::Session.new(@transport.post("/api/sessions", body).body["session"])
        end

        ##
        # Retrieve a session by id. Hidden sessions and delegate children are
        # returned too.
        #
        # @param id [String] The session id.
        # @return [Entities::Session] The session.
        # @raise [NotFoundError] If no such session exists (including a
        #     deleted one).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def get(id)
          Entities::Session.new(@transport.get(session_path(id))["session"])
        end

        ##
        # Update a session's metadata, or end it. Only the given fields
        # change; with none, this is a no-op that returns the session.
        #
        # The server writes the fields **one at a time, not atomically**: a
        # title conflict fails before anything is written, but a later failure
        # can leave earlier fields applied.
        #
        # @param id [String] The session id.
        # @param title [String, nil] A new title, which must not be in use by
        #     another live session. **`""` clears the title.** Omitted when
        #     `nil`.
        # @param pinned [Boolean, nil] Whether to pin the session.
        #     **`pinned: true` also clears `hidden`.** Omitted when `nil`.
        # @param archived [Boolean, nil] Whether to archive the session;
        #     archived sessions vanish from every {#list} (unless also pinned),
        #     and `false` restores
        #     one. Omitted when `nil`.
        # @param hidden [Boolean, nil] Whether to hide the session from the
        #     default {#list}. Omitted when `nil`.
        # @param unread [Boolean, nil] Whether to mark the session unread.
        #     **Write-only**: the server accepts it but never returns it.
        #     Omitted when `nil`.
        # @param end_reason [String, nil] A non-empty string **ends** the
        #     session, setting {Entities::Session#ended_at}. The first value
        #     wins: a later one does not change it, `""` does not clear it, and
        #     nothing un-ends a session. Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        #     The server currently rejects any field it does not know with
        #     `400 unsupported_session_field`.
        # @return [Entities::Session] The updated session.
        # @raise [NotFoundError] If no such session exists (checked before the
        #     body).
        # @raise [BadRequestError] On invalid input (`400`): a title already in
        #     use (`invalid_title`), a non-boolean flag
        #     (`invalid_session_field`), or an unknown field
        #     (`unsupported_session_field`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def update(id, title: nil, pinned: nil, archived: nil, hidden: nil, unread: nil, end_reason: nil, **extra)
          body = {
            title: title, pinned: pinned, archived: archived,
            hidden: hidden, unread: unread, end_reason: end_reason
          }.compact
          body.merge!(extra)
          Entities::Session.new(@transport.patch(session_path(id), body)["session"])
        end

        ##
        # Delete a session for good: its transcript, its compression lineage
        # and its delegate children go with it. Fork children survive, with
        # their {Entities::Session#parent_session_id} cleared. **The id is
        # retired**: {#create} can never reuse it.
        #
        # **Not idempotent:** deleting an already-deleted session raises
        # {NotFoundError}. Since a failed connection is retried automatically,
        # a delete that succeeded but lost its response can also come back as
        # {NotFoundError} from the retry.
        #
        # @param id [String] The session id.
        # @return [Boolean] `true` (mapped from the server's `deleted: true`).
        # @raise [NotFoundError] If no such session exists (including one
        #     already deleted).
        # @raise [ConflictError] If the session has a turn in progress (`409
        #     session_active_turn`).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def delete(id)
          @transport.delete(session_path(id))["deleted"] == true
        end

        private

        # The path of one session. Session ids are caller-chosen and may hold
        # characters such as `?`, `#`, `%` or spaces, so the id is
        # percent-encoded as a single path segment.
        def session_path(id)
          "/api/sessions/#{::URI.encode_uri_component(id.to_s)}"
        end
      end
    end
  end
end
