# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # The token usage reported for a {Run} ({Run#usage}). Like the Responses
      # API (and unlike chat completions), runs report
      # `input_tokens`/`output_tokens` rather than
      # `prompt_tokens`/`completion_tokens`.
      #
      class RunUsage < Entity
        ##
        # The number of tokens in the input.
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
      # The model routing a run resolved to ({Run#runtime},
      # {RunEvent#runtime}). Named `RunRuntime` because {Runtime} is the
      # unrelated execution-model entity of {Capabilities}. Each field is an
      # empty string (`""`) when the server did not set it.
      #
      class RunRuntime < Entity
        ##
        # The provider the run used, e.g. `"anthropic"`; `""` when unset.
        # @return [String, nil]
        #
        def provider
          self["provider"]
        end

        ##
        # The model the run used; `""` when unset.
        # @return [String, nil]
        #
        def model
          self["model"]
        end

        ##
        # How the route was chosen, e.g. `"global"`; `""` when unset.
        # @return [String, nil]
        #
        def route_source
          self["route_source"]
        end
      end

      ##
      # A run from the Runs API (`POST /v1/runs`, `GET /v1/runs/{id}`,
      # `POST /v1/runs/{id}/stop`). A run is server-side asynchronous: `create`
      # returns immediately with a minimal run (`run_id`, `status`, and
      # {#replayed?}), and progress is tracked by polling
      # ({Resources::Runs#get}) or subscribing to the event stream
      # ({Resources::Runs#stream_events}).
      #
      # The poll is a projection of the run's durable admission: besides
      # {#status} it carries {#admission_id}, {#execution_generation},
      # {#runtime}, and, while a tool is active, {#progress_at} and {#tool}.
      # {#output} and {#usage} are always present on a poll (empty while the
      # run is in progress), but their contents depend on the outcome: use
      # {#status}, not {#output}, to tell how a run ended. The sparse shapes
      # (the create response, and the stop acknowledgement for a live run)
      # lack most fields, so their readers return `nil`. Field readers are
      # best-effort; {#to_h} remains the source of truth.
      #
      # {#session_key} comes from the `X-Hermes-Session-Key` response header
      # of {Resources::Runs#create}, not the body, so it is kept apart from the
      # payload ({#to_h} and {#[]} reflect only the body) but takes part in
      # equality and {#hash}. {#session_id}, unlike on chat and Responses
      # entities, is a body field.
      #
      class Run < Entity
        ##
        # Wrap a parsed JSON payload, plus the session key echoed in the
        # response header.
        #
        # @param data [Hash] The parsed response body, with string keys.
        # @param session_key [String, nil] The `X-Hermes-Session-Key` header
        #     value, or `nil` if the response did not carry one.
        #
        # @private
        def initialize(data, session_key: nil)
          @session_key = session_key
          super(data)
        end

        ##
        # The session key from the `X-Hermes-Session-Key` response header of
        # {Resources::Runs#create}, present when a `session_key:` was sent.
        # Always `nil` on a run from {Resources::Runs#get} or
        # {Resources::Runs#stop}, which carry no such header.
        # @return [String, nil]
        #
        attr_reader :session_key

        ##
        # Whether this run equals another: same class, equal body payload, and
        # equal {#session_key}.
        #
        # @param other [Object] The object to compare against.
        # @return [boolean]
        #
        def ==(other)
          super && other.session_key == @session_key
        end

        ##
        # A hash code consistent with {#==} and `#eql?`, incorporating the
        # session key.
        #
        # @return [Integer]
        #
        def hash
          [super, @session_key].hash
        end

        ##
        # The run id, e.g. `"run_…"` (`run_` plus 32 hex characters). Pass it to
        # {Resources::Runs#get} to poll, or to the streaming/stop/approval calls.
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end
        alias id run_id

        ##
        # The object type, `"hermes.run"`. Absent on the create response and on
        # the stop acknowledgement of a live run.
        # @return [String, nil]
        #
        def object
          self["object"]
        end

        ##
        # The run status.
        #
        # - Non-terminal: `"queued"` (the stored initial state), `"started"`
        #   (seen only on the create response), `"running"`,
        #   `"waiting_for_approval"` (a gated tool awaits an answer),
        #   `"stopping"` (after a stop), and `"unknown"` (the run's admission
        #   was lost in a gateway restart).
        # - Terminal: `"completed"`, `"cancelled"` (after a stop), `"failed"`,
        #   and `"interrupted"` (gateway shutdown).
        #
        # A turn that ends partial or incomplete, such as one that exhausted
        # its iteration budget, is `"failed"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # Whether the create call was an idempotent replay of an earlier one
        # with the same `Idempotency-Key`: `true` on a replay (the run is the
        # original, with its current status), `false` on a fresh create. A
        # body field present only on the create response, so `nil` on a poll
        # or stop.
        # @return [boolean, nil]
        #
        def replayed?
          self["replayed"]
        end

        ##
        # When the run was created, as a Unix timestamp (seconds, fractional).
        # @return [Float, nil]
        #
        def created_at
          self["created_at"]
        end

        ##
        # The session the run belongs to (a body field). Defaults to the
        # {#run_id} when no session was selected on create.
        # @return [String, nil]
        #
        def session_id
          self["session_id"]
        end

        ##
        # The model name the server reports for the run, e.g. `"hermes-test"`.
        # @return [String, nil]
        #
        def model
          self["model"]
        end

        ##
        # The model routing the run resolved to, wrapped in a {RunRuntime}.
        # Returns `nil` when the field is absent (it sometimes is).
        # @return [RunRuntime, nil]
        #
        def runtime
          raw = self["runtime"]
          raw.is_a?(::Hash) ? RunRuntime.new(raw) : nil
        end

        ##
        # The id of the run's durable admission. Also present on the stop
        # acknowledgement of a live run.
        # @return [String, nil]
        #
        def admission_id
          self["admission_id"]
        end

        ##
        # The run's execution generation, which increases when the run is
        # re-admitted.
        # @return [Integer, nil]
        #
        def execution_generation
          self["execution_generation"]
        end

        ##
        # When the active tool last reported progress, as a Unix timestamp
        # (seconds, fractional). Present only while a tool is active.
        # @return [Float, nil]
        #
        def progress_at
          self["progress_at"]
        end

        ##
        # The name of the active tool, e.g. `"terminal"`. Present only while a
        # tool is active.
        # @return [String, nil]
        #
        def tool
          self["tool"]
        end

        ##
        # The run's output text. Always present on a poll, but what it holds
        # depends on the outcome:
        #
        # - `"completed"`: the final assistant text.
        # - In progress or `"cancelled"`: `""`.
        # - `"failed"`: a user-facing failure message, not model output.
        #
        # Use {#status}, not this, to tell the outcome. `nil` on the create
        # response and the stop acknowledgement of a live run.
        # @return [String, nil]
        #
        def output
          self["output"]
        end

        ##
        # The token usage, wrapped in a {RunUsage}. Always present on a poll:
        # while the run is in progress the server sends `{}`, so every
        # {RunUsage} reader returns `nil`; a cancelled run reports the tokens
        # spent so far; a failed run reports zeros. Returns `nil` when the field
        # is absent (the create response and the stop acknowledgement of a live
        # run).
        # @return [RunUsage, nil]
        #
        def usage
          raw = self["usage"]
          raw.is_a?(::Hash) ? RunUsage.new(raw) : nil
        end
      end

      ##
      # One event in a streamed run ({Resources::Runs#stream_events}).
      #
      # The run events stream uses no SSE `event:` line and no `[DONE]`
      # sentinel, so each event carries its type in an `"event"` payload field
      # (read via {#event}) alongside {#run_id} and a {#timestamp}. Each frame
      # also has an SSE `id:` line equal to its {#seq}, the event's position
      # in the run, which is what {Resources::Runs#stream_events} takes as
      # `after:` to resume. The stream opens with a `: open` comment and has no
      # head frame, so it begins at the first content event. Which other readers
      # are meaningful depends on {#event}; the rest return `nil`.
      #
      # Observed types:
      #
      # - `tool.started`, `tool.completed`: tool progress ({#tool},
      #   {#tool_call_id}, {#preview}, {#duration}, {#error?}).
      # - `message.delta`: incremental assistant text ({#delta}).
      # - `message.interim`: mid-turn assistant commentary beside tool calls
      #   ({#text}, {#already_streamed?}). The final answer still arrives on
      #   `run.completed`.
      # - `approval.request`, `approval.settled`: a gated command awaits an
      #   answer, and the answer was applied.
      # - `clarify.request`, `clarify.settled`: the agent asks the caller a
      #   question, and the answer was applied.
      # - `run.steered`: a steer was accepted. `run.queued`: the run is queued
      #   ({#message}). Neither is terminal.
      # - `replay.truncated`: sent first on a resumed stream whose resume point
      #   is older than the retained backlog ({#oldest_retained_seq},
      #   {#requested_seq}). It has no {#seq}.
      # - Terminal: `run.completed`, `run.cancelled`, `run.failed`, and
      #   `run.interrupted` (see {.terminal}). `run.completed`,
      #   `run.cancelled`, and `run.failed` carry {#completed?}, {#partial?},
      #   and {#interrupted?}, and may carry {#turn_exit_reason}, {#runtime},
      #   {#pending_steer}, {#output}, and {#usage}. `run.failed` carries an
      #   {#error} string; `run.interrupted` (gateway shutdown) carries only
      #   that.
      #
      class RunEvent < Entity
        ##
        # The `event` types that end a run.
        #
        # @private
        TERMINAL_EVENTS = ["run.completed", "run.cancelled", "run.failed", "run.interrupted"].freeze

        ##
        # The terminal lifecycle event of a streamed run: the last event whose
        # {#event} type is `run.completed`, `run.cancelled`, `run.failed`, or
        # `run.interrupted`. Other `run.*` events (`run.steered`, `run.queued`)
        # are not terminal. Used as the aggregated {Stream#result} of
        # {Resources::Runs#stream_events}, so it means the terminal event seen
        # *in this stream*. Returns `nil` if there is none, which happens when
        # the stream was cut short, or when it resumed after the terminal
        # event's {#seq}.
        #
        # @param events [Array<RunEvent>] The streamed events, in order.
        # @return [RunEvent, nil]
        #
        def self.terminal(events)
          events.reverse_each.find { |event| TERMINAL_EVENTS.include?(event.event) }
        end

        ##
        # The event type, e.g. `"message.delta"` or `"run.completed"`.
        # @return [String, nil]
        #
        def event
          self["event"]
        end

        ##
        # The id of the run this event belongs to (`"run_…"`).
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # When the event was emitted, as a Unix timestamp (seconds, fractional).
        # @return [Float, nil]
        #
        def timestamp
          self["timestamp"]
        end

        ##
        # The event's position in the run's event sequence, starting at `0`.
        # Pass the last one seen as `after:` to
        # {Resources::Runs#stream_events} to resume. `nil` on a
        # `replay.truncated` event, which has no position.
        # @return [Integer, nil]
        #
        def seq
          self["seq"]
        end

        ##
        # The tool name on a `tool.started` / `tool.completed` event, e.g.
        # `"terminal"`.
        # @return [String, nil]
        #
        def tool
          self["tool"]
        end

        ##
        # The id of the tool call on a `tool.started` / `tool.completed`
        # event, pairing the two.
        # @return [String, nil]
        #
        def tool_call_id
          self["tool_call_id"]
        end

        ##
        # A preview of the tool invocation on a `tool.started` event (e.g. the
        # command to be run). Always `""` on `tool.completed` on the current
        # gateway.
        # @return [String, nil]
        #
        def preview
          self["preview"]
        end

        ##
        # The tool's execution time on a `tool.completed` event, in seconds.
        # Always `0` on the current gateway.
        # @return [Numeric, nil]
        #
        def duration
          self["duration"]
        end

        ##
        # Whether the tool reported an error on a `tool.completed` event. This
        # is the tool *result* signal, not a lifecycle marker: a failed command
        # — or a denied approval — reports `true` yet the run can still complete.
        # Returns `nil` when there is no boolean flag (the field is absent, or
        # the event is a `run.failed` / `run.interrupted` whose `error` is a
        # message string — read that via {#error}).
        # @return [boolean, nil]
        #
        def error?
          value = self["error"]
          value if [true, false].include?(value)
        end

        ##
        # The failure message on a `run.failed` or `run.interrupted` event (a
        # string). `nil` on any other event, including a `tool.completed` whose
        # `error` is the boolean result flag (read that via {#error?}). The two
        # readers split the overloaded `error` payload field by type.
        # @return [String, nil]
        #
        def error
          value = self["error"]
          value if value.is_a?(::String)
        end

        ##
        # The incremental assistant text on a `message.delta` event.
        # @return [String, nil]
        #
        def delta
          self["delta"]
        end

        ##
        # The mid-turn assistant commentary on a `message.interim` event.
        # @return [String, nil]
        #
        def text
          self["text"]
        end

        ##
        # Whether the commentary on a `message.interim` event was already
        # sent as `message.delta` text. `nil` on other events.
        # @return [boolean, nil]
        #
        def already_streamed?
          self["already_streamed"]
        end

        ##
        # The message on a `run.queued` event.
        # @return [String, nil]
        #
        def message
          self["message"]
        end

        ##
        # The assembled final assistant text on a `run.completed` event. A
        # `run.failed` for a partial or budget-exhausted turn also carries it.
        # @return [String, nil]
        #
        def output
          self["output"]
        end

        ##
        # The token usage on a `run.completed` event (or a partial or
        # budget-exhausted `run.failed`), wrapped in a {RunUsage}. Returns
        # `nil` when the field is absent.
        # @return [RunUsage, nil]
        #
        def usage
          raw = self["usage"]
          raw.is_a?(::Hash) ? RunUsage.new(raw) : nil
        end

        ##
        # Whether the turn completed, on a `run.completed`,
        # `run.cancelled`, or `run.failed` event. `nil` on other events,
        # including `run.interrupted`.
        # @return [boolean, nil]
        #
        def completed?
          self["completed"]
        end

        ##
        # Whether the turn ended with a partial result, on a `run.completed`,
        # `run.cancelled`, or `run.failed` event. `nil` on other events,
        # including `run.interrupted`.
        # @return [boolean, nil]
        #
        def partial?
          self["partial"]
        end

        ##
        # Whether the turn was interrupted (e.g. by a stop), on a
        # `run.completed`, `run.cancelled`, or `run.failed` event. `nil` on
        # other events, including `run.interrupted` (which carries only
        # {#error}).
        # @return [boolean, nil]
        #
        def interrupted?
          self["interrupted"]
        end

        ##
        # Why the turn ended, on a terminal `run.*` event, e.g.
        # `"interrupted_by_user"` on `run.cancelled`.
        # @return [String, nil]
        #
        def turn_exit_reason
          self["turn_exit_reason"]
        end

        ##
        # The model routing the run used, on a terminal `run.*` event, wrapped
        # in a {RunRuntime}. Returns `nil` when the field is absent.
        # @return [RunRuntime, nil]
        #
        def runtime
          raw = self["runtime"]
          raw.is_a?(::Hash) ? RunRuntime.new(raw) : nil
        end

        ##
        # Steer text the turn did not consume, on a terminal `run.*` event, for
        # the caller to send again. `nil` when there is none.
        # @return [String, nil]
        #
        def pending_steer
          self["pending_steer"]
        end

        ##
        # The oldest {#seq} still retained, on a `replay.truncated` event.
        # Events between the resume point and this one were dropped.
        # @return [Integer, nil]
        #
        def oldest_retained_seq
          self["oldest_retained_seq"]
        end

        ##
        # The resume point the caller asked for, on a `replay.truncated` event.
        # Present only when the stream was opened with `after:`.
        # @return [Integer, nil]
        #
        def requested_seq
          self["requested_seq"]
        end

        ##
        # The command awaiting approval on an `approval.request` event.
        # @return [String, nil]
        #
        def command
          self["command"]
        end

        ##
        # A human-readable description of the gated command on an
        # `approval.request` event.
        # @return [String, nil]
        #
        def description
          self["description"]
        end

        ##
        # The valid approval choices on an `approval.request` event (e.g.
        # `["once", "deny", "session", "always"]`). Returns `nil` when the field
        # is absent.
        # @return [Array<String>, nil]
        #
        def choices
          self["choices"]
        end
      end

      ##
      # The acknowledgement returned by responding to a run's pending approval
      # ({Resources::Runs#respond_approval}): `{object:
      # "hermes.run.approval_response", run_id, choice, resolved}`. The run then
      # resumes (the gated tool executes on an approve, or is aborted on a
      # deny — though a denied run still ends `completed`); observe the
      # `approval.responded` and `tool.completed` frames on the event stream, or
      # poll {Resources::Runs#get}, for the outcome.
      #
      class RunApprovalResponse < Entity
        ##
        # The object type, `"hermes.run.approval_response"`.
        # @return [String, nil]
        #
        def object
          self["object"]
        end

        ##
        # The id of the run whose approval was answered (`"run_…"`).
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # The choice that was submitted: `"once"`, `"session"`, `"always"`, or
        # `"deny"`.
        # @return [String, nil]
        #
        def choice
          self["choice"]
        end

        ##
        # The number of pending approvals resolved by the response.
        # @return [Integer, nil]
        #
        def resolved
          self["resolved"]
        end
      end
    end
  end
end
