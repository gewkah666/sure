require "test_helper"

class PortfolioPurchasePriceTest < ActiveSupport::TestCase
  setup do
    @account = families(:dylan_family).accounts.create!(
      name: "Empty brokerage", balance: 10_000, currency: "USD",
      accountable: Investment.new(subtype: "brokerage")
    )
    @security = securities(:aapl)
  end

  test "without trades the whole-account purchase price is shown and is not the market value" do
    @account.investment.update!(account_purchase_price: 6_000, account_purchased_on: 1.year.ago.to_date)

    assert_equal Money.new(6_000, "USD"), @account.investment.purchase_price
    assert_equal 1.year.ago.to_date, @account.investment.purchase_date
    assert_equal 10_000, @account.balance

    @account.set_current_balance(11_000)
    @account.reload
    assert_equal 11_000, @account.balance
    assert_equal Money.new(6_000, "USD"), @account.investment.reload.purchase_price
  end

  test "a purchase date after an existing valuation is rejected" do
    @account.entries.create!(
      name: "Opening account value", date: 1.month.ago.to_date, amount: 10_000, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )

    assert_not @account.investment.update(account_purchase_price: 6_000, account_purchased_on: Date.current)
    assert @account.investment.errors.added?(:account_purchased_on, :must_precede_entries)
  end

  test "trades replace the whole-account price and a market update leaves the cost total" do
    @account.investment.update!(account_purchase_price: 1, account_purchased_on: 2.years.ago.to_date)
    @account.entries.create!(
      name: "Buy AAPL", date: 1.month.ago.to_date, amount: 1_000, currency: "USD",
      entryable: Trade.new(security: @security, qty: 10, price: 100, currency: "USD", investment_activity_label: "Buy")
    )
    holding = @account.holdings.create!(
      security: @security, date: Date.current, qty: 10, price: 120, amount: 1_200, currency: "USD",
      cost_basis: 100, cost_basis_source: "calculated"
    )

    assert_equal Money.new(1_000, "USD"), @account.investment.purchase_price

    holding.update!(price: 200, amount: 2_000)
    @account.update!(balance: 12_000)

    assert_equal 100, holding.reload.cost_basis
    assert_equal Money.new(1_000, "USD"), @account.investment.reload.purchase_price
    assert_equal 12_000, @account.balance
  end

  test "crypto without trades uses its own whole-account price" do
    crypto = families(:dylan_family).accounts.create!(
      name: "Wallet", balance: 400, currency: "USD",
      accountable: Crypto.new(subtype: "wallet", account_purchase_price: 250, account_purchased_on: 1.year.ago.to_date)
    )

    assert_equal Money.new(250, "USD"), crypto.crypto.purchase_price
    assert_equal Money.new(150, "USD"), crypto.display_purchase_trend.value
    assert_equal 400, crypto.balance
  end
end
