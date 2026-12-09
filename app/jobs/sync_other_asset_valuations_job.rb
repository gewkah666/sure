# Queues mainland China used-price lookups for Other Assets that opted in.
#
# Runs daily. Each item waits for its own interval (1 to 90 days, default 7)
# after its last successful quote. A forced refresh of one item ignores that
# wait. Items that have never succeeded are first. The model call itself is the
# quote_used_price generation, on the OpenAI-compatible endpoint already
# configured for the instance. A lookup without a checkable sample does not
# change the current value.
class SyncOtherAssetValuationsJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform(other_asset_id: nil, force: false)
    registry = Provider::Registry.for_concept(:used_prices)
    providers = {}
    due = []

    assets = OtherAsset.where(auto_valuation_enabled: true).where.not(valuation_provider: nil)
                       .includes(account: :family)
                       .order(Arel.sql("valuation_last_synced_on ASC NULLS FIRST"))
    assets = assets.where(id: other_asset_id) if other_asset_id.present?

    assets.each do |asset|
      account = asset.account
      next unless account&.active?

      provider_class = Provider::UsedPriceConcept.provider_class(asset.valuation_provider)
      unless provider_class
        asset.record_valuation_failure!("not_configured", source: self.class.name)
        next
      end

      next if !force && !asset.valuation_due?

      unless asset.mainland_china?
        asset.record_valuation_failure!("outside_mainland", source: self.class.name)
        next
      end

      unless account.currency == provider_class.valuation_currency
        asset.record_valuation_failure!("currency_mismatch", source: self.class.name)
        next
      end

      unless providers.key?(asset.valuation_provider)
        providers[asset.valuation_provider] = begin
          registry.get_provider(asset.valuation_provider)
        rescue Provider::Registry::Error
          nil
        end
      end

      unless providers[asset.valuation_provider]
        asset.record_valuation_failure!(
          "not_configured",
          message: "Skipping used price lookup: #{asset.valuation_provider} is not configured",
          source: self.class.name
        )
        next
      end

      due << asset
    rescue StandardError => e
      asset.record_valuation_failure!(
        "request_failed",
        message: "Error queueing used price lookup: #{e.class} - #{e.message}",
        source: self.class.name
      )
    end

    due.group_by { |asset| asset.account.family }.each do |family, group|
      next if family.nil?

      availability = Ai.availability(:quote_used_price, family: family)
      unless availability.available?
        group.each do |asset|
          asset.record_valuation_failure!(availability.reason, message: availability.message_for(nil), source: self.class.name)
        end
        next
      end

      Ai::GenerationRun.enqueue(:quote_used_price, family: family, ids: group.map(&:id))
    end
  end
end
