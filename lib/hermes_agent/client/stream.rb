# frozen_string_literal: true

require "json"

require "hermes_agent/client/errors"
require "hermes_agent/client/util"

module HermesAgent
  class Client
    ##
    # A consumable Server-Sent Events stream.
    #
    # `Stream` parses the SSE frames emitted by a streaming endpoint, wrapping
    # each frame's `data` payload (parsed as JSON) in an event wrapper object,
    # and implements the block-or-enumerator contract:
    #
    # - Iterated with a block (via {#each}), it yields each event as it
    #   arrives, giving natural backpressure over the network read.
    # - Without a block it is an `Enumerable` the caller drives itself.
    #
    # After the stream is fully consumed, {#result} returns the aggregated
    # final object (built by the aggregator block given at construction). It is
    # a **single-pass** stream over a live network read: it can be iterated
    # once.
    #
    # The class is HTTP-agnostic — it consumes anything that yields String
    # byte chunks via `#each` (the `http` gem's response body, or an array of
    # chunks in tests) — so it never owns or manages the network connection
    # itself.
    #
    class Stream
      include ::Enumerable

      ##
      # Create a stream.
      #
      # @param chunks [#each] A source of String byte chunks (e.g. an `http`
      #     response body).
      # @param event_class [Class, #call] How each frame's parsed data is
      #     wrapped. A {Entity} subclass wraps every frame regardless of its
      #     SSE `event:` name. A callable instead receives the frame's event
      #     name (`nil` for an unnamed frame) and returns the {Entity} subclass
      #     to use, so a single stream can surface heterogeneous event types
      #     (e.g. chat's `hermes.tool.progress` frames vs. completion chunks).
      #     Only `new(data)` is called on what it returns, so any object that
      #     builds an event that way also works.
      # @param terminator [String, nil] A sentinel `data` payload that marks
      #     the end of the stream (e.g. `"[DONE]"` for chat completions). The
      #     terminator frame is not yielded. `nil` means the stream simply
      #     ends when the connection closes.
      # @param name_key [String, nil] When set, a named frame's SSE `event:`
      #     name is merged into its parsed payload under this key before the
      #     payload is wrapped, for streams whose payloads do not carry their
      #     own event name. A key already present in the payload is kept, and
      #     unnamed frames and non-Hash payloads are left as they are. `nil`
      #     (the default) merges nothing.
      # @yieldparam events [Array<Entity>] All events seen, in order; the
      #     block returns the aggregated {#result}. Optional — without it
      #     {#result} is `nil`.
      #
      # @private
      def initialize(chunks, event_class:, terminator: nil, name_key: nil, &aggregator)
        @chunks = chunks
        @event_class = event_class
        @terminator = terminator
        @name_key = name_key
        @aggregator = aggregator
        @buffer = +""
        @data_lines = []
        @event_name = nil
        @events = []
        @consumed = false
        @result = nil
      end

      ##
      # Iterate the events. With a block, yields each event as it is parsed and
      # returns `self`. Without a block, returns an `Enumerator`.
      #
      # @yieldparam event [Entity] Each parsed event, in order.
      # @return [self, Enumerator]
      # @raise [Error] If the stream has already been consumed.
      #
      def each(&block)
        return enum_for(:each) unless block

        raise Error, "Stream has already been consumed" if @consumed

        consume(&block)
        self
      end

      ##
      # The aggregated final object, available after the stream is consumed.
      # Consuming the stream first if it has not been iterated.
      #
      # @return [Object, nil] Whatever the aggregator block returned, or `nil`
      #     when no aggregator was given.
      #
      def result
        consume unless @consumed
        @result
      end

      private

      ##
      # Read every chunk, parse frames, accumulate events, and build the
      # aggregated result. Yields each event if a block is given.
      #
      def consume
        @consumed = true
        @chunks.each do |chunk|
          @buffer << chunk
          while (newline = @buffer.index("\n"))
            event = process_line(@buffer.slice!(0, newline + 1).chomp)
            next unless event

            @events << event
            yield event if block_given?
          end
        end
        @result = @aggregator&.call(@events)
      end

      ##
      # Process one SSE line. Accumulates `data` fields, records the frame's
      # `event:` name, and on a blank line dispatches the buffered frame.
      #
      # @param line [String] One line, without its trailing newline.
      # @return [Entity, nil] The event when a frame completes, else `nil`.
      #
      def process_line(line)
        return dispatch if line.empty?
        return nil if line.start_with?(":")

        field, separator, value = line.partition(":")
        value = value.sub(/\A /, "") unless separator.empty?
        case field
        when "data" then @data_lines << value
        when "event" then @event_name = value
        end
        nil
      end

      ##
      # Emit the buffered frame, unless it is empty or the terminator. Resets
      # the per-frame state (data lines and event name) either way so it does
      # not leak into the next frame.
      #
      # @return [Entity, nil]
      #
      def dispatch
        data = @data_lines.empty? ? nil : @data_lines.join("\n")
        name = @event_name
        @data_lines = []
        @event_name = nil
        return nil if data.nil? || (@terminator && data == @terminator)

        event_class_for(name).new(merge_name(Util.parse_json(data), name))
      end

      ##
      # Merge the frame's event name into its payload under `name_key`, when
      # it is set, the frame is named, the payload is a Hash, and the key is
      # absent. Otherwise the payload is returned as is.
      #
      # @param payload [Object] The frame's parsed `data`.
      # @param name [String, nil] The frame's SSE `event:` name.
      # @return [Object] The payload, with the name merged when applicable.
      #
      def merge_name(payload, name)
        return payload unless @name_key && name && payload.is_a?(::Hash) && !payload.key?(@name_key)

        payload.merge(@name_key => name)
      end

      ##
      # Resolve the {Entity} subclass for a frame: a callable `event_class`
      # chooses by event name, otherwise the class itself is used for all.
      #
      # @param name [String, nil] The frame's SSE `event:` name.
      # @return [Class, #new]
      #
      def event_class_for(name)
        @event_class.respond_to?(:call) ? @event_class.call(name) : @event_class
      end
    end
  end
end
