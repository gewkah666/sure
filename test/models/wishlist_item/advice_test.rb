require "test_helper"

class WishlistItem::AdviceTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @item = @family.wishlist_items.create!(
      user: users(:family_admin),
      subtype: "watches",
      brand: "Seiko",
      model: "SARB033",
      target_price: 4_000,
      created_at: 40.days.ago
    )
    @item.reload
    stub_surplus(30_000)
  end

  test "the cooling-off period wins even below the target price" do
    @item.update!(created_at: 2.days.ago)

    result = advice(price: 1_000)

    assert_equal "waiting", result.conclusion
    assert_equal 2, result.days_observed
  end

  test "a held replacement item is reported before any price comparison" do
    @item.update!(intent: "replace", replacement_account: accounts(:other_asset))

    result = advice(price: 1_000)

    assert_equal "already_owned", result.conclusion
    assert_equal accounts(:other_asset), result.held_account
  end

  test "a held item with the same category and brand is reported as owned" do
    held = @family.accounts.create!(
      name: "My Seiko", balance: 3_200, currency: "CNY",
      accountable: OtherAsset.new(subtype: "watches", brand: "seiko")
    )

    result = advice(price: 1_000)

    assert_equal "already_owned", result.conclusion
    assert_equal held, result.held_account
  end

  test "a price above the target is told to wait" do
    result = advice(price: 4_100)

    assert_equal "above_target", result.conclusion
  end

  test "a recent falling trend keeps the reader observing" do
    quote(5_000, 21.days.ago)
    quote(4_700, 14.days.ago)
    quote(4_400, 7.days.ago)

    result = advice(price: 3_900)

    assert_equal "falling", result.conclusion
  end

  test "a stable price below the target after cooling off is relatively suitable" do
    quote(4_200, 10.days.ago)

    result = advice(price: 3_900)

    assert_equal "suitable", result.conclusion
    assert_equal 0.13, result.price_to_surplus_ratio
    assert_nil result.goal_delay_days
  end

  test "without a target price the comparison is skipped and the price is just recorded" do
    @item.update!(target_price: nil)

    result = advice(price: 9_999)

    assert_equal "observing", result.conclusion
  end

  test "without a target price a falling trend is still reported" do
    @item.update!(target_price: nil)
    quote(5_000, 21.days.ago)
    quote(4_700, 14.days.ago)
    quote(4_400, 7.days.ago)

    assert_equal "falling", advice(price: 4_100).conclusion
  end

  test "the goal delay is only reported when a goal is linked" do
    assert_nil advice(price: 3_900).goal_delay_days

    @item.update!(goal: goals(:vacation_italy))

    assert_equal 12, advice(price: 3_900).goal_delay_days
  end

  test "no ratio is reported without a positive recent surplus" do
    stub_surplus(0)

    result = advice(price: 3_900)

    assert_nil result.price_to_surplus_ratio
    assert_nil result.goal_delay_days
  end

  test "a note that tells the reader to buy is discarded" do
    assert_nil WishlistItem::Advice.note_allowed?("建议立即购买，值得买")
    assert_nil WishlistItem::Advice.note_allowed?("You should buy this now")
    assert_equal "Two Xianyu listings, excellent condition", WishlistItem::Advice.note_allowed?("Two Xianyu listings, excellent condition")
    assert_nil WishlistItem::Advice.note_allowed?("")
  end

  private
    def advice(price:)
      WishlistItem::Advice.new(@item).call(price: price)
    end

    def quote(price, observed_on)
      @item.quotes.create!(
        price:,
        samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => price.to_s, "observed_on" => observed_on.to_date.iso8601, "url" => "https://example.test/listing" } ],
        observed_on: observed_on.to_date,
        source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{observed_on.to_date.iso8601} (grade: B)"
      )
    end

    def stub_surplus(amount)
      @family.update!(currency: "CNY")
      totals = IncomeStatement::ScopeTotals.new(
        transactions_count: 0,
        income_money: Money.new(amount, "CNY"),
        expense_money: Money.new(0, "CNY"),
        invested_money: Money.new(0, "CNY")
      )
      IncomeStatement.any_instance.stubs(:totals).returns(totals)
    end
end
