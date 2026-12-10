require "test_helper"

class OtherAssetPurchaseTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "a recorded purchase price is a historical record, not the current value" do
    account = create_asset(balance: 8_000, initial_balance: 5_000, purchase_date: 1.year.ago.to_date)

    asset = account.other_asset
    assert asset.purchase_recorded?
    assert_equal Money.new(5_000, "USD"), asset.purchase_price
    assert_equal 1.year.ago.to_date, asset.purchase_date
    assert_equal 0, account.opening_anchor_balance
    assert_equal 8_000, account.balance
  end

  test "a purchase price alone leaves the item unvalued" do
    account = create_asset(balance: 0, initial_balance: 5_000, purchase_date: 1.year.ago.to_date)

    asset = account.other_asset
    assert asset.unvalued?
    assert_not asset.valued?
    assert_nil asset.trend
    assert_equal 0, account.balance
    assert account.unvalued_other_asset?
  end

  test "a real valuation makes the item valued and the trend compares to purchase price" do
    account = create_asset(balance: 0, initial_balance: 5_000, purchase_date: 1.year.ago.to_date)

    result = account.set_current_balance(9_000)
    assert result.success?, result.error

    account.reload
    asset = account.other_asset
    assert asset.valued?
    assert_not asset.unvalued?
    assert_equal 9_000, account.balance
    assert_equal Money.new(5_000, "USD"), asset.purchase_price
    assert_equal Money.new(4_000, "USD"), asset.trend.value
    assert_not account.unvalued_other_asset?
  end

  test "editing the purchase price does not replace the current value" do
    account = create_asset(balance: 8_000)
    account.other_asset.update!(initial_balance: 4_000, purchase_date: 2.years.ago.to_date)

    account.reload
    assert_equal 4_000, account.other_asset.purchase_price.amount
    assert_equal 2.years.ago.to_date, account.other_asset.purchase_date
    assert_equal 8_000, account.balance
    assert_equal 0, account.opening_anchor_balance
  end

  test "a blank purchase price is not filled from the current value and shows no gain" do
    account = create_asset(balance: 8_000)

    assert_not account.other_asset.purchase_recorded?
    assert_nil account.other_asset.purchase_price
    assert_nil account.other_asset.trend
    assert_nil account.display_purchase_price
  end

  test "a future-dated valuation does not make the item valued yet" do
    account = create_asset(balance: 0, initial_balance: 5_000, purchase_date: 1.year.ago.to_date)
    account.create_reconciliation(balance: 6_000, date: Date.tomorrow)

    account.reload
    assert account.other_asset.unvalued?
    assert_nil account.other_asset.trend
  end

  test "net worth counts the current value and not the purchase price" do
    account = create_asset(balance: 8_000, initial_balance: 5_000, purchase_date: 1.year.ago.to_date)
    Rails.cache.clear

    row = BalanceSheet.new(@family, user: users(:family_admin))
                      .assets.account_groups.flat_map(&:accounts)
                      .find { |listed| listed.id == account.id }

    assert_equal account.balance, row.converted_balance
    assert_not_equal account.balance + account.other_asset.purchase_price.amount, row.converted_balance
  end

  private
    def create_asset(balance:, initial_balance: nil, purchase_date: nil)
      attributes = { subtype: "watches", brand: "Seiko" }
      attributes[:initial_balance] = initial_balance if initial_balance
      attributes[:purchase_date] = purchase_date if purchase_date

      @family.accounts.create_and_sync(
        { name: "Watch", balance: balance, currency: "USD", accountable_type: "OtherAsset", accountable_attributes: attributes },
        skip_initial_sync: true
      )
    end
end
