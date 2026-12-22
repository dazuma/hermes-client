# frozen_string_literal: true

require "hermes_agent/client/entity"
require "hermes_agent/client/entities/run"
require "hermes_agent/client/entities/transcript_message"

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
        # The `run.*` event names that end a streamed turn, mapped to the
        # {#status} each gives.
        #
        # @private
        TERMINAL_STATUSES = {
          "run.completed" => "completed",
          "run.failed" => "failed",
          "run.cancelled" => "cancelled",
        }.freeze

        ##
        # Rebuild a turn result from the events of a streamed turn
        # ({Resources::Sessions#stream_chat}), in the sync response shape plus
        # {#run_id} and {#error}:
        #
        # - {#status} comes from the last `run.completed` / `run.failed` /
        #   `run.cancelled` event, or is `"failed"` after an `error` event
        #   (which also sets {#error}). A stream never reports `"incomplete"`:
        #   the server folds a partial turn into `"failed"`.
        # - {#message}'s content is the `assistant.completed` event's
        #   {SessionChatEvent#content}, not the joined deltas (which can carry
        #   whitespace the final text has trimmed). It is absent when no
        #   `assistant.completed` arrived.
        # - {#usage} and {#runtime} come from the `run.*` event; {#session_id}
        #   and {#run_id} from the envelope of the event that ended the turn.
        #
        # Returns `nil` for a stream cut short before any `run.*` or `error`
        # event.
        #
        # @param events [Array<SessionChatEvent>] The streamed events, in order.
        # @return [SessionChatCompletion, nil]
        #
        def self.from_events(events)
          last = events.reverse_each.find { |event| TERMINAL_STATUSES.key?(event.event) || event.event == "error" }
          return nil unless last

          data = {
            "object" => "hermes.session.chat.completion",
            "status" => TERMINAL_STATUSES.fetch(last.event, "failed"),
            "session_id" => last.session_id,
            "run_id" => last.run_id,
          }
          completed = events.reverse_each.find { |event| event.event == "assistant.completed" }
          data["message"] = {"role" => "assistant", "content" => completed.content} if completed
          data["usage"] = last["usage"] if last["usage"]
          data["runtime"] = last["runtime"] if last["runtime"]
          data["error"] = last.error if last.event == "error"
          new(data)
        end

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

      ##
      # One event of a streamed session-chat turn
      # ({Resources::Sessions#stream_chat}). A single class covers the whole
      # dialect: `run.started`, `message.started`, `assistant.delta`,
      # `assistant.commentary`, `tool.started` / `tool.completed` /
      # `tool.failed` / `tool.progress`, `approval.request`,
      # `assistant.completed`, `run.completed` / `run.failed` /
      # `run.cancelled`, `error`, `run.queued` and the closing `done`. The
      # server may add others; read any field with {Entity#[]}.
      #
      # Every event carries the envelope: {#session_id}, {#run_id}, {#seq}
      # and {#ts}. Readers for fields an event does not carry return `nil`.
      #
      class SessionChatEvent < Entity
        ##
        # The `event` name that carries an approval prompt.
        #
        # @private
        APPROVAL_REQUEST_EVENT = "approval.request"

        ##
        # The event name, e.g. `"assistant.delta"` or `"run.completed"`.
        # @return [String, nil]
        #
        def event
          self["event"]
        end

        ##
        # The id of the session the turn runs on.
        # @return [String, nil]
        #
        def session_id
          self["session_id"]
        end

        ##
        # The id of the run carrying the turn (`"run_…"`): the handle for
        # {Resources::Runs#respond_approval}, {Resources::Runs#stop} and
        # {Resources::Runs#get}.
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # The event's 1-based position in the stream.
        # @return [Integer, nil]
        #
        def seq
          self["seq"]
        end

        ##
        # When the event was emitted, as epoch seconds.
        # @return [Float, nil]
        #
        def ts
          self["ts"]
        end

        ##
        # The id of the turn's assistant message (`"msg_…"`). One id spans
        # the whole turn. It is the stream's own id, **not** a transcript row
        # id. Read from the payload's `message_id`, or from `message["id"]`
        # on `message.started`.
        # @return [String, nil]
        #
        def message_id
          message = self["message"]
          self["message_id"] || (message.is_a?(::Hash) ? message["id"] : nil)
        end

        ##
        # The text delta, on `assistant.delta` (reply text) and
        # `tool.progress` (reasoning). Joined deltas can carry whitespace the
        # final text has trimmed; take the final text from {#content}.
        # @return [String, nil]
        #
        def delta
          self["delta"]
        end

        ##
        # The final reply text, on `assistant.completed`.
        # @return [String, nil]
        #
        def content
          self["content"]
        end

        ##
        # The commentary text, on `assistant.commentary`: mid-turn
        # commentary, kept out of the final {#content}.
        # @return [String, nil]
        #
        def text
          self["text"]
        end

        ##
        # Whether the commentary was already streamed as deltas, on
        # `assistant.commentary`. `nil` on other events.
        # @return [boolean, nil]
        #
        def already_streamed?
          self["already_streamed"]
        end

        ##
        # The tool's name, on `tool.*` events (e.g. `"terminal"`).
        # @return [String, nil]
        #
        def tool_name
          self["tool_name"]
        end

        ##
        # The id of the tool call, on `tool.*` events. Match a call's events by
        # it rather than by {#tool_name}, since parallel calls can finish in any
        # order. `nil` when the server has none, and before Hermes v1.0.
        # @return [String, nil]
        #
        def tool_call_id
          self["tool_call_id"]
        end

        ##
        # A short preview of the tool call, on `tool.started` (`nil` on
        # `tool.completed` / `tool.failed`).
        # @return [String, nil]
        #
        def preview
          self["preview"]
        end

        ##
        # The tool call's arguments, on `tool.started` (`nil` on
        # `tool.completed` / `tool.failed`).
        # @return [Hash, nil]
        #
        def args
          self["args"]
        end

        ##
        # Whether the turn completed, on `assistant.completed` and the
        # `run.*` terminal events. `nil` on other events.
        # @return [boolean, nil]
        #
        def completed?
          self["completed"]
        end

        ##
        # Whether the turn produced only part of its answer, on
        # `assistant.completed` and the `run.*` terminal events. `nil` on
        # other events.
        # @return [boolean, nil]
        #
        def partial?
          self["partial"]
        end

        ##
        # Whether the turn was interrupted, on `assistant.completed` and the
        # `run.*` terminal events. `nil` on other events.
        # @return [boolean, nil]
        #
        def interrupted?
          self["interrupted"]
        end

        ##
        # Why the agent loop ended, when the server reports it, on
        # `assistant.completed` and the `run.*` terminal events.
        # @return [String, nil]
        #
        def turn_exit_reason
          self["turn_exit_reason"]
        end

        ##
        # A steer that arrived too late to apply to the turn, when the server
        # reports one, on `assistant.completed` and the `run.*` terminal
        # events.
        # @return [Object, nil]
        #
        def pending_steer
          self["pending_steer"]
        end

        ##
        # The user message that started the turn, on `run.started`, wrapped
        # in a {SessionChatMessage}.
        # @return [SessionChatMessage, nil]
        #
        def user_message
          raw = self["user_message"]
          raw.is_a?(::Hash) ? SessionChatMessage.new(raw) : nil
        end

        ##
        # The turn's transcript, on the `run.*` terminal events: its assistant
        # and tool messages (no user row), in the transcript row shape but
        # without ids, so each {TranscriptMessage#id} is `nil`.
        # @return [Array<TranscriptMessage>, nil]
        #
        def messages
          raw = self["messages"]
          raw.is_a?(::Array) ? raw.map { |message| TranscriptMessage.new(message) } : nil
        end

        ##
        # The turn's token usage, on the `run.*` terminal events, wrapped in a
        # {SessionChatUsage}.
        # @return [SessionChatUsage, nil]
        #
        def usage
          raw = self["usage"]
          raw.is_a?(::Hash) ? SessionChatUsage.new(raw) : nil
        end

        ##
        # The model routing the turn resolved to, on `run.started`,
        # `assistant.completed` and the `run.*` terminal events, wrapped in a
        # {RunRuntime}.
        # @return [RunRuntime, nil]
        #
        def runtime
          raw = self["runtime"]
          raw.is_a?(::Hash) ? RunRuntime.new(raw) : nil
        end

        ##
        # The error message, on an `error` event (the turn raised). It
        # replaces `assistant.completed` and the `run.*` event. The
        # `"permission_denied"` refusal is never yielded: it raises
        # {ConflictError} instead.
        # @return [String, nil]
        #
        def error
          event == "error" ? self["message"] : nil
        end

        ##
        # The approval prompt, on `approval.request`, normalized into a
        # {RunPrompt} the same way as {ChatApprovalRequest#prompt}:
        # `prompt_id` is taken from the frame's `request_id`, and `kind`
        # defaults to `"approval"`. Pass it to
        # {Resources::Runs#respond_approval} with {#run_id}. `nil` on every
        # other event.
        # @return [RunPrompt, nil]
        #
        def prompt
          return nil unless event == APPROVAL_REQUEST_EVENT

          data = to_h.dup
          data["prompt_id"] = data.delete("request_id") if data.key?("request_id")
          data["kind"] ||= "approval"
          RunPrompt.new(data)
        end
      end
    end
  end
end
