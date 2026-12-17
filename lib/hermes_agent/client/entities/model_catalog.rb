# frozen_string_literal: true

require "hermes_agent/client/entity"

module HermesAgent
  class Client
    module Entities
      ##
      # Per-model capability hints in a provider row
      # ({ModelProvider#capabilities}). These say which `model_options:` keys
      # make sense for the model on a chat, Responses or runs request.
      #
      class ModelCapabilities < Entity
        ##
        # Whether the model supports a fast mode (the `fast` model option). An
        # absent flag is treated as `false`.
        # @return [boolean]
        #
        def fast?
          !!self["fast"]
        end

        ##
        # Whether the model supports reasoning (the `reasoning` model option).
        # The server fills this in (as `true` when its catalog is silent), so
        # it is normally present; an absent key reads as `false`.
        # @return [boolean]
        #
        def reasoning?
          !!self["reasoning"]
        end

        ##
        # Whether the model supports an ultrafast mode, or `nil` when the
        # server does not say.
        # @return [boolean, nil]
        #
        def ultrafast?
          self["ultrafast"]
        end

        ##
        # The server's `daybreak` capability hint, or `nil` when the server
        # does not say.
        # @return [boolean, nil]
        #
        def daybreak?
          self["daybreak"]
        end

        ##
        # Whether reasoning can be switched off for the model, or `nil` when
        # the server does not say.
        # @return [boolean, nil]
        #
        def can_disable_reasoning?
          self["can_disable_reasoning"]
        end
      end

      ##
      # One usage window of a provider subscription, e.g. the current week
      # ({ProviderUsage#windows}, {ProviderUsageAccount#windows}).
      #
      class ProviderUsageWindow < Entity
        ##
        # The window's display label, e.g. `"Current week"`.
        # @return [String, nil]
        #
        def label
          self["label"]
        end

        ##
        # How much of the window's allowance is used, as a percentage.
        # @return [Numeric, nil]
        #
        def used_percent
          self["used_percent"]
        end

        ##
        # When the window resets, as an ISO-8601 string.
        # @return [String, nil]
        #
        def resets_at
          self["resets_at"]
        end

        ##
        # What the window applies to, e.g. `"account"`.
        # @return [String, nil]
        #
        def scope
          self["scope"]
        end
      end

      ##
      # One account of a pooled provider subscription
      # ({ProviderUsage#accounts}).
      #
      class ProviderUsageAccount < Entity
        ##
        # The account identifier.
        # @return [String, nil]
        #
        def id
          self["id"]
        end

        ##
        # The account's display label.
        # @return [String, nil]
        #
        def label
          self["label"]
        end

        ##
        # The account's usage windows.
        # @return [Array<ProviderUsageWindow>, nil]
        #
        def windows
          raw = self["windows"]
          return nil unless raw.is_a?(::Array)

          raw.map { |item| ProviderUsageWindow.new(item) }
        end

        ##
        # The account's state, as the server reports it.
        # @return [String, nil]
        #
        def state
          self["state"]
        end

        ##
        # When the account's allowance resets, as an ISO-8601 string.
        # @return [String, nil]
        #
        def resets_at
          self["resets_at"]
        end
      end

      ##
      # Cached subscription usage for a provider ({ModelProvider#usage}). A
      # single subscription reports {#windows}; a pool of accounts reports
      # {#accounts} instead.
      #
      class ProviderUsage < Entity
        ##
        # The subscription's usage windows, or `nil` for a pooled provider.
        # @return [Array<ProviderUsageWindow>, nil]
        #
        def windows
          raw = self["windows"]
          return nil unless raw.is_a?(::Array)

          raw.map { |item| ProviderUsageWindow.new(item) }
        end

        ##
        # The pooled accounts, each with its own usage windows, or `nil` for a
        # single subscription.
        # @return [Array<ProviderUsageAccount>, nil]
        #
        def accounts
          raw = self["accounts"]
          return nil unless raw.is_a?(::Array)

          raw.map { |item| ProviderUsageAccount.new(item) }
        end
      end

      ##
      # A rate limit on a provider's credential pool ({ModelProvider#limit}).
      # With {#scope} `"account"` the whole account is limited until
      # {#resets_at}; with {#scope} `"models"` individual models are limited,
      # as listed in {#models}.
      #
      class ProviderLimit < Entity
        ##
        # What is limited: `"account"` or `"models"`.
        # @return [String, nil]
        #
        def scope
          self["scope"]
        end

        ##
        # When an account-scoped limit resets, as an ISO-8601 string.
        # @return [String, nil]
        #
        def resets_at
          self["resets_at"]
        end

        ##
        # For a models-scoped limit, the limited model ids, each mapped to
        # when its limit resets (an ISO-8601 string).
        # @return [Hash{String => String}, nil]
        #
        def models
          self["models"]
        end
      end

      ##
      # The price of one model of a provider ({ModelProvider#pricing}). Prices
      # are per million tokens, formatted for display.
      #
      class ModelPricing < Entity
        ##
        # The input price per million tokens, as a display string.
        # @return [String, nil]
        #
        def input
          self["input"]
        end

        ##
        # The output price per million tokens, as a display string.
        # @return [String, nil]
        #
        def output
          self["output"]
        end

        ##
        # The cached-input price per million tokens, as a display string, or
        # `nil` when the model has none.
        # @return [String, nil]
        #
        def cache
          self["cache"]
        end

        ##
        # Whether both input and output cost nothing. An absent flag is
        # treated as `false`.
        # @return [boolean]
        #
        def free?
          !!self["free"]
        end
      end

      ##
      # A provider: an upstream LLM service the gateway can route a turn to,
      # with its model ids, auth state and per-model capability hints (one row
      # of {ModelCatalog#providers}).
      #
      # To use a row in a chat, Responses or runs request, pass
      # `provider: row.slug, model: row.models[i]`, and consult
      # `row.capabilities[model]` for which `model_options:` keys (`fast`,
      # `reasoning`) make sense.
      #
      # Which optional fields are present depends on the kind of row: setup
      # skeletons for unconfigured providers carry {#auth_type}, {#key_env}
      # and {#warning}; user-defined endpoints carry {#api_url},
      # {#native_catalog_empty?} and {#aliases}. The Nous Portal row has
      # further plan fields (`plan_usage`, `free_tier`, …) that are not
      # modeled here; reach them via {#[]} / {#to_h}.
      #
      class ModelProvider < Entity
        ##
        # The provider id, e.g. `"anthropic"` or `"custom:my-endpoint"`: the
        # value a request's `provider` field takes.
        # @return [String, nil]
        #
        def slug
          self["slug"]
        end

        ##
        # The provider's display name.
        # @return [String, nil]
        #
        def name
          self["name"]
        end

        ##
        # Whether this is the profile's configured provider. An absent flag is
        # treated as `false`.
        # @return [boolean]
        #
        def current?
          !!self["is_current"]
        end

        ##
        # Whether this is a user-configured custom endpoint. An absent flag is
        # treated as `false`.
        # @return [boolean]
        #
        def user_defined?
          !!self["is_user_defined"]
        end

        ##
        # Whether the gateway has working credentials for the provider. An
        # absent flag is treated as `false`.
        # @return [boolean]
        #
        def authenticated?
          !!self["authenticated"]
        end

        ##
        # The upstream model ids the provider offers (empty for an
        # unconfigured provider).
        # @return [Array<String>, nil]
        #
        def models
          self["models"]
        end

        ##
        # A shortlist of featured model ids, for multi-lab aggregators.
        # @return [Array<String>, nil]
        #
        def featured_models
          self["featured_models"]
        end

        ##
        # How many models the provider offers, counted before any cap on
        # {#models}.
        # @return [Integer, nil]
        #
        def total_models
          self["total_models"]
        end

        ##
        # Where the row came from, e.g. `"hermes"` (built-in catalog),
        # `"user-config"` (custom endpoint) or `"canonical"` (setup skeleton).
        # The set of values is open-ended.
        # @return [String, nil]
        #
        def source
          self["source"]
        end

        ##
        # Per-model capability hints, keyed by model id.
        # @return [Hash{String => ModelCapabilities}, nil]
        #
        def capabilities
          raw = self["capabilities"]
          return nil unless raw.is_a?(::Hash)

          raw.transform_values { |value| ModelCapabilities.new(value) }
        end

        ##
        # How the provider authenticates, e.g. `"api_key"` or
        # `"oauth_device_code"`. Present on setup skeletons and some other
        # unauthenticated rows.
        # @return [String, nil]
        #
        def auth_type
          self["auth_type"]
        end

        ##
        # The environment variable to set to configure the provider, or `""`
        # for non-key auth. Present on setup skeletons.
        # @return [String, nil]
        #
        def key_env
          self["key_env"]
        end

        ##
        # A human-readable hint, e.g. `"paste FIREWORKS_API_KEY to activate"`.
        # @return [String, nil]
        #
        def warning
          self["warning"]
        end

        ##
        # The base URL of a user-defined endpoint.
        #
        # Note: this can expose internal network addresses to anyone holding
        # the API key.
        #
        # @return [String, nil]
        #
        def api_url
          self["api_url"]
        end

        ##
        # Whether a user-defined endpoint's own model list came back empty, or
        # `nil` for rows that are not user-defined endpoints.
        # @return [boolean, nil]
        #
        def native_catalog_empty?
          self["native_catalog_empty"]
        end

        ##
        # Every accepted spelling of a user-defined provider's id. Match the
        # catalog's {ModelCatalog#provider} against these, since it may use a
        # different spelling than {#slug}.
        # @return [Array<String>, nil]
        #
        def aliases
          self["aliases"]
        end

        ##
        # Cached subscription usage, or `nil` when the server has none.
        # @return [ProviderUsage, nil]
        #
        def usage
          raw = self["usage"]
          raw.is_a?(::Hash) ? ProviderUsage.new(raw) : nil
        end

        ##
        # The rate limit on the provider's credential pool, or `nil` when it
        # is not limited.
        # @return [ProviderLimit, nil]
        #
        def limit
          raw = self["limit"]
          raw.is_a?(::Hash) ? ProviderLimit.new(raw) : nil
        end

        ##
        # Per-model prices, keyed by model id, or `nil` when the server has no
        # pricing for the provider.
        # @return [Hash{String => ModelPricing}, nil]
        #
        def pricing
          raw = self["pricing"]
          return nil unless raw.is_a?(::Hash)

          raw.transform_values { |value| ModelPricing.new(value) }
        end
      end

      ##
      # The gateway's model catalog: every provider it can route a turn to,
      # with each provider's upstream model ids (the result of
      # {Resources::ModelCatalog#get}).
      #
      # The catalog's model ids are **upstream** ids, not the model routes
      # that `client.models` lists: the two share no ids. Use
      # {Client#models} for OpenAI-style model discovery, and this catalog to
      # pick a specific provider and model. A picked row maps onto a chat,
      # Responses or runs request as `provider: row.slug, model:
      # row.models[i]`, with `row.capabilities[model]` saying which
      # `model_options:` keys make sense (see {ModelProvider}).
      #
      class ModelCatalog < Entity
        ##
        # The provider rows: known providers in a fixed order, then custom
        # endpoints.
        # @return [Array<ModelProvider>, nil]
        #
        def providers
          raw = self["providers"]
          return nil unless raw.is_a?(::Array)

          raw.map { |item| ModelProvider.new(item) }
        end

        ##
        # The profile's configured default model (an upstream model id), or
        # `""` when unset.
        # @return [String, nil]
        #
        def model
          self["model"]
        end

        ##
        # The profile's configured provider id, or `""` when unset. For a
        # custom provider this may be spelled differently from the row's
        # {ModelProvider#slug}; match it against {ModelProvider#aliases}.
        # @return [String, nil]
        #
        def provider
          self["provider"]
        end

        ##
        # The provider row marked as the configured provider, or `nil` when no
        # row is.
        # @return [ModelProvider, nil]
        #
        def current_provider
          Array(providers).find(&:current?)
        end
      end
    end
  end
end
