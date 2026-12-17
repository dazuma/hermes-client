# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # A server lifecycle or warning notice (a named `hermes.status` frame)
      # interleaved into a chat or Responses stream. It explains why a stream
      # is quiet or what the server did behind the scenes: a wait on the
      # provider, auto-recovery, a model fallback, or context compaction.
      #
      # It is not part of the assistant's output (it is never folded into the
      # assembled completion or response) and it is not a run or response
      # status. It is situational: most streams carry none.
      #
      class StreamStatus < Entity
        ##
        # The notice kind. This is an open set; examples are `"lifecycle"`
        # and `"compacted"`.
        # @return [String, nil]
        #
        def kind
          self["kind"]
        end

        ##
        # The human-readable notice text.
        # @return [String, nil]
        #
        def text
          self["text"]
        end
      end
    end
  end
end
