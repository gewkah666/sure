# Closes a wishlist item by creating the held Other Asset it became.
#
# The amount actually paid, or the latest wishlist quote when no amount is
# given, becomes the new account's purchase price, a historical record on the
# accountable. The current value is not written from that figure: the account
# starts at zero and later appraisals update it. No transaction, budget entry,
# or automatic purchase is created.
class WishlistItem::Purchase
  Result = Data.define(:success?, :account, :error) do
    def self.success(account) = new(success?: true, account:, error: nil)
    def self.failure(error) = new(success?: false, account: nil, error:)
  end

  def initialize(item, paid_amount: nil, purchased_on: Date.current, owner: nil)
    @item = item
    @paid_amount = paid_amount
    @purchased_on = purchased_on
    @owner = owner
  end

  def call
    return Result.failure(:not_purchasable) unless item.purchasable?
    return Result.failure(:invalid_purchase_date) unless valid_date?

    price = purchase_price
    return Result.failure(:invalid_purchase_price) if price == :invalid
    return Result.failure(:missing_purchase_price) if price.nil? || price <= 0

    account = nil
    item.transaction do
      account = item.family.accounts.create_and_sync(
        account_attributes(price),
        opening_balance_date: purchased_on,
        skip_initial_sync: true
      )
      item.update!(
        status: "purchased",
        auto_quote_enabled: false,
        quote_last_error: nil,
        purchased_account: account
      )
    end
    Result.success(account)
  rescue ActiveRecord::RecordInvalid
    Result.failure(:purchase_failed)
  end

  private
    attr_reader :item, :paid_amount, :purchased_on, :owner

    def valid_date?
      purchased_on.is_a?(Date) &&
        purchased_on <= Date.current &&
        purchased_on >= Entry.min_supported_date
    end

    # Returns a BigDecimal, :invalid for a malformed amount, or nil when no
    # amount was given and the item has no quote to fall back on.
    def purchase_price
      paid = paid_amount.to_s.strip
      return quoted_price if paid.blank?

      BigDecimal(paid).then { |price| price.positive? ? price : :invalid }
    rescue ArgumentError, TypeError
      :invalid
    end

    def quoted_price
      item.latest_quote&.price&.to_d
    end

    def account_attributes(price)
      {
        name: item.display_name,
        balance: 0,
        currency: WishlistItem::CURRENCY,
        accountable_type: "OtherAsset",
        owner: owner || item.user,
        notes: source_note,
        accountable_attributes: {
          subtype: item.subtype,
          brand: item.brand,
          model: item.model,
          specs: item.specs,
          condition: item.condition,
          serial_number: item.serial_number,
          item_metadata: item.item_metadata,
          initial_balance: price,
          purchase_date: purchased_on,
          mainland_china: true,
          auto_valuation_enabled: item.auto_quote_enabled?,
          valuation_provider: item.quote_provider.presence || WishlistItem::PROVIDERS.first,
          valuation_interval_days: item.quote_interval_days
        }
      }
    end

    # When no amount was paid, the purchase price comes from the last quote;
    # the account note says so.
    def source_note
      return if paid_amount.to_s.strip.present?

      quote = item.latest_quote
      return unless quote

      I18n.t(
        "wishlist_items.purchase.price_source_note",
        date: quote.observed_on.iso8601,
        price: Money.new(quote.price, WishlistItem::CURRENCY).format
      )
    end
end
