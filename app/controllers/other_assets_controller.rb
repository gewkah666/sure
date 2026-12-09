class OtherAssetsController < ApplicationController
  include AccountableResource
  include AiFeatureGuard

  # Re-declaring this filter replaces AccountableResource's edit/update callback.
  before_action :set_manageable_account, only: [ :edit, :update, :refresh_valuation ]
  before_action :require_preview_features!, only: :refresh_valuation
  requires_ai :quote_used_price, only: :refresh_valuation

  permitted_accountable_attributes(
    :id, :subtype, :brand, :model, :specs, :condition, :serial_number,
    :initial_balance, :initial_balance_shown, :purchase_date,
    :auto_valuation_enabled, :mainland_china, :valuation_provider, :valuation_interval_days,
    { item_metadata: {} }
  )

  def refresh_valuation
    asset = @account.other_asset
    unless asset.auto_valuation_enabled? && Provider::UsedPriceConcept.provider_class(asset.valuation_provider)
      redirect_back_or_to account_path(@account), alert: t(".not_enabled") and return
    end

    SyncOtherAssetValuationsJob.perform_later(other_asset_id: asset.id, force: true)
    redirect_back_or_to account_path(@account), notice: t(".queued")
  end
end
