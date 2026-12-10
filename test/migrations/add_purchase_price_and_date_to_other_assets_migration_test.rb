# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261210130000_add_purchase_price_and_date_to_other_assets")

class AddPurchasePriceAndDateToOtherAssetsMigrationTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "moves a recorded purchase price out of the opening anchor" do
    account = create_old_asset(balance: 0, purchase_price: 5_000, purchased_on: 1.year.ago.to_date)

    run_data_migration

    asset = account.other_asset.reload
    assert asset.purchase_recorded?
    assert_equal 5_000, asset.purchase_price.amount
    assert_equal 1.year.ago.to_date, asset.purchase_date

    account.reload
    assert_equal 0, account.opening_anchor_balance
    assert_equal 2.years.ago.to_date, account.opening_anchor_date
  end

  test "a purchase-recorded item with a later valuation keeps that valuation" do
    account = create_old_asset(balance: 0, purchase_price: 5_000, purchased_on: 1.year.ago.to_date)
    account.create_reconciliation(balance: 6_000, date: 6.months.ago.to_date)

    run_data_migration

    account.reload
    assert_equal 5_000, account.other_asset.purchase_price.amount
    # The reconciliation is not the anchor, so it survives untouched.
    assert_equal 6_000, account.entries.balance_updates.first.amount
  end

  test "leaves an Other Asset without a recorded purchase price alone" do
    account = @family.accounts.create_and_sync(
      { name: "Plain asset", balance: 8_000, currency: "USD", accountable_type: "OtherAsset", accountable_attributes: { subtype: "watches" } },
      skip_initial_sync: true
    )
    anchor_id = account.valuations.opening_anchor.first.entry.id
    original_balance = account.valuations.opening_anchor.first.entry.amount

    run_data_migration

    account.reload
    assert_equal original_balance, account.valuations.opening_anchor.first.entry.amount
    assert_equal anchor_id, account.valuations.opening_anchor.first.entry.id
    assert_not account.other_asset.purchase_recorded?
  end

  test "does not touch Property or Vehicle anchors" do
    property = @family.accounts.create_and_sync(
      { name: "House", balance: 300_000, currency: "USD", accountable_type: "Property", accountable_attributes: { subtype: "single_family_home" } },
      opening_balance_date: 1.year.ago.to_date,
      skip_initial_sync: true
    )

    run_data_migration

    property.reload
    assert_equal 300_000, property.opening_anchor_balance
    assert_equal 1.year.ago.to_date, property.opening_anchor_date
  end

  private
    def create_old_asset(balance:, purchase_price:, purchased_on:)
      account = @family.accounts.create_and_sync(
        { name: "Watch", balance: balance, currency: "USD", accountable_type: "OtherAsset", accountable_attributes: { subtype: "watches" } },
        skip_initial_sync: true
      )

      # Simulate the pre-migration state: the purchase price lives on the
      # opening anchor, and only `purchase_recorded` marks it as a purchase.
      Account::OpeningBalanceManager.new(account).set_opening_balance(balance: purchase_price, date: purchased_on)
      account.other_asset.update_columns(purchase_recorded: true, purchase_price: nil, purchase_date: nil)
      account
    end

    def run_data_migration
      migration = AddPurchasePriceAndDateToOtherAssets.new
      ActiveRecord::Migration.suppress_messages { migration.send(:decouple_purchase_price_from_opening_anchor) }
    end
end
