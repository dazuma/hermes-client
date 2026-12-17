# frozen_string_literal: true

require "hermes_agent/client/entities/toolset"

module HermesAgent
  class Client
    module Resources
      ##
      # The toolsets resource: the inventory of toolsets the agent knows about
      # (`/v1/toolsets`).
      #
      class Toolsets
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
        # List the agent's toolsets, with whether each is enabled and
        # configured.
        #
        # This is a cheap call (no LLM call is made). The server never pages
        # this list. It covers the built-in and plugin toolsets; toolsets
        # provided by MCP servers are not listed.
        #
        # @return [Array<Entities::Toolset>] The toolsets. Empty when the
        #     server returns no `data` array.
        #
        def list
          data = @transport.get("/v1/toolsets")["data"]
          return [] unless data.is_a?(::Array)

          data.map { |item| Entities::Toolset.new(item) }
        end
      end
    end
  end
end
