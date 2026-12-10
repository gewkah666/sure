# Queues mainland China used-price lookups for observing wishlist items whose
# automatic quoting is on. Each item waits for its own interval (1 to 90 days,
# default 7) after its last successful quote; a forced refresh ignores the wait.
# A lookup without a checkable sample writes no quote row and leaves a reason on
# the item. A successful lookup writes a WishlistQuote and a program-decided
# conclusion; it never creates a valuation or changes an account balance.
class SyncWishlistQuotesJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform(wishlist_item_id: nil, force: false)
    registry = Provider::Registry.for_concept(:used_prices)
    providers = {}
    due = []

    items = WishlistItem.quoting.includes(:family)
                        .order(Arel.sql("quote_last_synced_on ASC NULLS FIRST"))
    items = items.where(id: wishlist_item_id) if wishlist_item_id.present?

    items.each do |item|
      family = item.family
      next unless family&.preview_features_enabled?

      provider_class = Provider::UsedPriceConcept.provider_class(item.quote_provider)
      unless provider_class
        item.record_quote_failure!("not_configured", source: self.class.name)
        next
      end

      next if !force && !item.quote_due?

      unless providers.key?(item.quote_provider)
        providers[item.quote_provider] = begin
          registry.get_provider(item.quote_provider)
        rescue Provider::Registry::Error
          nil
        end
      end

      unless providers[item.quote_provider]
        item.record_quote_failure!(
          "not_configured",
          message: "Skipping wishlist quote: #{item.quote_provider} is not configured",
          source: self.class.name
        )
        next
      end

      due << item
    rescue StandardError => e
      item.record_quote_failure!(
        "request_failed",
        message: "Error queueing wishlist quote: #{e.class} - #{e.message}",
        source: self.class.name
      )
    end

    due.group_by(&:family).each do |family, group|
      next if family.nil?

      availability = Ai.availability(:quote_used_price, family:)
      unless availability.available?
        group.each do |item|
          item.record_quote_failure!(availability.reason, message: availability.message_for(nil), source: self.class.name)
        end
        next
      end

      Ai::GenerationRun.enqueue(:quote_used_price, family:, ids: group.map(&:id), kind: "wishlist")
    end
  end
end
