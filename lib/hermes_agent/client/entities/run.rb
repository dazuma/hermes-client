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
      # {RunEvent#runtime}), also reported by session chat
      # ({SessionChatCompletion#runtime}). Named `RunRuntime` because
      # {Runtime} is the unrelated execution-model entity of {Capabilities}.
      # Each field is an empty string (`""`) when the server did not set it.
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
      # {#runtime}, {#pending_controls} (prompts awaiting an answer), and,
      # while a tool is active, {#progress_at} and {#tool}. {#output} and
      # {#usage} are always present on a poll (empty while the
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
        # The prompts the run has parked on the caller and is waiting for
        # answers to, each wrapped in a {RunPrompt}. Answer one with
        # {Resources::Runs#respond_approval} or
        # {Resources::Runs#respond_clarify}. A poll always carries the list
        # (`[]` when nothing is pending); `nil` when the field is absent (the
        # create response and the stop acknowledgement of a live run).
        #
        # A pending approval sets {#status} to `"waiting_for_approval"`, but a
        # pending clarify leaves it `"running"`: check this list, not the
        # status, to find a clarify.
        # @return [Array<RunPrompt>, nil]
        #
        def pending_controls
          raw = self["pending_controls"]
          raw.is_a?(::Array) ? raw.map { |entry| RunPrompt.new(entry) } : nil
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
      #   answer ({#prompt}), and the answer was applied ({#prompt_id},
      #   {#execution_generation}).
      # - `clarify.request`, `clarify.settled`: the agent asks the caller a
      #   question ({#prompt}), and the answer was applied ({#prompt_id},
      #   {#execution_generation}).
      # - `run.steered`: a steer was accepted ({#accepted?}). `run.queued`:
      #   the run is queued ({#message}). Neither is terminal.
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
        # The `event` types that carry a {RunPrompt}.
        #
        # @private
        PROMPT_EVENTS = ["approval.request", "clarify.request"].freeze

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
        # The prompt the run has parked on the caller, on an
        # `approval.request` or `clarify.request` event, wrapped in a
        # {RunPrompt} built from this event's own fields. Pass it to
        # {Resources::Runs#respond_approval} or
        # {Resources::Runs#respond_clarify}. `nil` on every other event.
        # @return [RunPrompt, nil]
        #
        def prompt
          PROMPT_EVENTS.include?(event) ? RunPrompt.new(to_h) : nil
        end

        ##
        # The prompt id, on an `approval.settled` or `clarify.settled` event
        # (the answered prompt), and on the request events.
        # @return [String, nil]
        #
        def prompt_id
          self["prompt_id"]
        end

        ##
        # The run's execution generation, on an `approval.settled` or
        # `clarify.settled` event, and on the request events.
        # @return [Integer, nil]
        #
        def execution_generation
          self["execution_generation"]
        end

        ##
        # Whether the steer was accepted, on a `run.steered` event. The server
        # only ever sends `true`; `false` on any other event.
        # @return [boolean]
        #
        def accepted?
          !!self["accepted"]
        end
      end

      ##
      # A **prompt**: an approval or a clarify question that a live run has
      # parked on the caller, waiting for an answer. One class for both kinds:
      # {#kind} says which, and readers for the other kind return `nil`.
      #
      # Get one from {Run#pending_controls} (a poll) or {RunEvent#prompt} (an
      # `approval.request` / `clarify.request` event), and answer it with
      # {Resources::Runs#respond_approval} or
      # {Resources::Runs#respond_clarify}. A caller that persisted only the
      # ids can rebuild one:
      #
      #     prompt = HermesAgent::Client::Entities::RunPrompt.new(
      #       {"prompt_id" => prompt_id, "execution_generation" => generation}
      #     )
      #
      # Such a prompt has no {#kind}, so the respond methods skip their check
      # that the prompt's kind matches the method.
      #
      # A pending approval moves the run to `waiting_for_approval`; a pending
      # clarify leaves it `running`, so only {Run#pending_controls} (or the
      # event stream) shows it.
      #
      class RunPrompt < Entity
        ##
        # The prompt kind: `"approval"` or `"clarify"`.
        # @return [String, nil]
        #
        def kind
          self["kind"]
        end

        ##
        # Whether this is an approval prompt (a gated command).
        # @return [boolean]
        #
        def approval?
          kind == "approval"
        end

        ##
        # Whether this is a clarify prompt (a question for the caller).
        # @return [boolean]
        #
        def clarify?
          kind == "clarify"
        end

        ##
        # The prompt id, sent back as `request_id` when answering.
        # @return [String, nil]
        #
        def prompt_id
          self["prompt_id"]
        end

        ##
        # The run's execution generation when the prompt was raised, sent back
        # when answering. An answer for an older generation is refused.
        # @return [Integer, nil]
        #
        def execution_generation
          self["execution_generation"]
        end

        ##
        # How long the server waits for an answer, in seconds. An unanswered
        # approval fails closed (it is treated as denied). Optional.
        # @return [Numeric, nil]
        #
        def timeout_s
          self["timeout_s"]
        end

        ##
        # When the prompt was raised, in epoch seconds. `nil` on a prompt with
        # no deadline, and before Hermes v1.0.
        # @return [Float, nil]
        #
        def created_at
          self["created_at"]
        end

        ##
        # When the prompt expires unanswered, in epoch seconds by the server's
        # clock. `nil` on a prompt with no deadline, and before Hermes v1.0.
        # @return [Float, nil]
        #
        def deadline_at
          self["deadline_at"]
        end

        ##
        # How many seconds were left to answer when the server built the
        # response. Prompts from a poll ({Run#pending_controls}) carry it. A
        # streamed prompt normally doesn't, so use {#deadline_at} there. `nil`
        # on a prompt with no deadline, and before Hermes v1.0.
        # @return [Float, nil]
        #
        def remaining_s
          self["remaining_s"]
        end

        ##
        # The valid answers. For an approval, the choices to pass to
        # {Resources::Runs#respond_approval}, e.g.
        # `["once", "deny", "session", "always"]` (narrowed to
        # `["once", "deny"]` when {#edit} is present). For a clarify, the
        # suggested answers.
        # @return [Array<String>, nil]
        #
        def choices
          self["choices"]
        end

        ##
        # The command awaiting approval, on an approval prompt.
        # @return [String, nil]
        #
        def command
          self["command"]
        end

        ##
        # A human-readable description of the gated command, on an approval
        # prompt, e.g. `"delete in root path"`.
        # @return [String, nil]
        #
        def description
          self["description"]
        end

        ##
        # The edit proposal on an approval prompt, passed through raw.
        # Optional; when present, {#choices} narrows to `["once", "deny"]`.
        # @return [Object, nil]
        #
        def edit
          self["edit"]
        end

        ##
        # The question, on a clarify prompt.
        # @return [String, nil]
        #
        def question
          self["question"]
        end

        ##
        # Whether the clarify question allows several answers. `nil` on an
        # approval prompt.
        # @return [boolean, nil]
        #
        def multi_select?
          self["multi_select"]
        end
      end

      ##
      # The acknowledgement of an answered prompt
      # ({Resources::Runs#respond_approval}, {Resources::Runs#respond_clarify}):
      # `{run_id, status, prompt_id}`. The run then resumes; the event stream
      # shows an `approval.settled` / `clarify.settled` event, and for an
      # approval a `tool.completed` (a denied command still lets the run end
      # `completed`).
      #
      class RunPromptResponse < Entity
        ##
        # The id of the run whose prompt was answered (`"run_…"`).
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # The outcome: `"resolved"` or `"already_resolved"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The id of the answered prompt.
        # @return [String, nil]
        #
        def prompt_id
          self["prompt_id"]
        end

        ##
        # Whether this answer resolved the prompt.
        # @return [boolean]
        #
        def resolved?
          status == "resolved"
        end

        ##
        # Whether the prompt was settled by something else (it timed out, or
        # another answer won) between the server's pending check and this
        # answer. Not an error, but this answer may not have taken effect.
        # @return [boolean]
        #
        def already_resolved?
          status == "already_resolved"
        end
      end

      ##
      # The receipt of settling a run whose status is `"unknown"`
      # ({Resources::Runs#resolve_unknown}): the run's durable admission
      # record after the resolution. Other receipt fields remain reachable via
      # {#to_h}.
      #
      class RunUnknownResolution < Entity
        ##
        # The id of the resolved run (`"run_…"`).
        # @return [String, nil]
        #
        def run_id
          self["run_id"]
        end

        ##
        # The id of the resolved admission.
        # @return [String, nil]
        #
        def admission_id
          self["admission_id"]
        end

        ##
        # The **admission** status, not a run status: `"queued"`,
        # `"started"`, `"unknown"`, or `"terminal"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The admission's outcome: `"interrupted"`, or `"completed"` /
        # `"failed"` when the server had captured the turn's result.
        # @return [String, nil]
        #
        def outcome
          self["outcome"]
        end

        ##
        # The admission's execution generation.
        # @return [Integer, nil]
        #
        def execution_generation
          self["execution_generation"]
        end

        ##
        # The admission record's sequence number.
        # @return [Integer, nil]
        #
        def sequence
          self["sequence"]
        end

        ##
        # The authority epoch the admission was recorded under.
        # @return [Integer, nil]
        #
        def authority_epoch
          self["authority_epoch"]
        end
      end
    end
  end
end
