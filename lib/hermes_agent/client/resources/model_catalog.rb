# frozen_string_literal: true

require "uri"

require "hermes_agent/client/entities/model_catalog"

module HermesAgent
  class Client
    module Resources
      ##
      # The model catalog resource: every provider the gateway can route a
      # turn to, with its upstream model ids, auth state and per-model
      # capability hints (`GET /api/model/options`). The server advertises it
      # with the `features.model_options` capability flag.
      #
      # This is not the same as `client.models`, which lists model routes
      # (the agent's own id and its aliases) for OpenAI-style discovery. See
      # {Entities::ModelCatalog}.
      #
      class ModelCatalog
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
        # Fetch the model catalog.
        #
        # This makes no LLM call. Each parameter is omitted from the request
        # when `nil`, so the server's default applies.
        #
        # @param include_unconfigured [boolean, nil] Whether to include an
        #     empty setup row for every known provider that is not configured.
        #     The server defaults to `true`, which can make the response many
        #     times larger; pass `false` to list only configured providers.
        # @param refresh [boolean, nil] Whether to probe custom endpoints and
        #     fetch pricing live instead of reading the server's caches. Slower,
        #     but still makes no LLM call. The server defaults to `false`, and
        #     then warms stale caches in the background, so a later call may
        #     return more.
        # @return [Entities::ModelCatalog] The catalog.
        #
        def get(include_unconfigured: nil, refresh: nil)
          params = []
          params << ["include_unconfigured", include_unconfigured ? "true" : "false"] unless include_unconfigured.nil?
          params << ["refresh", refresh ? "true" : "false"] unless refresh.nil?
          path = "/api/model/options"
          path = "#{path}?#{::URI.encode_www_form(params)}" unless params.empty?
          Entities::ModelCatalog.new(@transport.get(path))
        end
      end
    end
  end
end
