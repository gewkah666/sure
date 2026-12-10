# frozen_string_literal: true

class Assistant::Function::RecordWishlistQuote < Assistant::Function
  include Assistant::Function::UsedPriceRules

  class << self
    def name
      "record_wishlist_quote"
    end

    def description
      <<~INSTRUCTIONS
        Store a second-hand asking price for one observing wishlist item.

        The price is an observation, not a purchase and not advice to buy.
        This tool does not call `set_current_balance` and does not create a
        valuation. It does not change any account balance or a purchase price.

        Require at least one checkable mainland China listing in `samples`
        (platform, title, positive CNY price, YYYY-MM-DD on or before today,
        and an http or https URL). Cite it as estimated grade B. A grade C
        result means the listings are not enough: say so, do not describe it
        as a buy recommendation, and do not call this tool. Do not invent a
        price by depreciation. A call with no complete listing is rejected.

        Only an observing item accepts a quote. Guests cannot write one.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[wishlist_item_id price source samples],
      properties: {
        wishlist_item_id: {
          type: "string",
          description: "UUID of an observing wishlist item in this family."
        },
        price: {
          type: "number",
          description: "Suggested asking price in CNY, derived from the listings. Must be positive."
        },
        observed_on: {
          type: "string",
          description: "YYYY-MM-DD the price was observed. Defaults to today. Not a future date."
        },
        source: {
          type: "string",
          description: "Citation for the listings. A usable quote is estimated grade B."
        },
        samples: {
          type: "array",
          description: "At least one complete listing. Each needs platform, title, price, observed_on, and an http or https url.",
          items: {
            type: "object",
            properties: {
              platform: { type: "string" },
              title: { type: "string" },
              price: { type: "number" },
              observed_on: { type: "string" },
              url: { type: "string" }
            }
          }
        },
        confidence: {
          type: "string",
          enum: %w[low medium high],
          description: "Optional confidence in the suggested price."
        },
        price_low: {
          type: "number",
          description: "Optional low end of the CNY range."
        },
        price_high: {
          type: "number",
          description: "Optional high end of the CNY range."
        },
        sampling_note: {
          type: "string",
          description: "Optional short note on how the listings were selected, such as the platform and condition filter."
        }
      }
    )
  end

  def call(params = {})
    return error("guest_cannot_write", "A guest can read the wishlist but cannot store a quote.") if user.guest?

    citation = Provenance::Citation.parse!(params["source"])
    price = used_price_amount(params["price"])
    return error("invalid_amount", "price must be a positive number in CNY. Nothing was written.") unless price

    observed_on = observed_on_from(params["observed_on"])
    return error("invalid_date", "observed_on must be an ISO 8601 date on or before today.") unless observed_on

    item = observing_item(params["wishlist_item_id"])
    return item if item.is_a?(Hash)

    citation_error = used_price_citation_error(citation)
    return citation_error if citation_error

    samples, sample_error = complete_used_price_samples(params["samples"])
    return sample_error if sample_error

    advice = WishlistItem::Advice.new(item).call(price: price, observed_on: observed_on)
    note = WishlistItem::Advice.note_allowed?(params["sampling_note"])

    quote = item.quotes.create!(
      price: price,
      price_low: used_price_amount(params["price_low"]),
      price_high: used_price_amount(params["price_high"]),
      confidence: used_price_confidence(params["confidence"]),
      samples: samples.map(&:as_stored),
      observed_on: observed_on,
      source: citation.to_s,
      sampling_note: note,
      explanation: note,
      conclusion: advice.conclusion,
      days_observed: advice.days_observed,
      price_to_surplus_ratio: advice.price_to_surplus_ratio,
      goal_delay_days: advice.goal_delay_days
    )
    if item.quote_last_synced_on.blank? || observed_on > item.quote_last_synced_on
      item.update!(quote_last_synced_on: observed_on, quote_last_error: nil)
    end

    {
      success: true,
      quote_id: quote.id,
      wishlist_item_id: item.id,
      price: quote.price.to_s("F"),
      currency: "CNY",
      observed_on: quote.observed_on.iso8601,
      provenance: citation.to_h,
      conclusion: quote.conclusion,
      message: "Stored a CNY #{quote.price.to_s("F")} wishlist quote. No account balance or valuation was changed."
    }
  rescue Provenance::Citation::InvalidError => e
    error(
      "invalid_source_citation",
      "#{e.message}. Every quote must cite its listings, in the grammar: #{Provenance::Citation.grammar}."
    )
  end

  private
    def observing_item(raw_id)
      item_id = raw_id.to_s
      return error("invalid_wishlist_item_id", "wishlist_item_id must be a UUID.") unless valid_uuid?(item_id)

      item = family.wishlist_items.find_by(id: item_id)
      return error("wishlist_item_not_found", "No wishlist item with that ID is in this family.") unless item
      return item if item.status == "observing"

      error("wishlist_item_not_observing", "Only an observing wishlist item accepts a quote. Nothing was written.")
    end

    def observed_on_from(value)
      date = value.present? ? Date.iso8601(value.to_s) : Date.current
      date if date <= Date.current
    rescue Date::Error, ArgumentError
      nil
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end
