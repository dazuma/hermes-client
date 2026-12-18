# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # One row of a session's transcript, as returned by
      # {Resources::Sessions#transcript} (`GET /api/sessions/{id}/messages`).
      #
      # Every field the server returns is a reader; the server sends them all,
      # `null`-filled. The entity adds no role predicates or filtering helpers:
      # read {#role} and tolerate values you don't know.
      #
      # **Roles** include `"user"`, `"assistant"`, `"tool"` and
      # `"session_meta"` (a bookkeeping row with `nil` {#content}), and may
      # grow.
      #
      class TranscriptMessage < Entity
        ##
        # The message id. An integer that increases across the server's whole
        # store, so ids are **not contiguous** within one session. A fork's
        # copy of a transcript gets new ids.
        # @return [Integer, nil]
        #
        def id
          self["id"]
        end

        ##
        # The id of the session that stores the row. It can differ from the
        # session asked for, since a compressed conversation's transcript
        # spans its ancestors.
        # @return [String, nil]
        #
        def session_id
          self["session_id"]
        end

        ##
        # Who the message is from: `"user"`, `"assistant"`, `"tool"`,
        # `"session_meta"`, or a value added later.
        # @return [String, nil]
        #
        def role
          self["role"]
        end

        ##
        # The message text. On a `"tool"` row, the raw tool-result string. `nil`
        # on a `"session_meta"` row, and `""` on an assistant row that only
        # calls tools.
        # @return [String, nil]
        #
        def content
          self["content"]
        end

        ##
        # On a `"tool"` row, the id of the tool call it answers.
        # @return [String, nil]
        #
        def tool_call_id
          self["tool_call_id"]
        end

        ##
        # On an assistant row that calls tools, the calls, raw (not wrapped):
        # the OpenAI shape (`id`, `type`, `function` with `name` and
        # `arguments`) plus `call_id` and `response_item_id`.
        # @return [Array<Hash>, nil]
        #
        def tool_calls
          self["tool_calls"]
        end

        ##
        # On a `"tool"` row, the name of the tool that ran.
        # @return [String, nil]
        #
        def tool_name
          self["tool_name"]
        end

        ##
        # When the message was stored, in epoch seconds.
        # @return [Float, nil]
        #
        def timestamp
          self["timestamp"]
        end

        ##
        # The message's token count, when the server recorded one.
        # @return [Integer, nil]
        #
        def token_count
          self["token_count"]
        end

        ##
        # Why the model stopped, on an assistant row (e.g. `"stop"` or
        # `"tool_calls"`).
        # @return [String, nil]
        #
        def finish_reason
          self["finish_reason"]
        end

        ##
        # The model's reasoning summary, when stored.
        # @return [String, nil]
        #
        def reasoning
          self["reasoning"]
        end

        ##
        # The model's full reasoning content, when stored.
        # @return [String, nil]
        #
        def reasoning_content
          self["reasoning_content"]
        end

        ##
        # A display hint for front ends (e.g. `"hidden"` on a compaction
        # handoff row). **Unreliable for telling user turns apart:** a genuine
        # user turn sent through session chat comes back
        # `"internal_notification"`, a value meant for injected background
        # notices. Filter on {#role} instead.
        # @return [String, nil]
        #
        def display_kind
          self["display_kind"]
        end
      end
    end
  end
end
