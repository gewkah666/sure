require "test_helper"

class OtherAssetPurchaseTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "a recorded purchase price stays put when the current value changes" do
    account = create_asset(balance: 8_000, initial_balance: 5_000, opening_balance_date: 1.year.ago.to_date)

    assert account.other_asset.purchase_recorded?
    assert_equal Money.new(5_000, "USD"), account.other_asset.purchase_price
    assert_equal 1.year.ago.to_date, account.display_purchase_date

    result = account.set_current_balance(9_000)
    assert result.success?, result.error

    account.reload
    assert_equal 9_000, account.balance
    assert_equal 5_000, account.opening_anchor_balance
    assert_equal 1.year.ago.to_date, account.opening_anchor_date
    assert_equal Money.new(4_000, "USD"), account.other_asset.trend.value
  end

  test "a blank purchase price is not filled from the current value and shows no gain" do
    account = create_asset(balance: 8_000)

    assert_not account.other_asset.purchase_recorded?
    assert_nil account.other_asset.purchase_price
    assert_nil account.other_asset.trend
    assert_nil account.display_purchase_price
  end

  test "editing the purchase price does not replace the current value" do
    account = create_asset(balance: 8_000)
    account.other_asset.update!(initial_balance: 4_000, purchase_date: 2.years.ago.to_date)

    account.reload
    assert_equal 4_000, account.opening_anchor_balance
    assert_equal 2.years.ago.to_date, account.opening_anchor_date
    assert_equal 8_000, account.balance
  end

  test "a purchase date on or after an existing valuation is rejected" do
    account = create_asset(balance: 8_000)
    account.entries.create!(
      name: "Manual value update", date: 1.month.ago.to_date, amount: 8_000, currency: "USD",
      entryable: Valuation.new(kind: "reconciliation")
    )

    assert_not account.other_asset.update(initial_balance: 4_000, purchase_date: Date.current)
    assert account.other_asset.errors.added?(:purchase_date, :must_precede_entries)
  end

  test "net worth counts the current value and not the purchase price again" do
    account = create_asset(balance: 8_000, initial_balance: 5_000, opening_balance_date: 1.year.ago.to_date)
    Rails.cache.clear

    row = BalanceSheet.new(@family, user: users(:family_admin))
                      .assets.account_groups.flat_map(&:accounts)
                      .find { |listed| listed.id == account.id }

    assert_equal account.balance, row.converted_balance
    assert_not_equal account.balance + account.opening_anchor_balance, row.converted_balance
  end

  private
    def create_asset(balance:, initial_balance: nil, opening_balance_date: 2.years.ago.to_date)
      attributes = { subtype: "watches", brand: "Seiko" }
      attributes[:initial_balance] = initial_balance if initial_balance
      @family.accounts.create_and_sync(
        { name: "Watch", balance: balance, currency: "USD", accountable_type: "OtherAsset", accountable_attributes: attributes },
        opening_balance_date: opening_balance_date
      )
    end
end
