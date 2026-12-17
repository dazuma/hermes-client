# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # A toolset: a named group of tools that is switched on or off for a
      # platform (one entry of the `GET /v1/toolsets` list).
      #
      # {#enabled?} and {#configured?} are independent: a toolset can be
      # enabled but lack the credentials it needs, or be configured but
      # switched off.
      #
      class Toolset < Entity
        ##
        # The stable toolset key, e.g. `"web"` or `"terminal"`.
        # @return [String, nil]
        #
        def name
          self["name"]
        end

        ##
        # The display label, as the server sends it: it starts with an emoji,
        # e.g. `"🔍 Web Search & Scraping"`.
        # @return [String, nil]
        #
        def label
          self["label"]
        end

        ##
        # A short human-readable description, often a list of its tools.
        # @return [String, nil]
        #
        def description
          self["description"]
        end

        ##
        # The names of the tools in this toolset. May be empty.
        # @return [Array<String>]
        #
        def tools
          Array(self["tools"])
        end

        ##
        # Whether the toolset is switched on for the API server platform. An
        # absent flag is treated as `false`.
        # @return [boolean]
        #
        def enabled?
          !!self["enabled"]
        end

        ##
        # Whether the credentials the toolset requires are present. An absent
        # flag is treated as `false`.
        # @return [boolean]
        #
        def configured?
          !!self["configured"]
        end
      end
    end
  end
end
