# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # A session: one of the gateway's stored conversations, holding a
      # transcript and its metadata. Every turn from every surface (chat,
      # Responses, runs, the CLI, scheduled jobs, messaging platforms) lands
      # in exactly one session.
      #
      # One class serves every `/api/sessions` endpoint. A session from
      # {Resources::Sessions#list} also carries {#last_active} and {#preview},
      # which read `nil` on a session from any other call.
      #
      # Timestamps are epoch-second floats. The flag readers are strict
      # (`false` when the field is absent). The entity has no navigation
      # methods: read the transcript or the parent session through
      # {Resources::Sessions}, e.g. `client.sessions.get(session.parent_session_id)`.
      #
      class Session < Entity
        ##
        # The session id: client-chosen at create, or minted by the server
        # (`api_<unix seconds>_<8 hex>`). Sessions from other surfaces have
        # ids of other shapes.
        # @return [String, nil]
        #
        def id
          self["id"]
        end

        ##
        # The channel that created the session: `"api_server"` for every
        # session made through the API; others include `"cron"`, `"local"`
        # and `"cli"`. The API refuses turns on a session whose source is not
        # the API's own (such as `"cli"` or `"telegram"`).
        # @return [String, nil]
        #
        def source
          self["source"]
        end

        ##
        # The user the session belongs to: `nil` on a freshly created session,
        # `"api"` after an API turn.
        # @return [String, nil]
        #
        def user_id
          self["user_id"]
        end

        ##
        # The session's model, or `nil` until a create, a turn or a model
        # lock sets it.
        # @return [String, nil]
        #
        def model
          self["model"]
        end

        ##
        # The session's title. Titles are unique across live sessions. A
        # cleared title may read as `""` or `nil`.
        # @return [String, nil]
        #
        def title
          self["title"]
        end

        ##
        # When the session started, in epoch seconds.
        # @return [Float, nil]
        #
        def started_at
          self["started_at"]
        end

        ##
        # When the session ended, in epoch seconds, or `nil` while it is live.
        # @return [Float, nil]
        #
        def ended_at
          self["ended_at"]
        end

        ##
        # Why the session ended (`"branched"` after a fork, or any string set
        # by {Resources::Sessions#update}), or `nil` while it is live.
        # @return [String, nil]
        #
        def end_reason
          self["end_reason"]
        end

        ##
        # The number of stored transcript messages (including the
        # `session_meta` row).
        # @return [Integer, nil]
        #
        def message_count
          self["message_count"]
        end

        ##
        # The number of tool calls made in the session.
        # @return [Integer, nil]
        #
        def tool_call_count
          self["tool_call_count"]
        end

        ##
        # The number of model API calls made in the session.
        # @return [Integer, nil]
        #
        def api_call_count
          self["api_call_count"]
        end

        ##
        # The total input tokens used.
        # @return [Integer, nil]
        #
        def input_tokens
          self["input_tokens"]
        end

        ##
        # The total output tokens used.
        # @return [Integer, nil]
        #
        def output_tokens
          self["output_tokens"]
        end

        ##
        # The total prompt-cache read tokens.
        # @return [Integer, nil]
        #
        def cache_read_tokens
          self["cache_read_tokens"]
        end

        ##
        # The total prompt-cache write tokens.
        # @return [Integer, nil]
        #
        def cache_write_tokens
          self["cache_write_tokens"]
        end

        ##
        # The total reasoning tokens used.
        # @return [Integer, nil]
        #
        def reasoning_tokens
          self["reasoning_tokens"]
        end

        ##
        # The server's estimated cost of the session in US dollars.
        # @return [Float, nil]
        #
        def estimated_cost_usd
          self["estimated_cost_usd"]
        end

        ##
        # The actual cost of the session in US dollars, when the provider
        # reports one.
        # @return [Float, nil]
        #
        def actual_cost_usd
          self["actual_cost_usd"]
        end

        ##
        # The id of the session this one was started from (a fork's original,
        # or a compression or delegate parent), or `nil`. It becomes `nil`
        # when the parent is deleted.
        # @return [String, nil]
        #
        def parent_session_id
          self["parent_session_id"]
        end

        ##
        # When the session last had activity, in epoch seconds. **List rows
        # only**: `nil` on a session from any call but
        # {Resources::Sessions#list}.
        # @return [Float, nil]
        #
        def last_active
          self["last_active"]
        end

        ##
        # The session's first user turn, truncated to about 60 characters, or
        # `""` when there is none. **List rows only**: `nil` on a session from
        # any call but {Resources::Sessions#list}.
        # @return [String, nil]
        #
        def preview
          self["preview"]
        end

        ##
        # Whether the session is pinned in the sidebar. Pinned sessions are
        # appended to every page of {Resources::Sessions#list}.
        # @return [boolean]
        #
        def pinned?
          !!self["pinned"]
        end

        ##
        # Whether the session is archived. Archived sessions never appear in
        # {Resources::Sessions#list} unless they are also pinned.
        # @return [boolean]
        #
        def archived?
          !!self["archived"]
        end

        ##
        # Whether the session is hidden from the default list.
        # @return [boolean]
        #
        def hidden?
          !!self["hidden"]
        end

        ##
        # Whether the session has a stored system prompt (the prompt itself is
        # never returned).
        # @return [boolean]
        #
        def has_system_prompt? # rubocop:disable Naming/PredicatePrefix
          !!self["has_system_prompt"]
        end

        ##
        # Whether the session has a stored model config (the config itself is
        # never returned). Turns `true` after the first turn.
        # @return [boolean]
        #
        def has_model_config? # rubocop:disable Naming/PredicatePrefix
          !!self["has_model_config"]
        end

        ##
        # Whether the session is a delegate (subagent) child. Forks are not
        # internal children. Wire field `is_internal_child`.
        # @return [boolean]
        #
        def internal_child?
          !!self["is_internal_child"]
        end

        ##
        # Whether the session has ended ({#ended_at} is set). An ended session
        # cannot be un-ended.
        # @return [boolean]
        #
        def ended?
          !ended_at.nil?
        end
      end
    end
  end
end
