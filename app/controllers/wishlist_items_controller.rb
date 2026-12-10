class WishlistItemsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_item, only: %i[show edit update pause resume abandon purchase complete_purchase]
  before_action :require_non_guest!, only: %i[new create edit update pause resume abandon purchase complete_purchase]

  def index
    @items = Current.family.wishlist_items
                     .includes(:quotes, :goal, :replacement_account, :user)
                     .order(created_at: :desc)
    @items_by_status = WishlistItem::STATUSES.index_with { |status| @items.select { |item| item.status == status } }
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("wishlist_items.index.title"), nil ]
    ]
  end

  def show
    @quotes = @item.quotes.order(observed_on: :desc, created_at: :desc)
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("wishlist_items.index.title"), wishlist_items_path ],
      [ @item.display_name, nil ]
    ]
  end

  def new
    @item = Current.family.wishlist_items.new(user: Current.user, intent: "want")
    set_form_options
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("wishlist_items.index.title"), wishlist_items_path ],
      [ t("wishlist_items.new.title"), nil ]
    ]
  end

  def create
    @item = Current.family.wishlist_items.new(item_params)
    @item.user = Current.user

    if @item.save
      redirect_to wishlist_item_path(@item), notice: t(".success")
    else
      set_form_options
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    set_form_options
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("wishlist_items.index.title"), wishlist_items_path ],
      [ @item.display_name, wishlist_item_path(@item) ],
      [ t("wishlist_items.edit.title"), nil ]
    ]
  end

  def update
    if @item.update(item_params)
      redirect_to wishlist_item_path(@item), notice: t(".success")
    else
      set_form_options
      render :edit, status: :unprocessable_entity
    end
  end

  def pause
    transition_to("pause", :pause!, t(".success"))
  end

  def resume
    transition_to("resume", :resume!, t(".success"))
  end

  def abandon
    transition_to("abandon", :abandon!, t(".success"))
  end

  def purchase
    unless @item.purchasable?
      redirect_to wishlist_item_path(@item), alert: t(".already_closed")
      return
    end

    @latest_quote = @item.latest_quote
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("wishlist_items.index.title"), wishlist_items_path ],
      [ @item.display_name, wishlist_item_path(@item) ],
      [ t("wishlist_items.purchase.title"), nil ]
    ]
  end

  def complete_purchase
    result = WishlistItem::Purchase.new(
      @item,
      paid_amount: params.dig(:purchase, :paid_amount),
      purchased_on: parse_purchase_date(params.dig(:purchase, :purchased_on)),
      owner: Current.user
    ).call

    if result.success?
      redirect_to account_path(result.account), notice: t(".success", name: result.account.name)
    else
      redirect_to wishlist_item_path(@item), alert: t("wishlist_items.purchase.errors.#{result.error}")
    end
  end

  private
    def set_item
      @item = Current.family.wishlist_items.find(params[:id])
    end

    def transition_to(action, method, notice)
      allowed = case action
      when "pause"   then @item.observing?
      when "resume"  then @item.paused?
      when "abandon" then @item.observing? || @item.paused?
      end

      unless allowed
        redirect_back_or_to wishlist_item_path(@item), alert: t(".not_allowed")
        return
      end

      @item.public_send(method)
      redirect_to wishlist_item_path(@item), notice: notice
    rescue ActiveRecord::RecordInvalid => e
      redirect_to wishlist_item_path(@item), alert: e.record.errors.full_messages.join(", ")
    end

    def parse_purchase_date(value)
      return Date.current if value.blank?

      Date.iso8601(value.to_s)
    rescue Date::Error, ArgumentError
      nil
    end

    def set_form_options
      @replacement_accounts = Current.user.accessible_accounts
                                     .where(accountable_type: "OtherAsset")
                                     .visible
                                     .order(:name)
      @goals = Current.family.goals.where(state: %w[active paused]).order(:name)
    end

    def item_params
      params.require(:wishlist_item).permit(
        :intent, :subtype, :brand, :model, :specs, :condition, :serial_number,
        :target_price, :cooling_off_days, :auto_quote_enabled, :quote_provider,
        :quote_interval_days, :replacement_account_id, :goal_id,
        { item_metadata: {} }
      )
    end
end
