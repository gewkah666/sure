# Requester for wishlist lookups on the shared :quote_used_price generation.
# A successful answer writes a WishlistQuote plus the program's advice; it never
# creates a valuation or changes an account balance. A failed answer writes no
# quote row and records why the item was not updated.
class WishlistItem::QuoteSync
  include Ai::Requester
  ai_feature :quote_used_price

  def self.from_ai_job(window:, family_id:)
    new(Family.find(family_id), window:)
  end

  def initialize(family, window: nil)
    @family = family
    @window = window
  end

  def ai_generation
    rows = quoted_items
    return if rows.empty?

    Ai::Generations::QuoteUsedPrice.new(items: rows.map(&:used_price_prompt_item), family: @family)
  end

  def apply_ai(result)
    quotes = Array(result.value[:quotes]).index_by { _1[:asset_id].to_s }
    updated = 0

    quoted_items.each do |item|
      next unless item.observing? && item.auto_quote_enabled?

      payload = quotes[item.id.to_s]
      if payload.nil?
        item.record_quote_failure!("insufficient_sample", source: self.class.name)
        next
      end

      quote = Provider::UsedPriceConcept::Quote.from_hash(payload)
      if quote.acceptable?
        advice = WishlistItem::Advice.new(item).call(price: quote.price)
        item.apply_wishlist_quote!(quote, advice)
        updated += 1
      else
        item.record_quote_failure!(quote.rejection_code, source: self.class.name)
      end
    end

    updated
  end

  def ai_failed(error)
    (quoted_items.presence || @family.wishlist_items.where(id: @window&.examined_ids)).each do |item|
      next unless item.observing? && item.auto_quote_enabled?

      item.record_quote_failure!(
        "request_failed",
        message: error.message.to_s.truncate(500),
        source: self.class.name
      )
    end
  end

  def ai_correlation_id = "family:#{@family.id}:quote_used_price"

  private
    def quoted_items
      @quoted_items ||= load_quoted_items
    end

    def load_quoted_items
      scope = WishlistItem.quoting.where(family_id: @family.id)
      return scope.to_a unless @window

      ids = @window.take_matching { |chunk| scope.where(id: chunk).pluck(:id) }
      return [] if ids.empty?

      scope.where(id: ids).in_order_of(:id, ids).to_a
    end
end
