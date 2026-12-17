# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # A skill: a named capability package the agent can load on demand (one
      # entry of the `GET /v1/skills` list). The server omits disabled skills.
      #
      class Skill < Entity
        ##
        # The skill's name, as the agent's skill loader accepts it, e.g.
        # `"apple-notes"`.
        # @return [String, nil]
        #
        def name
          self["name"]
        end

        ##
        # A short description of the skill (the server truncates long ones).
        # May be empty.
        # @return [String, nil]
        #
        def description
          self["description"]
        end

        ##
        # The skill's category (the directory it sits under in the skills
        # tree), e.g. `"apple"`, or `nil` for a skill directly under the skills
        # directory.
        # @return [String, nil]
        #
        def category
          self["category"]
        end
      end
    end
  end
end
