# frozen_string_literal: true

require "helper"

describe ::HermesAgent::Client::Entities::JobRepeat do
  it "reads times and completed" do
    repeat = ::HermesAgent::Client::Entities::JobRepeat.new("times" => 2, "completed" => 1)
    assert_equal(2, repeat.times)
    assert_equal(1, repeat.completed)
  end

  it "tolerates an unbounded (null times) repeat" do
    repeat = ::HermesAgent::Client::Entities::JobRepeat.new("times" => nil, "completed" => 3)
    assert_nil(repeat.times)
    assert_equal(3, repeat.completed)
  end

  it "returns nil for fields when absent" do
    repeat = ::HermesAgent::Client::Entities::JobRepeat.new({})
    assert_nil(repeat.times)
    assert_nil(repeat.completed)
  end
end

describe ::HermesAgent::Client::Entities::JobSchedule do
  let(:once) { ::HermesAgent::Client::Entities::JobSchedule.new("kind" => "once", "run_at" => "2027-02-03T14:00:00", "display" => "once at 2027-02-03 14:00") }
  let(:interval) { ::HermesAgent::Client::Entities::JobSchedule.new("kind" => "interval", "minutes" => 120, "display" => "every 120m") }
  let(:cron) { ::HermesAgent::Client::Entities::JobSchedule.new("kind" => "cron", "expr" => "0 9 * * *", "display" => "0 9 * * *") }

  it "reads the kind and display" do
    assert_equal("once", once.kind)
    assert_equal("once at 2027-02-03 14:00", once.display)
  end

  it "answers the kind predicates for a once schedule" do
    assert(once.once?)
    refute(once.interval?)
    refute(once.cron?)
  end

  it "answers the kind predicates for an interval schedule" do
    refute(interval.once?)
    assert(interval.interval?)
    refute(interval.cron?)
  end

  it "answers the kind predicates for a cron schedule" do
    refute(cron.once?)
    refute(cron.interval?)
    assert(cron.cron?)
  end

  it "exposes run_at on a once schedule" do
    assert_equal("2027-02-03T14:00:00", once.run_at)
  end

  it "exposes minutes on an interval schedule" do
    assert_equal(120, interval.minutes)
  end

  it "exposes expr on a cron schedule" do
    assert_equal("0 9 * * *", cron.expr)
  end

  it "returns nil for payload readers not of the current kind" do
    assert_nil(once.minutes)
    assert_nil(once.expr)
    assert_nil(interval.run_at)
    assert_nil(interval.expr)
    assert_nil(cron.run_at)
    assert_nil(cron.minutes)
  end

  it "returns nil for fields when absent" do
    schedule = ::HermesAgent::Client::Entities::JobSchedule.new({})
    assert_nil(schedule.kind)
    assert_nil(schedule.display)
    refute(schedule.once?)
    refute(schedule.interval?)
    refute(schedule.cron?)
  end
end

describe ::HermesAgent::Client::Entities::JobOrigin do
  it "reads every origin field" do
    origin = ::HermesAgent::Client::Entities::JobOrigin.new(
      "platform" => "api_server", "chat_id" => "api", "source_ip" => "127.0.0.1",
      "peer_ip" => "127.0.0.2", "forwarded_for" => "10.0.0.1", "real_ip" => "10.0.0.2",
      "user_agent" => "http.rb/6.0.5", "peer_principal" => "svc"
    )
    assert_equal("api_server", origin.platform)
    assert_equal("api", origin.chat_id)
    assert_equal("127.0.0.1", origin.source_ip)
    assert_equal("127.0.0.2", origin.peer_ip)
    assert_equal("10.0.0.1", origin.forwarded_for)
    assert_equal("10.0.0.2", origin.real_ip)
    assert_equal("http.rb/6.0.5", origin.user_agent)
    assert_equal("svc", origin.peer_principal)
  end

  it "returns nil for fields when absent" do
    origin = ::HermesAgent::Client::Entities::JobOrigin.new({})
    assert_nil(origin.platform)
    assert_nil(origin.peer_principal)
  end
end

describe ::HermesAgent::Client::Entities::JobFailure do
  it "reads at and detail" do
    failure = ::HermesAgent::Client::Entities::JobFailure.new(
      "at" => "2026-12-06T18:00:00-08:00", "detail" => "RuntimeError: boom"
    )
    assert_equal("2026-12-06T18:00:00-08:00", failure.at)
    assert_equal("RuntimeError: boom", failure.detail)
  end

  it "returns nil for fields when absent" do
    failure = ::HermesAgent::Client::Entities::JobFailure.new({})
    assert_nil(failure.at)
    assert_nil(failure.detail)
  end
end

describe ::HermesAgent::Client::Entities::JobExecution do
  let(:execution_hash) do
    {
      "id" => "exec-1",
      "job_id" => "0ec925dc7192",
      "source" => "scheduler",
      "status" => "completed",
      "claimed_at" => "2026-12-06T18:00:00-08:00",
      "started_at" => "2026-12-06T18:00:01-08:00",
      "finished_at" => "2026-12-06T18:00:09-08:00",
      "error" => nil,
      "process_id" => "proc-1",
      "pid" => 4242,
      "process_started_at" => 1_765_072_800,
      "handoff_pending" => 0,
      "handoff_started_at" => nil,
    }
  end
  let(:execution) { ::HermesAgent::Client::Entities::JobExecution.new(execution_hash) }

  it "reads every execution field" do
    assert_equal("exec-1", execution.id)
    assert_equal("0ec925dc7192", execution.job_id)
    assert_equal("scheduler", execution.source)
    assert_equal("completed", execution.status)
    assert_equal("2026-12-06T18:00:00-08:00", execution.claimed_at)
    assert_equal("2026-12-06T18:00:01-08:00", execution.started_at)
    assert_equal("2026-12-06T18:00:09-08:00", execution.finished_at)
    assert_nil(execution.error)
    assert_equal("proc-1", execution.process_id)
    assert_equal(4242, execution.pid)
    assert_equal(1_765_072_800, execution.process_started_at)
    assert_nil(execution.handoff_started_at)
  end

  it "reads a handoff_started_at float" do
    started = ::HermesAgent::Client::Entities::JobExecution.new("handoff_started_at" => 1_765_072_801.5)
    assert_in_delta(1_765_072_801.5, started.handoff_started_at)
  end

  it "maps the sqlite 0/1 handoff_pending integer to a boolean" do
    assert_equal(false, execution.handoff_pending?)
    assert_equal(true, ::HermesAgent::Client::Entities::JobExecution.new("handoff_pending" => 1).handoff_pending?)
  end

  it "accepts a JSON boolean handoff_pending" do
    assert_equal(true, ::HermesAgent::Client::Entities::JobExecution.new("handoff_pending" => true).handoff_pending?)
    assert_equal(false, ::HermesAgent::Client::Entities::JobExecution.new("handoff_pending" => false).handoff_pending?)
  end

  it "returns nil for handoff_pending when absent" do
    assert_nil(::HermesAgent::Client::Entities::JobExecution.new({}).handoff_pending?)
  end
end

describe ::HermesAgent::Client::Entities::Job do
  # The full entity shape observed against hermes-test v0.23.6 (docs/dev).
  let(:job_hash) do
    {
      "id" => "0ec925dc7192",
      "name" => "Hello world",
      "prompt" => "Say \"hello world\" in a creative way.",
      "skills" => [],
      "skill" => nil,
      "model" => nil,
      "provider" => nil,
      "base_url" => nil,
      "script" => nil,
      "no_agent" => false,
      "monitor_script" => nil,
      "monitor_url" => nil,
      "monitor_state" => nil,
      "context_from" => nil,
      "schedule" => {"kind" => "cron", "expr" => "0 9 * * *", "display" => "0 9 * * *"},
      "schedule_display" => "0 9 * * *",
      "repeat" => {"times" => nil, "completed" => 2},
      "enabled" => true,
      "state" => "scheduled",
      "paused_at" => nil,
      "paused_reason" => nil,
      "created_at" => "2026-05-22T11:51:06.929692-07:00",
      "next_run_at" => "2026-05-25T09:00:00-07:00",
      "last_run_at" => "2026-05-24T09:00:27.846643-07:00",
      "last_status" => "ok",
      "last_error" => nil,
      "last_delivery_error" => nil,
      "last_delivery_unverified" => nil,
      "last_failure" => nil,
      "failure_streak" => 0,
      "deliver" => "local",
      "origin" => {
        "platform" => "api_server", "chat_id" => "api", "source_ip" => "127.0.0.1",
        "peer_ip" => "127.0.0.1", "user_agent" => "http.rb/6.0.5"
      },
      "enabled_toolsets" => nil,
      "workdir" => nil,
    }
  end
  let(:job) { ::HermesAgent::Client::Entities::Job.new(job_hash) }

  it "reads the identity and prompt fields" do
    assert_equal("0ec925dc7192", job.id)
    assert_equal("Hello world", job.name)
    assert_equal("Say \"hello world\" in a creative way.", job.prompt)
  end

  it "reads the skills and skill slots" do
    assert_equal([], job.skills)
    assert_nil(job.skill)
  end

  it "reads the read-only override slots" do
    assert_nil(job.model)
    assert_nil(job.provider)
    assert_nil(job.base_url)
    assert_nil(job.workdir)
    assert_nil(job.context_from)
  end

  it "no longer has a profile reader (the field was removed)" do
    refute_respond_to(job, :profile)
  end

  it "reads the monitor slots, passing monitor_state through raw" do
    assert_nil(job.monitor_script)
    assert_nil(job.monitor_url)
    assert_nil(job.monitor_state)
    populated = ::HermesAgent::Client::Entities::Job.new(
      "monitor_script" => "watch.sh", "monitor_url" => "https://example.com/health",
      "monitor_state" => {"last" => "ok"}
    )
    assert_equal("watch.sh", populated.monitor_script)
    assert_equal("https://example.com/health", populated.monitor_url)
    assert_equal({"last" => "ok"}, populated.monitor_state)
  end

  it "reads the failure tracking fields" do
    assert_nil(job.last_failure)
    assert_equal(0, job.failure_streak)
  end

  it "wraps a populated last_failure in a JobFailure" do
    failed = ::HermesAgent::Client::Entities::Job.new(
      "last_failure" => {"at" => "2026-12-06T18:00:00-08:00", "detail" => "RuntimeError: boom"},
      "failure_streak" => 3
    )
    assert_instance_of(::HermesAgent::Client::Entities::JobFailure, failed.last_failure)
    assert_equal("2026-12-06T18:00:00-08:00", failed.last_failure.at)
    assert_equal("RuntimeError: boom", failed.last_failure.detail)
    assert_equal(3, failed.failure_streak)
  end

  it "reads last_delivery_unverified as a list of target strings" do
    assert_nil(job.last_delivery_unverified)
    unverified = ::HermesAgent::Client::Entities::Job.new("last_delivery_unverified" => ["slack:C0123456"])
    assert_equal(["slack:C0123456"], unverified.last_delivery_unverified)
  end

  it "reads the timezone, nil when unset" do
    assert_nil(job.timezone)
    zoned = ::HermesAgent::Client::Entities::Job.new("timezone" => "America/New_York")
    assert_equal("America/New_York", zoned.timezone)
  end

  it "returns nil for the execution rows when absent (non-list or idle)" do
    assert_nil(job.latest_execution)
    assert_nil(job.live_execution)
  end

  it "wraps the execution rows in JobExecution" do
    listed = ::HermesAgent::Client::Entities::Job.new(
      "latest_execution" => {"id" => "e1", "status" => "completed"},
      "live_execution" => {"id" => "e2", "status" => "running"}
    )
    assert_instance_of(::HermesAgent::Client::Entities::JobExecution, listed.latest_execution)
    assert_equal("e1", listed.latest_execution.id)
    assert_instance_of(::HermesAgent::Client::Entities::JobExecution, listed.live_execution)
    assert_equal("running", listed.live_execution.status)
  end

  it "reads the script slot and the no_agent boolean" do
    assert_nil(job.script)
    assert_equal(false, job.no_agent?)
  end

  it "wraps schedule in a JobSchedule" do
    assert_instance_of(::HermesAgent::Client::Entities::JobSchedule, job.schedule)
    assert_equal("cron", job.schedule.kind)
    assert_equal("0 9 * * *", job.schedule.expr)
  end

  it "reads schedule_display" do
    assert_equal("0 9 * * *", job.schedule_display)
  end

  it "wraps repeat in a JobRepeat" do
    assert_instance_of(::HermesAgent::Client::Entities::JobRepeat, job.repeat)
    assert_nil(job.repeat.times)
    assert_equal(2, job.repeat.completed)
  end

  it "reads the enabled boolean and state" do
    assert_equal(true, job.enabled?)
    assert_equal("scheduled", job.state)
  end

  it "reads the pause fields" do
    assert_nil(job.paused_at)
    assert_nil(job.paused_reason)
  end

  it "exposes timestamps verbatim as ISO-8601 strings" do
    assert_equal("2026-05-22T11:51:06.929692-07:00", job.created_at)
    assert_equal("2026-05-25T09:00:00-07:00", job.next_run_at)
    assert_equal("2026-05-24T09:00:27.846643-07:00", job.last_run_at)
  end

  it "reads the last-run outcome fields" do
    assert_equal("ok", job.last_status)
    assert_nil(job.last_error)
    assert_nil(job.last_delivery_error)
  end

  it "reads last_run_silent?, keeping an absent flag nil" do
    assert_nil(job.last_run_silent?)
    assert_same(true, ::HermesAgent::Client::Entities::Job.new("last_run_silent" => true).last_run_silent?)
    assert_same(false, ::HermesAgent::Client::Entities::Job.new("last_run_silent" => false).last_run_silent?)
  end

  it "reads the failed last-run outcome fields" do
    # A failed agent run: last_status flips to "error" and last_error carries
    # the exception-prefixed message; a recurring job stays scheduled (verified
    # live 2026-05-24 against hermes-test).
    failed = ::HermesAgent::Client::Entities::Job.new(
      "state" => "scheduled",
      "last_status" => "error",
      "last_error" => "RuntimeError: Gemini HTTP 400 (INVALID_ARGUMENT): API key not valid. " \
                      "Please pass a valid API key.",
      "last_delivery_error" => nil
    )
    assert_equal("error", failed.last_status)
    assert_equal(
      "RuntimeError: Gemini HTTP 400 (INVALID_ARGUMENT): API key not valid. Please pass a valid API key.",
      failed.last_error
    )
    assert_nil(failed.last_delivery_error)
    assert_equal("scheduled", failed.state)
  end

  it "reads the delivery target" do
    assert_equal("local", job.deliver)
  end

  it "wraps origin in a JobOrigin" do
    assert_instance_of(::HermesAgent::Client::Entities::JobOrigin, job.origin)
    assert_equal("api_server", job.origin.platform)
  end

  it "passes enabled_toolsets through raw" do
    assert_nil(job.enabled_toolsets)
    populated = ::HermesAgent::Client::Entities::Job.new("enabled_toolsets" => ["terminal", "search_files"])
    assert_equal(["terminal", "search_files"], populated.enabled_toolsets)
  end

  it "returns nil for the wrapped sub-entities when absent" do
    bare = ::HermesAgent::Client::Entities::Job.new({})
    assert_nil(bare.schedule)
    assert_nil(bare.repeat)
    assert_nil(bare.origin)
    assert_nil(bare.last_failure)
  end

  it "exposes the raw payload via to_h and []" do
    assert_equal(job_hash, job.to_h)
    assert_equal("0ec925dc7192", job["id"])
  end
end

describe ::HermesAgent::Client::Resources::Jobs do
  # A server response wrapping a single job under "job".
  let(:job_envelope) do
    {"job" => {"id" => "0ec925dc7192", "name" => "Hello world", "state" => "scheduled"}}
  end
  let(:transport) { ::HermesAgent::Tests::FakeTransport.new(job_envelope) }
  def jobs(with = transport)
    ::HermesAgent::Client::Resources::Jobs.new(with)
  end

  describe "#list" do
    let(:list_transport) do
      ::HermesAgent::Tests::FakeTransport.new(
        "jobs" => [{"id" => "0ec925dc7192", "name" => "A"}, {"id" => "1fa836ed8203", "name" => "B"}]
      )
    end

    it "gets the /api/jobs path" do
      jobs(list_transport).list
      assert_equal("/api/jobs", list_transport.requested_path)
    end

    it "omits the include_disabled query by default" do
      jobs(list_transport).list(include_disabled: false)
      assert_equal("/api/jobs", list_transport.requested_path)
    end

    it "adds the include_disabled query when requested" do
      jobs(list_transport).list(include_disabled: true)
      assert_equal("/api/jobs?include_disabled=true", list_transport.requested_path)
    end

    it "returns an array of Job entities unwrapped from the jobs envelope" do
      result = jobs(list_transport).list
      assert_instance_of(::Array, result)
      assert_equal(2, result.size)
      assert(result.all? { |job| job.is_a?(::HermesAgent::Client::Entities::Job) })
      assert_equal(["0ec925dc7192", "1fa836ed8203"], result.map(&:id))
    end

    it "returns an empty array when there are no jobs" do
      empty = ::HermesAgent::Tests::FakeTransport.new("jobs" => [])
      assert_equal([], jobs(empty).list)
    end
  end

  describe "#create" do
    it "posts to the /api/jobs path" do
      jobs.create(name: "probe", schedule: "every 2h")
      assert_equal("/api/jobs", transport.requested_path)
    end

    it "sends the required name and schedule" do
      jobs.create(name: "probe", schedule: "every 2h")
      assert_equal("probe", transport.requested_body[:name])
      assert_equal("every 2h", transport.requested_body[:schedule])
    end

    it "omits the optional fields when not given" do
      jobs.create(name: "probe", schedule: "every 2h")
      [:prompt, :repeat, :deliver, :skills, :timezone, :paused, :paused_reason].each do |key|
        refute(transport.requested_body.key?(key), "expected #{key} to be omitted")
      end
    end

    it "sends the optional fields when given" do
      jobs.create(name: "probe", schedule: "every 2h", prompt: "do a thing", repeat: 2,
                  deliver: "local", skills: ["search"], timezone: "America/New_York",
                  paused: true, paused_reason: "not yet")
      body = transport.requested_body
      assert_equal("do a thing", body[:prompt])
      assert_equal(2, body[:repeat])
      assert_equal("local", body[:deliver])
      assert_equal(["search"], body[:skills])
      assert_equal("America/New_York", body[:timezone])
      assert_equal(true, body[:paused])
      assert_equal("not yet", body[:paused_reason])
    end

    it "sends a false paused (not omitted)" do
      jobs.create(name: "probe", schedule: "every 2h", paused: false)
      assert_equal(false, transport.requested_body[:paused])
    end

    it "does not take the server-dropped script and no_agent params" do
      params = jobs.method(:create).parameters.map(&:last)
      refute_includes(params, :script)
      refute_includes(params, :no_agent)
    end

    it "does not send the read-only override fields" do
      jobs.create(name: "probe", schedule: "every 2h")
      [:model, :provider, :base_url, :workdir, :context_from, :script, :no_agent].each do |key|
        refute(transport.requested_body.key?(key), "expected #{key} not to be sent")
      end
    end

    it "merges extra keyword arguments into the body" do
      jobs.create(name: "probe", schedule: "every 2h", skill: "search")
      assert_equal("search", transport.requested_body[:skill])
    end

    it "wraps the created job in a Job entity unwrapped from the job envelope" do
      job = jobs.create(name: "Hello world", schedule: "every 2h")
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
      assert_equal("0ec925dc7192", job.id)
    end
  end

  describe "#get" do
    it "gets the /api/jobs/{id} path and wraps the job" do
      job = jobs.get("0ec925dc7192")
      assert_equal("/api/jobs/0ec925dc7192", transport.requested_path)
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
      assert_equal("0ec925dc7192", job.id)
    end
  end

  describe "#update" do
    it "patches the /api/jobs/{id} path" do
      jobs.update("0ec925dc7192", name: "renamed")
      assert_equal("/api/jobs/0ec925dc7192", transport.requested_path)
    end

    it "sends only the given fields" do
      jobs.update("0ec925dc7192", name: "renamed", schedule: "every 1h")
      assert_equal("renamed", transport.requested_body[:name])
      assert_equal("every 1h", transport.requested_body[:schedule])
      refute(transport.requested_body.key?(:prompt))
      refute(transport.requested_body.key?(:timezone))
    end

    it "sends a timezone when given" do
      jobs.update("0ec925dc7192", timezone: "America/New_York")
      assert_equal("America/New_York", transport.requested_body[:timezone])
    end

    it "does not take the server-dropped script and no_agent params" do
      params = jobs.method(:update).parameters.map(&:last)
      refute_includes(params, :script)
      refute_includes(params, :no_agent)
    end

    it "does not send the read-only override fields" do
      jobs.update("0ec925dc7192", name: "renamed")
      [:model, :provider, :base_url, :workdir, :context_from, :script, :no_agent].each do |key|
        refute(transport.requested_body.key?(key), "expected #{key} not to be sent")
      end
    end

    it "merges extra keyword arguments into the body" do
      jobs.update("0ec925dc7192", skill: "search")
      assert_equal("search", transport.requested_body[:skill])
    end

    it "wraps the updated job in a Job entity" do
      job = jobs.update("0ec925dc7192", name: "renamed")
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
    end
  end

  describe "#delete" do
    it "deletes the /api/jobs/{id} path and returns true" do
      deleter = ::HermesAgent::Tests::FakeTransport.new("ok" => true)
      assert_equal(true, jobs(deleter).delete("0ec925dc7192"))
      assert_equal("/api/jobs/0ec925dc7192", deleter.requested_path)
    end
  end

  describe "#pause" do
    it "posts a body-less request to the /api/jobs/{id}/pause path and wraps the job" do
      job = jobs.pause("0ec925dc7192")
      assert_equal("/api/jobs/0ec925dc7192/pause", transport.requested_path)
      assert_equal({}, transport.requested_body)
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
    end
  end

  describe "#resume" do
    it "posts a body-less request to the /api/jobs/{id}/resume path and wraps the job" do
      job = jobs.resume("0ec925dc7192")
      assert_equal("/api/jobs/0ec925dc7192/resume", transport.requested_path)
      assert_equal({}, transport.requested_body)
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
    end
  end

  describe "#trigger" do
    it "posts a body-less request to the /api/jobs/{id}/run path and wraps the job" do
      job = jobs.trigger("0ec925dc7192")
      assert_equal("/api/jobs/0ec925dc7192/run", transport.requested_path)
      assert_equal({}, transport.requested_body)
      assert_instance_of(::HermesAgent::Client::Entities::Job, job)
    end

    it "sends a one-off prompt when given" do
      jobs.trigger("0ec925dc7192", prompt: "Focus on today's numbers.")
      assert_equal({prompt: "Focus on today's numbers."}, transport.requested_body)
    end
  end
end

describe "jobs" do
  it "is reachable from the client" do
    client = ::HermesAgent::Client.new(base_url: "http://127.0.0.1:8642")
    assert_instance_of(::HermesAgent::Client::Resources::Jobs, client.jobs)
  end

  integration_port = ENV["HERMES_CLIENT_INTEGRATION_PORT"]

  if integration_port
    let(:client) do
      ::HermesAgent::Client.new(base_url: "http://localhost:#{integration_port}",
                                api_key: ::HermesAgent::Tests.integration_api_key)
    end

    # Walk a job through its whole CRUD lifecycle without it ever firing: the
    # schedule is comfortably far out ("every 12h"), so the scheduler never
    # executes it (no LLM call, no cost), and the job is deleted in an ensure so
    # nothing is left behind on the gateway.
    it "creates, reads, updates, pauses, resumes, lists, and deletes a job" do
      created = client.jobs.create(name: "hermes-client probe", schedule: "every 12h",
                                   prompt: "Say hello.", repeat: 1)
      begin
        assert_instance_of(::HermesAgent::Client::Entities::Job, created)
        refute_nil(created.id)
        assert_equal("hermes-client probe", created.name)
        assert_equal(true, created.enabled?)
        assert_equal("scheduled", created.state)
        assert(created.schedule.interval?)
        assert_equal(720, created.schedule.minutes)
        assert_equal(0, created.repeat.completed)
        # The override slots are read-only via this API: ignored on create.
        assert_nil(created.model)

        fetched = client.jobs.get(created.id)
        assert_equal(created.id, fetched.id)
        assert_equal("hermes-client probe", fetched.name)

        assert_includes(client.jobs.list.map(&:id), created.id)

        # PATCH re-parses the schedule (interval -> cron) and recomputes the run.
        updated = client.jobs.update(created.id, name: "renamed probe", schedule: "0 9 * * *")
        assert_equal("renamed probe", updated.name)
        assert(updated.schedule.cron?)
        assert_equal("0 9 * * *", updated.schedule.expr)

        paused = client.jobs.pause(created.id)
        assert_equal("paused", paused.state)
        assert_equal(false, paused.enabled?)
        refute_nil(paused.paused_at)

        resumed = client.jobs.resume(created.id)
        assert_equal("scheduled", resumed.state)
        assert_equal(true, resumed.enabled?)
        assert_nil(resumed.paused_at)
      ensure
        client.jobs.delete(created.id)
      end

      # Once deleted, the job is gone.
      assert_raises(::HermesAgent::Client::NotFoundError) { client.jobs.get(created.id) }
    end

    # The v0.23 create params and readers: a job created paused (so it never
    # fires) with a timezone, carrying the server-stamped origin.
    it "creates a paused job with a timezone and reads its v0.23 fields" do
      created = client.jobs.create(name: "hermes-client paused probe", schedule: "0 9 * * *",
                                   prompt: "Say hello.", timezone: "America/New_York", paused: true,
                                   paused_reason: "hermes-client test")
      begin
        assert_equal("paused", created.state)
        assert_equal(false, created.enabled?)
        assert_equal("hermes-client test", created.paused_reason)
        assert_equal("America/New_York", created.timezone)
        assert_equal(0, created.failure_streak)
        assert_nil(created.last_failure)
        assert_instance_of(::HermesAgent::Client::Entities::JobOrigin, created.origin)
        assert_equal("api_server", created.origin.platform)

        updated = client.jobs.update(created.id, timezone: "Europe/London")
        assert_equal("Europe/London", updated.timezone)

        listed = client.jobs.list(include_disabled: true).find { |job| job.id == created.id }
        refute_nil(listed)
        assert_nil(listed.live_execution)
      ensure
        client.jobs.delete(created.id)
      end
    end

    # Confirms the /run (trigger) path against the live server. Trigger is
    # asynchronous — it advances next_run_at to "now" for the scheduler's next
    # tick and returns immediately. We delete right after, which cancels any
    # in-flight run, so the trivial "Say hello." prompt is very unlikely to
    # actually execute (the scheduler tick lags ~20s); worst-case cost is one
    # tiny run.
    it "triggers a job out of schedule against the live gateway" do
      created = client.jobs.create(name: "hermes-client trigger probe", schedule: "every 12h",
                                   prompt: "Say hello.", repeat: 1)
      begin
        triggered = client.jobs.trigger(created.id, prompt: "Reply with one word.")
        assert_instance_of(::HermesAgent::Client::Entities::Job, triggered)
        assert_equal(created.id, triggered.id)
      ensure
        client.jobs.delete(created.id)
      end
    end

    it "raises NotFoundError for a well-formed but unknown job id" do
      assert_raises(::HermesAgent::Client::NotFoundError) do
        client.jobs.get("f" * 12)
      end
    end

    it "raises BadRequestError for a malformed job id" do
      assert_raises(::HermesAgent::Client::BadRequestError) do
        client.jobs.get("nonexistent123")
      end
    end

    it "raises BadRequestError when name is missing" do
      assert_raises(::HermesAgent::Client::BadRequestError) do
        client.jobs.create(name: "", schedule: "every 12h")
      end
    end

    # Since v0.23 a bad schedule is a 400 (it was a 500 before), and the message
    # lists the accepted syntaxes.
    it "raises BadRequestError for an unparseable schedule on create" do
      error = assert_raises(::HermesAgent::Client::BadRequestError) do
        client.jobs.create(name: "hermes-client bad-schedule", schedule: "not a real schedule",
                           prompt: "Say hello.")
      end
      assert_match(/Invalid schedule/, error.message)
    end

    it "raises BadRequestError for an unparseable schedule on update" do
      created = client.jobs.create(name: "hermes-client bad-schedule patch", schedule: "every 12h",
                                   prompt: "Say hello.")
      begin
        assert_raises(::HermesAgent::Client::BadRequestError) do
          client.jobs.update(created.id, schedule: "not a real schedule")
        end
      ensure
        client.jobs.delete(created.id)
      end
    end

    # A bare duration is a recurring interval since v0.23 (it was one-shot
    # before). The job is created paused, so it never fires.
    it "parses a bare duration as a recurring interval" do
      created = client.jobs.create(name: "hermes-client bare duration", schedule: "30m",
                                   prompt: "Say hello.", paused: true)
      begin
        assert(created.schedule.interval?)
        assert_equal(30, created.schedule.minutes)
        assert_equal("every 30m", created.schedule.display)
        assert_nil(created.repeat.times)
      ensure
        client.jobs.delete(created.id)
      end
    end
  end
end
