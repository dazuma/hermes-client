# frozen_string_literal: true

require "hermes_agent/client/entity"
require "hermes_agent/client/entities/run"

module HermesAgent
  class Client
    module Entities
      ##
      # A message in session chat: the assistant's reply on a
      # {SessionChatCompletion#message}.
      #
      class SessionChatMessage < Entity
        ##
        # Who the message is from, e.g. `"assistant"`.
        # @return [String, nil]
        #
        def role
          self["role"]
        end

        ##
        # The message text.
        # @return [String, nil]
        #
        def content
          self["content"]
        end
      end

      ##
      # The token usage of a session-chat turn ({SessionChatCompletion#usage}).
      # Like the Responses API and runs (and unlike chat completions), session
      # chat reports `input_tokens`/`output_tokens` rather than
      # `prompt_tokens`/`completion_tokens`. The server may add other keys;
      # read them with {#[]}.
      #
      class SessionChatUsage < Entity
        ##
        # The number of tokens in the input, including the context loaded from
        # the session's transcript.
        # @return [Integer, nil]
        #
        def input_tokens
          self["input_tokens"]
        end

        ##
        # The number of tokens in the generated output.
        # @return [Integer, nil]
        #
        def output_tokens
          self["output_tokens"]
        end

        ##
        # The total number of tokens used (input plus output).
        # @return [Integer, nil]
        #
        def total_tokens
          self["total_tokens"]
        end
      end

      ##
      # The result of one session-chat turn ({Resources::Sessions#chat}): the
      # body of `POST /api/sessions/{id}/chat` (`object:
      # "hermes.session.chat.completion"`).
      #
      # **{#status} is the only failure signal.** A failed or partial turn is
      # still a `200` with no error field, so nothing raises: check
      # {#completed?} (or {#status}) before trusting {#text}.
      #
      # {#run_id} and {#error} come only from a streamed turn's aggregate,
      # which adds them to a payload of the same shape; on a sync result both
      # are `nil`.
      #
      class SessionChatCompletion < Entity
        ##
        # The object type, `"hermes.session.chat.completion"`.
        # @return [String, nil]
        #
        def object
          self["object"]
        end

        ##
        # The turn's outcome: `"completed"`, `"failed"`, `"incomplete"` (a
        # partial turn, such as one that ran out of iterations), or
        # `"cancelled"`. A turn that did not complete is still a successful
        # response, so this is the only signal; see also {#completed?},
        # {#failed?}, {#incomplete?} and {#cancelled?}.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # Whether the turn completed ({#status} is `"completed"`).
        # @return [boolean]
        #
        def completed?
          status == "completed"
        end

        ##
        # Whether the turn failed ({#status} is `"failed"`).
        # @return [boolean]
        #
        def failed?
          status == "failed"
        end

        ##
        # Whether the turn ended partial ({#status} is `"incomplete"`).
        # @return [boolean]
        #
        def incomplete?
          status == "incomplete"
        end

        ##
        # Whether the turn was cancelled ({#status} is `"cancelled"`).
        # @return [boolean]
        #
        def cancelled?
          status == "cancelled"
        end

        ##
        # The **effective** session id. It can differ from the id the turn was
        # sent to when the server compressed the conversation mid-turn,
        # continuing it in a new session; send later turns to this id.
        # @return [String, nil]
        #
        def session_id
          self["session_id"]
        end

        ##
        # The assistant's reply, wrapped in a {SessionChatMessage}. Returns
        # `nil` when the field is absent.
        # @return [SessionChatMessage, nil]
        #
        def message
          raw = self["message"]
          raw.is_a?(::Hash) ? SessionChatMessage.new(raw) : nil
        end

        ##
        # The reply text: {#message}'s {SessionChatMessage#content}, or `nil`
        # without a message.
        # @return [String, nil]
        #
        def text
          message&.content
        end

        ##
        # The token usage, wrapped in a {SessionChatUsage}. Returns `nil` when
        # the field is absent.
        # @return [SessionChatUsage, nil]
        #
        def usage
          raw = self["usage"]
          raw.is_a?(::Hash) ? SessionChatUsage.new(raw) : nil
        end

        ##
        # The model routing the turn resolved to, wrapped in a {RunRuntime}
        # (the same server structure runs report). When a session model lock
        # is active it also carries `model_lock` (`"accepted"` or
        # `"confirmed"`), read with {Entity#[]}. Returns `nil` when the field
        # is absent.
        # @return [RunRuntime, nil]
        #
        def runtime
          raw = self["runtime"]
          raw.is_a?(::Hash) ? RunRuntime.new(raw) : nil
        end

        ##
        # The id of the run that carried a streamed turn, the handle for
        # {Resources::Runs#get} and {Resources::Runs#stop}. Always `nil` on a
        # sync result: the sync route exposes no run id.
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # The error message of a streamed turn that raised (its {#status} is
        # then `"failed"`). Always `nil` on a sync result, which carries no
        # error field.
        # @return [String, nil]
        #
        def error
          self["error"]
        end
      end
    end
  end
end
