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
    :immediate_valuation,
    { item_metadata: {} }
  )

  # Queues one forced used-price lookup right after creation when the form's
  # "value this item now" box was ticked. The lookup is asynchronous, so a
  # failure never blocks or rolls back the creation; it lands in
  # `valuation_last_error` and shows on the account's overview tab.
  def create
    immediate = ActiveModel::Type::Boolean.new.cast(params.dig(:account, :accountable_attributes, :immediate_valuation))
    super

    return unless immediate && @account&.persisted?

    asset = @account.other_asset
    return unless asset&.eligible_for_used_price?

    SyncOtherAssetValuationsJob.perform_later(other_asset_id: asset.id, force: true)
    flash[:notice] = [ flash[:notice], t(".immediate_valuation_queued") ].compact
  end

  def refresh_valuation
    asset = @account.other_asset
    unless asset.auto_valuation_enabled? && Provider::UsedPriceConcept.provider_class(asset.valuation_provider)
      redirect_back_or_to account_path(@account), alert: t(".not_enabled") and return
    end

    SyncOtherAssetValuationsJob.perform_later(other_asset_id: asset.id, force: true)
    redirect_back_or_to account_path(@account), notice: t(".queued")
  end
end
