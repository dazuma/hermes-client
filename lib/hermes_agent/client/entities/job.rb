# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # The repeat policy of a {Job} ({Job#repeat}): how many times the job runs
      # before it completes, and how many runs it has completed so far.
      #
      class JobRepeat < Entity
        ##
        # The maximum number of runs, or `nil` for an unbounded (uncapped)
        # recurring job. One-shot jobs get `1`. Once a capped job reaches this
        # many runs it moves to the `"completed"` {Job#state}.
        # @return [Integer, nil]
        #
        def times
          self["times"]
        end

        ##
        # The number of runs completed so far (incremented per executed run).
        # @return [Integer, nil]
        #
        def completed
          self["completed"]
        end
      end

      ##
      # The schedule of a {Job} ({Job#schedule}): a tagged union discriminated by
      # {#kind}. The create/update `schedule` string is parsed server-side into
      # one of three kinds, each carrying its own payload:
      #
      # - `"once"` — a one-shot run at {#run_at} (an ISO-8601 string).
      # - `"interval"` — a recurring run every {#minutes} minutes.
      # - `"cron"` — a recurring run on the cron expression {#expr}.
      #
      # Use the {#once?} / {#interval?} / {#cron?} predicates to discriminate.
      # The payload readers ({#run_at} / {#minutes} / {#expr}) return `nil` when
      # the schedule is not of their kind. {#display} is a human-readable form of
      # the schedule for any kind. Field readers are best-effort; {#to_h} remains
      # the source of truth.
      #
      class JobSchedule < Entity
        ##
        # The schedule kind: `"once"`, `"interval"`, or `"cron"`.
        # @return [String, nil]
        #
        def kind
          self["kind"]
        end

        ##
        # Whether this is a one-shot (`"once"`) schedule.
        # @return [boolean]
        #
        def once?
          kind == "once"
        end

        ##
        # Whether this is a recurring interval (`"interval"`) schedule.
        # @return [boolean]
        #
        def interval?
          kind == "interval"
        end

        ##
        # Whether this is a recurring cron (`"cron"`) schedule.
        # @return [boolean]
        #
        def cron?
          kind == "cron"
        end

        ##
        # A human-readable rendering of the schedule (e.g. `"every 120m"`,
        # `"once in 2h"`, `"once at 2027-02-03 14:00"`, or `"every monday
        # 9am"`). It is not necessarily the input string: `"every 2h"` displays
        # as `"every 120m"`.
        # @return [String, nil]
        #
        def display
          self["display"]
        end

        ##
        # The scheduled run time of a `"once"` schedule, as an ISO-8601 string.
        # Returns `nil` when the schedule is not of kind `"once"`.
        # @return [String, nil]
        #
        def run_at
          self["run_at"]
        end

        ##
        # The interval in minutes of an `"interval"` schedule. Returns `nil` when
        # the schedule is not of kind `"interval"`.
        # @return [Integer, nil]
        #
        def minutes
          self["minutes"]
        end

        ##
        # The cron expression of a `"cron"` schedule. Returns `nil` when the
        # schedule is not of kind `"cron"`.
        # @return [String, nil]
        #
        def expr
          self["expr"]
        end
      end

      ##
      # The originating channel of a {Job} ({Job#origin}). The server stamps it
      # on API-created jobs (`platform: "api_server"`, `chat_id: "api"`) along
      # with whatever request-provenance details it saw; those optional fields
      # are `nil` when absent. Used for `deliver: "origin"`.
      #
      # Field readers are best-effort; {#to_h} remains the source of truth.
      #
      class JobOrigin < Entity
        ##
        # The originating platform, e.g. `"api_server"` for an API-created job.
        # @return [String, nil]
        #
        def platform
          self["platform"]
        end

        ##
        # The originating chat id, e.g. `"api"` for an API-created job.
        # @return [String, nil]
        #
        def chat_id
          self["chat_id"]
        end

        ##
        # The source IP of the creating request.
        # @return [String, nil]
        #
        def source_ip
          self["source_ip"]
        end

        ##
        # The peer IP of the creating connection.
        # @return [String, nil]
        #
        def peer_ip
          self["peer_ip"]
        end

        ##
        # The `X-Forwarded-For` value of the creating request, when present.
        # @return [String, nil]
        #
        def forwarded_for
          self["forwarded_for"]
        end

        ##
        # The `X-Real-IP` value of the creating request, when present.
        # @return [String, nil]
        #
        def real_ip
          self["real_ip"]
        end

        ##
        # The `User-Agent` of the creating request.
        # @return [String, nil]
        #
        def user_agent
          self["user_agent"]
        end

        ##
        # The authenticated peer principal of the creating request, when known.
        # @return [String, nil]
        #
        def peer_principal
          self["peer_principal"]
        end
      end

      ##
      # The most recent failure of a {Job} ({Job#last_failure}). It is
      # **sticky**: a later successful run does not clear it, so it records the
      # last failure ever seen, not the outcome of the last run (use
      # {Job#last_status} for that).
      #
      # Field readers are best-effort; {#to_h} remains the source of truth.
      #
      class JobFailure < Entity
        ##
        # When the failure happened, as an ISO-8601 string with offset.
        # @return [String, nil]
        #
        def at
          self["at"]
        end

        ##
        # The failure detail (the same text as {Job#last_error} at the time).
        # @return [String, nil]
        #
        def detail
          self["detail"]
        end
      end

      ##
      # An execution row of a {Job} ({Job#latest_execution} /
      # {Job#live_execution}): one claimed or running (or finished) fire of the
      # job. Present only on entries returned by the jobs list.
      #
      # The shape is **source-derived** (the server's cron execution store) and
      # was not observed live, so readers are especially best-effort; {#to_h}
      # remains the source of truth. The row may also carry columns added by
      # later server migrations (e.g. `delivery_outcome`, `scheduled_instant`,
      # `progress_at`), which have no readers; reach them through {#to_h} /
      # {#[]}.
      #
      class JobExecution < Entity
        ##
        # The execution id.
        # @return [String, nil]
        #
        def id
          self["id"]
        end

        ##
        # The id of the job this execution belongs to.
        # @return [String, nil]
        #
        def job_id
          self["job_id"]
        end

        ##
        # The dispatch backend that ran the execution, e.g. `"direct"`,
        # `"builtin"`, or the name of a scheduler provider.
        # @return [String, nil]
        #
        def source
          self["source"]
        end

        ##
        # The execution status: `"claimed"`, `"running"`, `"completed"`,
        # `"failed"`, `"unknown"`, `"cancelled"`, or `"missed"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # When the execution was claimed, as an ISO-8601 string.
        # @return [String, nil]
        #
        def claimed_at
          self["claimed_at"]
        end

        ##
        # When the execution started, as an ISO-8601 string; `nil` if not yet.
        # @return [String, nil]
        #
        def started_at
          self["started_at"]
        end

        ##
        # When the execution finished, as an ISO-8601 string; `nil` if not yet.
        # @return [String, nil]
        #
        def finished_at
          self["finished_at"]
        end

        ##
        # The error detail of a failed execution, or `nil`.
        # @return [String, nil]
        #
        def error
          self["error"]
        end

        ##
        # The id of the process running the execution.
        # @return [String, nil]
        #
        def process_id
          self["process_id"]
        end

        ##
        # The OS pid of the process running the execution.
        # @return [Integer, nil]
        #
        def pid
          self["pid"]
        end

        ##
        # When the running process started.
        # @return [Integer, nil]
        #
        def process_started_at
          self["process_started_at"]
        end

        ##
        # Whether a handoff of the execution is pending. The server stores this
        # as a SQLite `0`/`1` integer; this reader maps `1`/`true` to `true` and
        # `0`/`false` to `false`, and returns `nil` when the field is absent.
        # @return [boolean, nil]
        #
        def handoff_pending?
          case self["handoff_pending"]
          when nil then nil
          when 0, false then false
          else true
          end
        end

        ##
        # When the pending handoff started, in epoch seconds; `nil` when none.
        # @return [Float, nil]
        #
        def handoff_started_at
          self["handoff_started_at"]
        end
      end

      ##
      # A scheduled background job from the Jobs API (`/api/jobs`): a cron-like
      # recurring task, a one-shot deferred task, or a watchdog script. The same
      # object is returned by create, get, list, update, pause, resume, and
      # trigger.
      #
      # Note the timestamp fields ({#created_at} / {#next_run_at} /
      # {#last_run_at} / {#paused_at}) are **ISO-8601 strings with an offset**,
      # not the epoch floats the runs and responses APIs use; they are exposed
      # verbatim with no Time parsing. The override slots ({#model} /
      # {#provider} / {#base_url} / {#workdir} / {#context_from}) and the script
      # slots ({#script} / {#no_agent?}) are **read-only** here — the HTTP API
      # ignores them on create/update, so they are surfaced as readers but are
      # not create/update parameters.
      #
      # Some further keys appear in the payload only when set (e.g.
      # `grace_minutes`, `catch_up`, `wrap_response`, `reasoning_effort`,
      # `failure_deliver`, `interpreter`, `attach_to_session`, and the transient
      # `manual_run_at` / `manual_run_prompt` / `fire_claim` / `run_claim`).
      # They are known only from the server source and have no readers; reach
      # them through {#to_h} / {#[]}.
      #
      # Field readers are best-effort; {#to_h} remains the source of truth.
      #
      class Job < Entity
        ##
        # The job id: 12 lowercase hex characters (no `run_`-style prefix).
        # @return [String, nil]
        #
        def id
          self["id"]
        end

        ##
        # The human-friendly job name (required on create).
        # @return [String, nil]
        #
        def name
          self["name"]
        end

        ##
        # The task instruction given to the agent each run. `nil` for a
        # `no_agent` script job, which needs none.
        # @return [String, nil]
        #
        def prompt
          self["prompt"]
        end

        ##
        # The attached skill names. The singular {#skill} is a separate scalar
        # slot.
        # @return [Array<String>, nil]
        #
        def skills
          self["skills"]
        end

        ##
        # The single attached skill (a scalar slot separate from {#skills});
        # `nil` when unused.
        # @return [String, nil]
        #
        def skill
          self["skill"]
        end

        ##
        # The per-job model override. **Read-only via this API** (ignored on
        # create/update); `nil` means the profile's configured model is used.
        # @return [String, nil]
        #
        def model
          self["model"]
        end

        ##
        # The per-job provider override. **Read-only via this API**; `nil` =
        # the profile's configured provider.
        # @return [String, nil]
        #
        def provider
          self["provider"]
        end

        ##
        # The per-job base URL override. **Read-only via this API**; `nil` =
        # the profile's configured base URL.
        # @return [String, nil]
        #
        def base_url
          self["base_url"]
        end

        ##
        # The path of a script (under `~/.hermes/scripts/`) run each execution;
        # by default its stdout is injected into the agent prompt.
        # @return [String, nil]
        #
        def script
          self["script"]
        end

        ##
        # Whether the LLM is skipped entirely: the {#script} runs and its stdout
        # is delivered verbatim (the watchdog pattern). Defaults to `false` (the
        # agent runs) when the field is absent.
        # @return [boolean]
        #
        def no_agent?
          !!self["no_agent"]
        end

        ##
        # The path of a monitor (watchdog) script. Always `nil` via this API.
        # @return [String, nil]
        #
        def monitor_script
          self["monitor_script"]
        end

        ##
        # The URL of a monitor (watchdog) check. Always `nil` via this API.
        # @return [String, nil]
        #
        def monitor_url
          self["monitor_url"]
        end

        ##
        # The monitor's state, passed through raw. Always `nil` via this API and
        # its populated shape was never observed, so it is not wrapped — use
        # {#to_h} / {#[]} if a shape appears.
        # @return [Object, nil]
        #
        def monitor_state
          self["monitor_state"]
        end

        ##
        # The source to pull run context from. **Read-only via this API**.
        # @return [String, nil]
        #
        def context_from
          self["context_from"]
        end

        ##
        # The schedule, wrapped in a {JobSchedule}. Returns `nil` when absent.
        # @return [JobSchedule, nil]
        #
        def schedule
          raw = self["schedule"]
          raw.is_a?(::Hash) ? JobSchedule.new(raw) : nil
        end

        ##
        # A human-readable rendering of the schedule (mirrors
        # {JobSchedule#display}).
        # @return [String, nil]
        #
        def schedule_display
          self["schedule_display"]
        end

        ##
        # The repeat policy, wrapped in a {JobRepeat}. Returns `nil` when absent.
        # @return [JobRepeat, nil]
        #
        def repeat
          raw = self["repeat"]
          raw.is_a?(::Hash) ? JobRepeat.new(raw) : nil
        end

        ##
        # Whether the job is enabled (`false` while paused or once completed).
        # @return [boolean, nil]
        #
        def enabled?
          self["enabled"]
        end

        ##
        # The lifecycle state:
        #
        # - `"scheduled"` — active, waiting for {#next_run_at}.
        # - `"paused"` — paused (see {#paused_at}); resuming returns it to
        #   `"scheduled"`.
        # - `"completed"` — exhausted: a one-shot job after its run, or a capped
        #   job after its final run. The job is kept with `enabled: false` and
        #   `next_run_at: nil` until a server retention sweep prunes it.
        # - `"error"` — the next run time could not be computed.
        # @return [String, nil]
        #
        def state
          self["state"]
        end

        ##
        # When the job was paused, as an ISO-8601 string; `nil` when not paused.
        # @return [String, nil]
        #
        def paused_at
          self["paused_at"]
        end

        ##
        # The optional reason the job was paused; `nil` for a manual pause.
        # @return [String, nil]
        #
        def paused_reason
          self["paused_reason"]
        end

        ##
        # When the job was created, as an ISO-8601 string with offset.
        # @return [String, nil]
        #
        def created_at
          self["created_at"]
        end

        ##
        # When the job is next scheduled to run, as an ISO-8601 string with
        # offset; `nil` once the job is completed.
        # @return [String, nil]
        #
        def next_run_at
          self["next_run_at"]
        end

        ##
        # When the job last ran, as an ISO-8601 string with offset; `nil` until
        # the first execution.
        # @return [String, nil]
        #
        def last_run_at
          self["last_run_at"]
        end

        ##
        # The outcome of the most recent run: `"ok"` on success or `"error"`
        # when the run failed; `nil` before the first run. The server source
        # also sets `"delivery_failed"`, `"cancelled"`, and `"blocked_config"`.
        # @return [String, nil]
        #
        def last_status
          self["last_status"]
        end

        ##
        # Whether the most recent run had nothing to show: the agent replied
        # `[SILENT]`, a monitor saw no change, or a script printed nothing.
        # `nil`, which does not mean `false`, until the job has run on Hermes
        # v1.0 or later.
        # @return [boolean, nil]
        #
        def last_run_silent?
          self["last_run_silent"]
        end

        ##
        # The error detail from the last execution when {#last_status} is
        # `"error"`, or `nil` on success. The message is prefixed with the
        # failing exception class, e.g. `"RuntimeError: Gemini HTTP 400 …"`.
        # @return [String, nil]
        #
        def last_error
          self["last_error"]
        end

        ##
        # The error detail from the last delivery attempt, or `nil` on success.
        # @return [String, nil]
        #
        def last_delivery_error
          self["last_delivery_error"]
        end

        ##
        # The delivery targets (e.g. `["slack:C0123456"]`) whose delivery on the
        # last run was not confirmed, or `nil` when none.
        # @return [Array<String>, nil]
        #
        def last_delivery_unverified
          self["last_delivery_unverified"]
        end

        ##
        # The most recent failure, wrapped in a {JobFailure}; `nil` if the job
        # has never failed. **Sticky:** a later successful run does not clear
        # it.
        # @return [JobFailure, nil]
        #
        def last_failure
          raw = self["last_failure"]
          raw.is_a?(::Hash) ? JobFailure.new(raw) : nil
        end

        ##
        # The number of consecutive failed runs (`0` after a success).
        # @return [Integer, nil]
        #
        def failure_streak
          self["failure_streak"]
        end

        ##
        # The delivery target, e.g. `"local"`, `"origin"`, `"telegram"`, or
        # `"platform:chat_id"`. Defaults to `"local"`.
        # @return [String, nil]
        #
        def deliver
          self["deliver"]
        end

        ##
        # The originating channel (used by `deliver: "origin"`), wrapped in a
        # {JobOrigin}. Populated on API-created jobs; `nil` when absent.
        # @return [JobOrigin, nil]
        #
        def origin
          raw = self["origin"]
          raw.is_a?(::Hash) ? JobOrigin.new(raw) : nil
        end

        ##
        # The toolset allowlist, passed through raw; `nil` = the default set.
        # Expected to be a plain array of names if populated (never observed), so
        # it is not wrapped.
        # @return [Object, nil]
        #
        def enabled_toolsets
          self["enabled_toolsets"]
        end

        ##
        # The absolute working directory for the run. **Read-only via this API**;
        # `nil` = no project context.
        # @return [String, nil]
        #
        def workdir
          self["workdir"]
        end

        ##
        # The IANA timezone (e.g. `"America/New_York"`) in which cron schedules
        # compute {#next_run_at}, and in which Hermes v1.0 reads a `schedule`
        # timestamp without an offset. The field is present only when set; `nil`
        # otherwise.
        # @return [String, nil]
        #
        def timezone
          self["timezone"]
        end

        ##
        # The job's most recent execution row, wrapped in a {JobExecution}.
        # It may be finished (completed, failed, …). Present only on entries
        # returned by the jobs list; `nil` if the job has never run, or on any
        # other call.
        # @return [JobExecution, nil]
        #
        def latest_execution
          raw = self["latest_execution"]
          raw.is_a?(::Hash) ? JobExecution.new(raw) : nil
        end

        ##
        # The job's in-flight execution row, wrapped in a {JobExecution}.
        # Present only on entries returned by the jobs list; `nil` when nothing
        # is running or on any other call.
        # @return [JobExecution, nil]
        #
        def live_execution
          raw = self["live_execution"]
          raw.is_a?(::Hash) ? JobExecution.new(raw) : nil
        end
      end
    end
  end
end
