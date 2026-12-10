# Requester for :quote_used_price. Writes a current market value only when the
# answer has a checkable mainland China sample. The purchase price is the opening
# anchor and is left alone.
class OtherAsset::UsedPriceSync
  include Ai::Requester
  ai_feature :quote_used_price

  # Wishlist lookups share the quote_used_price feature, prompt and schema; the
  # run's `kind` sends them to their own requester.
  def self.from_ai_job(window:, family_id:, kind: nil)
    family = Family.find(family_id)
    return WishlistItem::QuoteSync.new(family, window:) if kind.to_s == "wishlist"

    new(family, window:)
  end

  def initialize(family, window: nil)
    @family = family
    @window = window
  end

  def ai_generation
    rows = quoted_assets
    return if rows.empty?

    Ai::Generations::QuoteUsedPrice.new(items: rows.map(&:used_price_prompt_item), family: @family)
  end

  def apply_ai(result)
    quotes = Array(result.value[:quotes]).index_by { _1[:asset_id].to_s }
    updated = 0

    quoted_assets.each do |asset|
      next unless asset.eligible_for_used_price?

      payload = quotes[asset.id.to_s]
      if payload.nil?
        asset.record_valuation_failure!("insufficient_sample", source: self.class.name)
        next
      end

      quote = Provider::UsedPriceConcept::Quote.from_hash(payload)
      if quote.acceptable?
        updated += 1 if asset.apply_used_price!(quote)
      else
        asset.record_valuation_failure!(quote.rejection_code, source: self.class.name)
      end
    end

    updated
  end

  def ai_failed(error)
    (quoted_assets.presence || OtherAsset.where(id: @window&.examined_ids)).each do |asset|
      next unless asset.eligible_for_used_price?

      asset.record_valuation_failure!(
        "request_failed",
        message: error.message.to_s.truncate(500),
        source: self.class.name
      )
    end
  end

  def ai_correlation_id = "family:#{@family.id}:quote_used_price"

  private
    def quoted_assets
      @quoted_assets ||= load_quoted_assets
    end

    def load_quoted_assets
      scope = OtherAsset.quoting.where(accounts: { family_id: @family.id })
      return scope.to_a unless @window

      ids = @window.take_matching { |chunk| scope.where(id: chunk).pluck(:id) }
      return [] if ids.empty?

      scope.where(id: ids).in_order_of(:id, ids).to_a
    end
end
