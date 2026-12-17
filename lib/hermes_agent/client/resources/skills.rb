# frozen_string_literal: true

require "hermes_agent/client/entities/skill"

module HermesAgent
  class Client
    module Resources
      ##
      # The skills resource: the inventory of skills the agent can load
      # (`/v1/skills`).
      #
      class Skills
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
        # List the skills available to the agent.
        #
        # This is a cheap call (no LLM call is made). The server never pages
        # this list, and omits disabled skills.
        #
        # @return [Array<Entities::Skill>] The available skills. Empty when the
        #     server returns no `data` array.
        #
        def list
          data = @transport.get("/v1/skills")["data"]
          return [] unless data.is_a?(::Array)

          data.map { |item| Entities::Skill.new(item) }
        end
      end
    end
  end
end
