require "test_helper"

class WishlistItem::PurchaseTest < ActiveSupport::TestCase
  setup do
    @user = users(:empty)
    @family = @user.family
    @family.update!(currency: "CNY")
    @item = @family.wishlist_items.create!(
      user: @user,
      subtype: "watches",
      brand: "Seiko",
      model: "SARB033",
      specs: "black dial",
      condition: "good",
      serial_number: "SN-123",
      item_metadata: { "case_size_mm" => "38" },
      created_at: 40.days.ago
    )
  end

  test "a paid amount becomes the new item's purchase price, not its current value" do
    result = purchase(paid_amount: "3200", purchased_on: 2.days.ago.to_date)

    assert result.success?, result.error
    account = result.account
    asset = account.other_asset

    assert account.other_asset?
    assert_equal 3_200.to_d, account.opening_anchor_balance
    assert_equal 2.days.ago.to_date, account.opening_anchor_date
    assert_equal Money.new(3_200, "CNY"), asset.purchase_price
    assert_equal 0, account.balance
    assert_equal "watches", asset.subtype
    assert_equal "Seiko", asset.brand
    assert_equal "SARB033", asset.model
    assert_equal "black dial", asset.specs
    assert_equal "good", asset.condition
    assert_equal "SN-123", asset.serial_number
    assert_equal({ "case_size_mm" => "38" }, asset.item_metadata)
    assert_equal "CNY", account.currency
  end

  test "purchasing closes the wishlist item and stops its automatic quoting" do
    @item.update!(auto_quote_enabled: true, quote_provider: "deepseek", quote_interval_days: 14)

    result = purchase(paid_amount: "3200")

    assert result.success?, result.error
    @item.reload
    assert @item.purchased?
    assert_equal result.account, @item.purchased_account
    assert_not @item.auto_quote_enabled?
    assert_not_includes WishlistItem.quoting, @item
  end

  test "the held item takes over the wishlist's quote settings" do
    @item.update!(auto_quote_enabled: true, quote_provider: "deepseek", quote_interval_days: 14)

    asset = purchase(paid_amount: "3200").account.other_asset

    assert asset.auto_valuation_enabled?
    assert asset.mainland_china?
    assert_equal "deepseek", asset.valuation_provider
    assert_equal 14, asset.valuation_interval_days
  end

  test "a blank amount uses the latest quote and notes the source" do
    quote = @item.quotes.create!(
      price: 2_800,
      samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => "2800.0", "observed_on" => 3.days.ago.to_date.iso8601, "url" => "https://example.test/listing" } ],
      observed_on: 3.days.ago.to_date,
      source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{(3.days.ago.to_date).iso8601} (grade: B)"
    )

    result = purchase(paid_amount: "")

    assert result.success?, result.error
    account = result.account
    assert_equal 2_800.to_d, account.opening_anchor_balance
    assert_includes account.notes, quote.observed_on.iso8601
    assert_includes account.notes, "2,800"
    assert_equal 0, account.balance
  end

  test "a blank amount without a quote is refused" do
    assert_no_difference "Account.count" do
      result = purchase(paid_amount: "")

      assert_not result.success?
      assert_equal :missing_purchase_price, result.error
    end

    assert @item.reload.observing?
  end

  test "an invalid amount is refused" do
    assert_no_difference "Account.count" do
      result = purchase(paid_amount: "not a number")

      assert_equal :invalid_purchase_price, result.error
    end
  end

  test "a future purchase date is refused" do
    assert_no_difference "Account.count" do
      result = purchase(paid_amount: "3200", purchased_on: Date.tomorrow)

      assert_equal :invalid_purchase_date, result.error
    end
  end

  test "a closed wishlist item cannot be purchased again" do
    @item.update!(status: "abandoned")

    assert_no_difference "Account.count" do
      result = purchase(paid_amount: "3200")

      assert_equal :not_purchasable, result.error
    end
  end

  test "net worth includes the held item only at its current value" do
    before = BalanceSheet.new(@family).net_worth

    result = purchase(paid_amount: "3200", purchased_on: 2.days.ago.to_date)

    assert result.success?, result.error
    assert_equal before, BalanceSheet.new(@family).net_worth

    result.account.set_current_balance(3_500)
    assert_equal before + 3_500, BalanceSheet.new(@family).net_worth
  end

  test "no transaction or budget entry is created" do
    assert_no_difference [ "Transaction.count", "Budget.count" ] do
      purchase(paid_amount: "3200")
    end
  end

  private
    def purchase(paid_amount:, purchased_on: Date.current)
      WishlistItem::Purchase.new(
        @item, paid_amount: paid_amount, purchased_on: purchased_on, owner: @user
      ).call
    end
end
