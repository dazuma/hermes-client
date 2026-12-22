# frozen_string_literal: true

require "hermes_agent/client/entities/job"

module HermesAgent
  class Client
    module Resources
      ##
      # The jobs resource: the Jobs API (`/api/jobs`) for scheduled background
      # work — cron-like recurring tasks, one-shot deferred tasks, and watchdog
      # scripts. On a server configured with an API key, these calls require a
      # bearer token (see {Client} / {Configuration}).
      #
      # Note this resource lives under `/api/jobs`, **not** `/v1`, and is **not**
      # advertised in `/v1/capabilities` — it may be gated, versioned
      # separately, or absent in some builds; confirm against a server that
      # exposes it.
      #
      # **Exhausted jobs are kept, not deleted.** A one-shot (`once`) job after
      # its single run, or a `repeat`-capped job after its final run, moves to
      # `state: "completed"` (with `enabled: false` and `next_run_at: nil`). It
      # drops off the default {#list} (it is disabled), but {#get} still
      # returns it until a server retention sweep prunes it, after which it is
      # a {NotFoundError}.
      #
      class Jobs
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
        # List the scheduled jobs. By default the server returns only enabled
        # jobs; pass `include_disabled: true` to include disabled ones, that is
        # paused **or completed** jobs. (The list is never paginated — the full
        # set is always returned.) List entries also carry
        # {Entities::Job#latest_execution} / {Entities::Job#live_execution},
        # which other calls do not.
        #
        # @param include_disabled [Boolean] Whether to include disabled
        #     (paused or completed) jobs. Defaults to `false` (enabled jobs
        #     only).
        # @return [Array<Entities::Job>] The jobs (empty when there are none).
        # @raise [APIError] If the server returns a non-2xx response.
        #
        def list(include_disabled: false)
          path = include_disabled ? "/api/jobs?include_disabled=true" : "/api/jobs"
          body = @transport.get(path)
          Array(body["jobs"]).map { |raw| Entities::Job.new(raw) }
        end

        ##
        # Create a scheduled job. `name` and `schedule` are required, and the job
        # must have something to run: a `prompt` or at least one skill.
        #
        # `schedule` is a string parsed server-side into a `once` / `interval` /
        # `cron` schedule:
        #
        # - an interval (`"every 30m"`), or a bare duration (`"30m"`), which is
        #   also a **recurring** interval;
        # - a one-shot relative time (`"in 2h"`) or absolute timestamp
        #   (`"2027-02-03T14:00:00"`), which runs once;
        # - a cron expression (`"0 9 * * *"`) or a natural recurring form
        #   (`"every monday 9am"`, `"weekdays at 9am"`).
        #
        # **Give an absolute timestamp an explicit offset**
        # (`"2027-06-01T09:00:00-07:00"`). Without one, its meaning depends on
        # the server: Hermes v1.0 reads it in the job's `timezone`, or in the
        # server's configured zone if the job has none, while v0.23 always uses
        # the server's zone. On either version, a server that falls back to its
        # own zone but has none configured applies today's UTC offset, so a time
        # on the other side of a daylight-saving change is an hour off.
        #
        # The override slots (`model`, `provider`,
        # `base_url`, `workdir`, `context_from`) and the script slots (`script`,
        # `no_agent`) are **not** writable via this API and so are not
        # parameters — they are silently ignored if sent. A caller who really
        # wants to send unmodeled fields can pass them through `extra`.
        #
        # @param name [String] The job name (required).
        # @param schedule [String] The schedule string (required; see above).
        # @param prompt [String, nil] The task instruction. Omitted when `nil`.
        # @param repeat [Integer, nil] The maximum number of runs (`nil` =
        #     unbounded). Omitted when `nil`.
        # @param deliver [String, nil] The delivery target (defaults server-side
        #     to `"local"`). Omitted when `nil`. Not validated on write.
        # @param skills [Array<String>, nil] Attached skill names. Omitted when
        #     `nil`.
        # @param timezone [String, nil] An IANA timezone (e.g.
        #     `"America/New_York"`) in which cron schedules compute the next run.
        #     Hermes v1.0 also reads a `schedule` timestamp without an offset in
        #     it. Omitted when `nil`.
        # @param paused [Boolean, nil] Whether to create the job already paused.
        #     Omitted only when `nil`, so an explicit `false` is sent.
        # @param paused_reason [String, nil] The reason recorded for a job
        #     created paused. Requires `paused: true` (otherwise a `400`); when
        #     omitted, the server records a default reason. Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is.
        # @return [Entities::Job] The created job.
        # @raise [BadRequestError] On invalid input (`400`): a missing `name` or
        #     `schedule`, nothing to run (no `prompt` or skills), a
        #     `paused_reason` without `paused: true`, or an **unparseable
        #     `schedule`** (whose message usually lists the accepted syntaxes).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def create(name:, schedule:, prompt: nil, repeat: nil, deliver: nil,
                   skills: nil, timezone: nil, paused: nil, paused_reason: nil, **extra)
          body = {name: name, schedule: schedule, **extra}
          body[:prompt] = prompt unless prompt.nil?
          body[:repeat] = repeat unless repeat.nil?
          body[:deliver] = deliver unless deliver.nil?
          body[:skills] = skills unless skills.nil?
          body[:timezone] = timezone unless timezone.nil?
          body[:paused] = paused unless paused.nil?
          body[:paused_reason] = paused_reason unless paused_reason.nil?
          Entities::Job.new(@transport.post("/api/jobs", body).body["job"])
        end

        ##
        # Retrieve a job by id.
        #
        # A completed (exhausted) job is still returned, with `state:
        # "completed"`, until a server retention sweep prunes it.
        #
        # @param job_id [String] The job id (12 hex characters).
        # @return [Entities::Job] The current job state.
        # @raise [NotFoundError] If no such job exists — including a completed
        #     job already pruned by the server's retention sweep.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def get(job_id)
          Entities::Job.new(@transport.get("/api/jobs/#{job_id}")["job"])
        end

        ##
        # Update a job (a partial merge over the writable fields). Sent fields
        # are merged onto the existing job; a sent `schedule` is re-parsed and
        # `next_run_at` recomputed. The override slots are **not** writable here
        # either (silently ignored), so they are not parameters.
        #
        # @param job_id [String] The job id (12 hex characters).
        # @param name [String, nil] A new name. Omitted when `nil`.
        # @param schedule [String, nil] A new schedule string (re-parsed). Give
        #     an absolute timestamp an explicit offset (see {#create}). Omitted
        #     when `nil`.
        # @param prompt [String, nil] A new prompt. Omitted when `nil`.
        # @param repeat [Integer, nil] A new run cap. Omitted when `nil`.
        # @param deliver [String, nil] A new delivery target. Omitted when `nil`.
        # @param skills [Array<String>, nil] New skill names. Omitted when `nil`.
        # @param timezone [String, nil] A new IANA timezone (see {#create}).
        #     Omitted when `nil`.
        # @param extra [Hash] Additional request-body fields merged in as-is
        #     (e.g. `enabled:` or `skill:`, which the server also accepts here).
        # @return [Entities::Job] The updated job.
        # @raise [NotFoundError] If no such job exists.
        # @raise [BadRequestError] On invalid input (`400`), such as an
        #     **unparseable `schedule`** (see {#create}).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def update(job_id, name: nil, schedule: nil, prompt: nil, repeat: nil,
                   deliver: nil, skills: nil, timezone: nil, **extra)
          body = {**extra}
          body[:name] = name unless name.nil?
          body[:schedule] = schedule unless schedule.nil?
          body[:prompt] = prompt unless prompt.nil?
          body[:repeat] = repeat unless repeat.nil?
          body[:deliver] = deliver unless deliver.nil?
          body[:skills] = skills unless skills.nil?
          body[:timezone] = timezone unless timezone.nil?
          Entities::Job.new(@transport.patch("/api/jobs/#{job_id}", body)["job"])
        end

        ##
        # Delete a job (also cancels any in-flight run).
        #
        # @param job_id [String] The job id (12 hex characters).
        # @return [Boolean] `true` (mapped from the server's `{"ok": true}`).
        # @raise [NotFoundError] If no such job exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def delete(job_id)
          @transport.delete("/api/jobs/#{job_id}")["ok"] == true
        end

        ##
        # Pause a job without deleting it (sets `enabled: false`). Repeatable:
        # pausing an already-paused job is not an error, but each call
        # re-stamps `paused_at`.
        #
        # @param job_id [String] The job id (12 hex characters).
        # @return [Entities::Job] The paused job.
        # @raise [NotFoundError] If no such job exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def pause(job_id)
          Entities::Job.new(@transport.post("/api/jobs/#{job_id}/pause", {}).body["job"])
        end

        ##
        # Resume a paused job (recomputes `next_run_at` from the resume time).
        # Idempotent: resuming an already-scheduled job is not an error.
        #
        # @param job_id [String] The job id (12 hex characters).
        # @return [Entities::Job] The resumed job.
        # @raise [NotFoundError] If no such job exists.
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def resume(job_id)
          Entities::Job.new(@transport.post("/api/jobs/#{job_id}/resume", {}).body["job"])
        end

        ##
        # Trigger a job to run out of schedule.
        #
        # This is **asynchronous**: it advances the job's `next_run_at` to "now"
        # so the scheduler picks it up on its next tick, then returns the job
        # immediately — it does **not** block on or return the run's result, and
        # `last_run_at` / `last_status` are not yet updated when it returns.
        # The fire is an **extra** run: it does not count toward
        # `repeat.completed`, and the job's regular `next_run_at` is restored
        # afterward. Poll {#get} for the outcome. Triggering a paused job also
        # resumes it (the server re-enables it and clears the pause fields).
        #
        # @param job_id [String] The job id (12 hex characters).
        # @param prompt [String, nil] One-off extra context for this fire only
        #     (source-derived). Omitted when `nil`, in which case an empty JSON
        #     object is sent.
        # @return [Entities::Job] The job, with `next_run_at` advanced.
        # @raise [NotFoundError] If no such job exists.
        # @raise [ServerError] If the job is in a terminal state (`"completed"`
        #     or `"error"`): the server answers a `500` (source-derived).
        # @raise [APIError] If the server returns another non-2xx response.
        #
        def trigger(job_id, prompt: nil)
          body = {}
          body[:prompt] = prompt unless prompt.nil?
          Entities::Job.new(@transport.post("/api/jobs/#{job_id}/run", body).body["job"])
        end
      end
    end
  end
end
