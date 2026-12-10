# Interface for providers that quote a mainland China second-hand price for an
# Other Asset. The first provider, DeepSeek, does not call a new protocol: the
# scheduled job asks the quote_used_price generation, which uses the OpenAI-compatible
# endpoint already configured for the instance.
module Provider::UsedPriceConcept
  extend ActiveSupport::Concern

  FAILURE_CODES = %w[
    insufficient_sample model_mismatch not_configured currency_mismatch outside_mainland
    balance_update_failed no_family_consent capability_missing user_disabled request_failed
  ].freeze

  Sample = Data.define(:platform, :title, :price, :observed_on, :url) do
    def self.complete_list(rows)
      return [] unless rows.is_a?(Array)

      rows.filter_map { |row| from_hash(row) if row.is_a?(Hash) }.select(&:complete?)
    end

    def self.from_hash(hash)
      hash = hash.to_h.symbolize_keys
      new(
        platform: hash[:platform].to_s.strip.presence&.truncate(200),
        title: hash[:title].to_s.strip.presence&.truncate(200),
        price: hash[:price],
        observed_on: parse_date(hash[:observed_on]),
        url: hash[:url].to_s.strip.presence&.truncate(500)
      )
    end

    def self.parse_date(value)
      return value if value.is_a?(Date)

      Date.iso8601(value.to_s)
    rescue Date::Error, ArgumentError
      nil
    end

    def complete?
      platform.present? && title.present? && positive?(price) &&
        observed_on.is_a?(Date) && observed_on <= Date.current && http_url?
    end

    def as_stored
      {
        "platform" => platform,
        "title" => title,
        "price" => price.to_d.to_s("F"),
        "observed_on" => observed_on.iso8601,
        "url" => url
      }
    end

    private
      def positive?(value)
        BigDecimal(value.to_s).positive?
      rescue ArgumentError
        false
      end

      def http_url?
        uri = URI.parse(url.to_s)
        uri.is_a?(URI::HTTP) && uri.host.present?
      rescue URI::InvalidURIError
        false
      end
  end

  Quote = Data.define(:price, :currency, :low, :high, :confidence, :matched, :reason, :samples, :note) do
    def self.from_hash(hash)
      hash = hash.to_h.symbolize_keys
      samples = Array(hash[:samples]).filter_map { |sample| Sample.from_hash(sample) }.select(&:complete?)
      new(
        price: hash[:price],
        currency: hash[:currency].to_s,
        low: hash[:low],
        high: hash[:high],
        confidence: hash[:confidence].to_s.presence,
        matched: hash[:matched] == true,
        reason: hash[:reason].to_s.strip.presence,
        samples: samples,
        note: hash[:note].to_s.strip.presence
      )
    end

    def acceptable?
      matched && currency == "CNY" && positive?(price) && samples.any?
    end

    def rejection_code
      return reason if reason.present?

      matched ? "insufficient_sample" : "model_mismatch"
    end

    private
      def positive?(value)
        BigDecimal(value.to_s).positive?
      rescue ArgumentError
        false
      end
  end

  # The provider class for a registered used-price key, so eligibility can be
  # checked without building an instance or needing an API key. A Concern's
  # class_methods are mixed into includers, not onto this module.
  def self.provider_class(key)
    return nil unless Provider::Registry.for_concept(:used_prices).provider_keys.map(&:to_s).include?(key.to_s)

    "Provider::#{key.to_s.camelize}".safe_constantize
  end

  class_methods do
    def valuation_currency
      "CNY"
    end

    def supported_country
      "CN"
    end
  end

  def valuation_currency
    self.class.valuation_currency
  end
end
