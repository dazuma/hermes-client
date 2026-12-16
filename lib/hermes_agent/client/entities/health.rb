# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    ##
    # Wrapper objects for the payloads the server returns. Each is a subclass
    # of {Entity}.
    #
    module Entities
      ##
      # The result of a server health check.
      #
      class Health < Entity
        ##
        # The reported health status, e.g. `"ok"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The platform identifier, e.g. `"hermes-agent"`.
        # @return [String, nil]
        #
        def platform
          self["platform"]
        end

        ##
        # The server's version string, e.g. `"0.23.6"`.
        # @return [String, nil]
        #
        def version
          self["version"]
        end
      end

      ##
      # The API server's request counters for the current day
      # ({ApiServerMetrics#metrics_today}, {HealthDetails#metrics_today}).
      #
      class HealthDailyMetrics < Entity
        ##
        # The day these counters cover, e.g. `"2026-12-07"`.
        # @return [String, nil]
        #
        def day
          self["day"]
        end

        ##
        # The number of requests served today.
        # @return [Integer, nil]
        #
        def requests
          self["requests"]
        end

        ##
        # The number of messages processed today.
        # @return [Integer, nil]
        #
        def messages
          self["messages"]
        end

        ##
        # The number of tokens used today.
        # @return [Integer, nil]
        #
        def tokens
          self["tokens"]
        end

        ##
        # The 95th-percentile request latency today in milliseconds, or `nil`
        # when no requests have been measured.
        # @return [Numeric, nil]
        #
        def latency_p95_ms
          self["latency_p95_ms"]
        end
      end

      ##
      # Metrics for the API server platform ({HealthDetails#api_server},
      # {PlatformStatus#metrics}).
      #
      class ApiServerMetrics < Entity
        ##
        # The host the API server listens on, e.g. `"127.0.0.1"`.
        # @return [String, nil]
        #
        def host
          self["host"]
        end

        ##
        # The port the API server listens on.
        # @return [Integer, nil]
        #
        def port
          self["port"]
        end

        ##
        # The number of runs currently active.
        # @return [Integer, nil]
        #
        def active_runs
          self["active_runs"]
        end

        ##
        # The number of runs currently stored.
        # @return [Integer, nil]
        #
        def stored_runs
          self["stored_runs"]
        end

        ##
        # When the API server last received a request (ISO-8601 timestamp
        # string), or `nil` if it has received none.
        # @return [String, nil]
        #
        def last_request_at
          self["last_request_at"]
        end

        ##
        # When the API server last reported a heartbeat (ISO-8601 timestamp
        # string).
        # @return [String, nil]
        #
        def last_heartbeat
          self["last_heartbeat"]
        end

        ##
        # Today's request counters, wrapped in a {HealthDailyMetrics} entity.
        # Returns `nil` when the field is absent.
        # @return [HealthDailyMetrics, nil]
        #
        def metrics_today
          raw = self["metrics_today"]
          raw.is_a?(::Hash) ? HealthDailyMetrics.new(raw) : nil
        end
      end

      ##
      # A single readiness check (one entry of {HealthReadiness#checks}).
      #
      # One class serves every check. Each check carries {#status} plus its
      # own fields; readers for fields a check does not carry return `nil`.
      #
      class HealthCheck < Entity
        ##
        # The check's status, e.g. `"ok"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The disk usage percentage (the `disk` check).
        # @return [Float, nil]
        #
        def used_percent
          self["used_percent"]
        end

        ##
        # The free disk space in bytes (the `disk` check).
        # @return [Integer, nil]
        #
        def free_bytes
          self["free_bytes"]
        end

        ##
        # The gateway's lifecycle state, e.g. `"running"` (the `gateway`
        # check).
        # @return [String, nil]
        #
        def state
          self["state"]
        end

        ##
        # The number of connected platforms (the `gateway` check).
        # @return [Integer, nil]
        #
        def connected_platforms
          self["connected_platforms"]
        end

        ##
        # The number of configured platforms (the `gateway` check).
        # @return [Integer, nil]
        #
        def platforms
          self["platforms"]
        end

        ##
        # The number of active API runs (the `background_queues` check).
        # @return [Integer, nil]
        #
        def active_api_runs
          self["active_api_runs"]
        end

        ##
        # The number of pending process completions (the `background_queues`
        # check).
        # @return [Integer, nil]
        #
        def process_completions
          self["process_completions"]
        end

        ##
        # The number of active delegations (the `background_queues` check).
        # @return [Integer, nil]
        #
        def active_delegations
          self["active_delegations"]
        end
      end

      ##
      # The server's readiness summary ({HealthDetails#readiness}).
      #
      class HealthReadiness < Entity
        ##
        # The overall readiness status, e.g. `"ok"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The individual readiness checks, keyed by check name (e.g.
        # `"disk"`), each value wrapped in a {HealthCheck}. Returns `nil` when
        # the field is absent.
        # @return [Hash{String => HealthCheck}, nil]
        #
        def checks
          raw = self["checks"]
          return nil unless raw.is_a?(::Hash)

          raw.transform_values { |value| HealthCheck.new(value) }
        end
      end

      ##
      # The connection status of a single platform within a detailed health
      # check (one entry of {HealthDetails#platforms}).
      #
      class PlatformStatus < Entity
        ##
        # The connection state, e.g. `"connected"`.
        # @return [String, nil]
        #
        def state
          self["state"]
        end

        ##
        # A machine-readable error code, or `nil` when there is no error.
        # @return [String, nil]
        #
        def error_code
          self["error_code"]
        end

        ##
        # A human-readable error message, or `nil` when there is no error.
        # @return [String, nil]
        #
        def error_message
          self["error_message"]
        end

        ##
        # When this platform status was last updated (ISO-8601 timestamp
        # string).
        # @return [String, nil]
        #
        def updated_at
          self["updated_at"]
        end

        ##
        # The process id of the process that wrote this status.
        # @return [Integer, nil]
        #
        def writer_pid
          self["writer_pid"]
        end

        ##
        # The start time of the process that wrote this status (an opaque
        # process start-time value).
        # @return [Integer, nil]
        #
        def writer_start_time
          self["writer_start_time"]
        end

        ##
        # Whether the platform needs attention: it has failed to reconnect for a
        # prolonged period (it keeps retrying). A state flag: `nil` when the
        # server does not report it.
        # @return [boolean, nil]
        #
        def needs_attention?
          self["needs_attention"]
        end

        ##
        # When the platform started retrying its connection (ISO-8601
        # timestamp string), or `nil` when it is not retrying.
        # @return [String, nil]
        #
        def retrying_since
          self["retrying_since"]
        end

        ##
        # The base URL the platform listens on, e.g.
        # `"http://127.0.0.1:8642"`.
        # @return [String, nil]
        #
        def listener_base
          self["listener_base"]
        end

        ##
        # The platform's API server metrics, wrapped in an {ApiServerMetrics}
        # entity. Returns `nil` for platforms that do not carry them.
        # @return [ApiServerMetrics, nil]
        #
        def metrics
          raw = self["metrics"]
          raw.is_a?(::Hash) ? ApiServerMetrics.new(raw) : nil
        end
      end

      ##
      # The result of a detailed server health check (`/health/detailed`).
      # Field readers are best-effort; {#to_h} remains the source of truth.
      #
      class HealthDetails < Entity
        ##
        # The reported health status, e.g. `"ok"`.
        # @return [String, nil]
        #
        def status
          self["status"]
        end

        ##
        # The server's readiness summary, wrapped in a {HealthReadiness}
        # entity. Returns `nil` when the field is absent.
        # @return [HealthReadiness, nil]
        #
        def readiness
          raw = self["readiness"]
          raw.is_a?(::Hash) ? HealthReadiness.new(raw) : nil
        end

        ##
        # The platform identifier, e.g. `"hermes-agent"`.
        # @return [String, nil]
        #
        def platform
          self["platform"]
        end

        ##
        # The server's version string, e.g. `"0.23.6"`.
        # @return [String, nil]
        #
        def version
          self["version"]
        end

        ##
        # The gateway's lifecycle state, e.g. `"running"`.
        # @return [String, nil]
        #
        def gateway_state
          self["gateway_state"]
        end

        ##
        # The per-platform connection state, keyed by platform name (e.g.
        # `"api_server"`), each value wrapped in a {PlatformStatus}. Returns
        # `nil` when the field is absent.
        # @return [Hash{String => PlatformStatus}, nil]
        #
        def platforms
          raw = self["platforms"]
          return nil unless raw.is_a?(::Hash)

          raw.transform_values { |value| PlatformStatus.new(value) }
        end

        ##
        # The API server's metrics, wrapped in an {ApiServerMetrics} entity.
        # Returns `nil` when the field is absent.
        # @return [ApiServerMetrics, nil]
        #
        def api_server
          raw = self["api_server"]
          raw.is_a?(::Hash) ? ApiServerMetrics.new(raw) : nil
        end

        ##
        # Today's request counters, wrapped in a {HealthDailyMetrics} entity.
        # Returns `nil` when the field is absent.
        # @return [HealthDailyMetrics, nil]
        #
        def metrics_today
          raw = self["metrics_today"]
          raw.is_a?(::Hash) ? HealthDailyMetrics.new(raw) : nil
        end

        ##
        # When the gateway last reported a heartbeat (ISO-8601 timestamp
        # string).
        # @return [String, nil]
        #
        def last_heartbeat
          self["last_heartbeat"]
        end

        ##
        # The number of agents currently running on the server.
        # @return [Integer, nil]
        #
        def active_agents
          self["active_agents"]
        end

        ##
        # Whether the gateway is busy: live, serving, and running at least one
        # agent. A state flag: `nil` when the server does not report it.
        # @return [boolean, nil]
        #
        def gateway_busy?
          self["gateway_busy"]
        end

        ##
        # Whether the gateway can be drained: live and serving, regardless of
        # active agents. A state flag: `nil` when the server does not
        # report it.
        # @return [boolean, nil]
        #
        def gateway_drainable?
          self["gateway_drainable"]
        end

        ##
        # The reason the gateway exited, or `nil` while it is running.
        # @return [String, nil]
        #
        def exit_reason
          self["exit_reason"]
        end

        ##
        # When this health snapshot was produced (ISO-8601 timestamp string).
        # @return [String, nil]
        #
        def updated_at
          self["updated_at"]
        end

        ##
        # The process id of the running gateway.
        # @return [Integer, nil]
        #
        def pid
          self["pid"]
        end
      end
    end
  end
end
