# frozen_string_literal: true

class Api::V1::AccountsController < Api::V1::BaseController
  include Pagy::Backend

  # Ensure proper scope authorization for read access
  before_action :ensure_read_scope
  # The typed readers raise a 422 that the catch-all rescues below would turn
  # into a 500, so they run here.
  before_action :set_search
  before_action :ensure_write_scope, only: :create
  before_action :reject_guest_account_creation!, only: :create

  def index
    @per_page = safe_per_page_param

    @pagy, @accounts = pagy(
      accounts_scope.alphabetically,
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  rescue => e
    Rails.logger.error "AccountsController#index error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  def show
    unless valid_uuid?(params[:id])
      render json: {
        error: "not_found",
        message: "Account not found"
      }, status: :not_found
      return
    end

    @account = accounts_scope.find(params[:id])

    render :show
  rescue ActiveRecord::RecordNotFound
    render json: {
      error: "not_found",
      message: "Account not found"
    }, status: :not_found
  rescue => e
    Rails.logger.error "AccountsController#show error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  def create
    result = OtherAsset::Creator.new(current_resource_owner, account_params.to_h).call

    unless result.success?
      render_validation_error(result.error_messages.join(", "), result.error_messages)
      return
    end

    @account = result.account
    render :show, status: result.created ? :created : :ok
  rescue => e
    Rails.logger.error "AccountsController#create error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  private

    def set_search
      @search = Account::Search.new(
        current_resource_owner.family.accounts.accessible_by(current_resource_owner),
        filters: { include_disabled: boolean_filter_param(:include_disabled) }
      )
    end

    def accounts_scope
      @search.accounts_scope.includes(:accountable, account_providers: :provider)
    end

    def account_params
      params.require(:account).permit(
        :name, :subtype, :purchase_price, :purchase_date, :brand, :model,
        :specs, :condition, :serial_number, :mainland_china,
        :auto_valuation_enabled, :valuation_provider, :valuation_interval_days,
        :external_id,
        item_metadata: {}
      )
    end

    def ensure_write_scope
      authorize_scope!(:write)
    end

    def reject_guest_account_creation!
      return true unless current_resource_owner&.guest?

      render_json({ error: "forbidden", message: "Guests cannot create accounts" }, status: :forbidden)
      false
    end
end
