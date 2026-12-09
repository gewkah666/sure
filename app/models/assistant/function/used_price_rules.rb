# frozen_string_literal: true

# Shared checks for a mainland China used-price write. A holding uses them
# before record_valuation stores a reconciliation. A wishlist quote uses them
# before it stores a quote row. Neither path accepts depreciation or a price
# with no complete listing.
module Assistant::Function::UsedPriceRules
  DEPRECIATION = /depreciat|折旧/i

  private
    def used_price_citation_error(citation)
      if citation.raw.match?(DEPRECIATION)
        return error(
          "depreciation_forbidden",
          "A used price cannot be derived by depreciation. Nothing was written."
        )
      end

      if citation.proxy?
        return error(
          "insufficient_evidence",
          "A grade C result means the listings are not enough to price this item. " \
          "It is not a buy recommendation, and nothing was written."
        )
      end

      return if citation.estimated? && citation.grade == "B"

      error(
        "used_price_citation",
        "A sample-derived price must be cited as estimated grade B. " \
        "Example: \"estimated: Xianyu, Seiko SARB033, https://example.com/listing, 2026-12-01 (grade: B)\". " \
        "Nothing was written."
      )
    end

    def complete_used_price_samples(value)
      unless value.is_a?(Array)
        return [ [], error("missing_samples", "samples must be a list of listings. Nothing was written.") ]
      end

      complete = Provider::UsedPriceConcept::Sample.complete_list(value)
      return [ complete, nil ] if complete.any?

      [
        [],
        error(
          "missing_samples",
          "A mainland China used price needs at least one listing with a platform, title, " \
          "positive CNY price, an observation date on or before today, and an http or https URL. " \
          "Nothing was written."
        )
      ]
    end

    def used_price_confidence(value)
      text = value.to_s
      %w[low medium high].include?(text) ? text : nil
    end

    def used_price_amount(value)
      return nil if value.nil? || value.to_s.strip.empty?

      decimal = BigDecimal(value.to_s)
      decimal.positive? ? decimal : nil
    rescue ArgumentError, TypeError
      nil
    end
end
