# frozen_string_literal: true

class Assistant::Function::GetWishlistItems < Assistant::Function
  class << self
    def name
      "get_wishlist_items"
    end

    def description
      <<~INSTRUCTIONS
        List wishlist items the family is still observing. A wishlist item is
        something they might buy. It is not an account, it is not part of net
        worth, and it has no balance.

        Only status `observing` is returned. Region is mainland China and the
        currency is CNY. Use `record_wishlist_quote` to store a price from a
        checkable second-hand listing. Do not call `record_valuation` or
        `set_current_balance` for these items.

        Each item includes category, brand, model, specs, condition, and
        details. A serial number, when present, identifies the item. Do not
        put it into a public search or a citation.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(required: [], properties: {})
  end

  def call(_params = {})
    items = family.wishlist_items.observing.includes(:quotes).order(:created_at)

    {
      region: "CN",
      currency: "CNY",
      items: items.map { |item| item_payload(item) }
    }
  end

  private
    def item_payload(item)
      latest = item.latest_quote
      {
        id: item.id,
        status: item.status,
        category: item.subtype,
        brand: item.brand,
        model: item.model,
        specs: item.specs,
        condition: item.condition,
        serial_number: item.serial_number,
        details: item.item_metadata || {},
        quote_count: item.quotes.size,
        latest_quote: (quote_payload(latest) if latest)
      }
    end

    def quote_payload(quote)
      {
        id: quote.id,
        price: quote.price.to_s("F"),
        currency: "CNY",
        observed_on: quote.observed_on.iso8601,
        confidence: quote.confidence,
        source: quote.source
      }
    end
end
