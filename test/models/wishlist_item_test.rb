require "test_helper"

class WishlistItemTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @item = @family.wishlist_items.create!(user: users(:family_admin), subtype: "watches", brand: "Seiko", model: "SARB033")
  end

  test "defaults to observing, a 30 day cooling-off period and weekly quotes" do
    assert_equal "observing", @item.status
    assert_equal "want", @item.intent
    assert_equal 30, @item.cooling_off_days
    assert_equal 7, @item.quote_interval_days
    assert_equal WishlistItem::CURRENCY, "CNY"
    assert_equal WishlistItem::REGION, "CN"
    assert_not @item.auto_quote_enabled?
    assert @item.cooling_off_active?
  end

  test "only an observing item with automatic quoting on is quoted by the scheduler" do
    @item.update!(auto_quote_enabled: true, quote_provider: "deepseek")
    paused = @family.wishlist_items.create!(status: "paused", auto_quote_enabled: true, quote_provider: "deepseek")
    manual = @family.wishlist_items.create!(status: "observing", auto_quote_enabled: false)

    assert_includes WishlistItem.quoting, @item
    assert_not_includes WishlistItem.quoting, paused
    assert_not_includes WishlistItem.quoting, manual
  end

  test "automatic quoting needs a provider" do
    @item.auto_quote_enabled = true

    assert_not @item.valid?
    assert @item.errors.added?(:quote_provider, :blank)
  end

  test "a replacement points at a held Other Asset in the same family" do
    held = accounts(:other_asset)

    assert @item.update(intent: "replace", replacement_account: held)
    assert_equal held, @item.replacement_account

    depository = accounts(:depository)
    assert_not @item.update(intent: "replace", replacement_account: depository)

    other_family = families(:empty).accounts.create!(
      name: "Elsewhere", balance: 100, currency: "USD", accountable_type: "OtherAsset",
      accountable_attributes: { brand: "Other" }
    )
    assert_not @item.update(intent: "replace", replacement_account: other_family)
  end

  test "an intent other than replace cannot point at a replacement item" do
    @item.replacement_account = accounts(:other_asset)

    assert_not @item.valid?
    assert @item.errors.added?(:replacement_account, :not_allowed)
  end

  test "replace requires a replacement item" do
    @item.intent = "replace"

    assert_not @item.valid?
    assert @item.errors.added?(:replacement_account, :blank)
  end

  test "a goal must belong to the same family" do
    @item.goal = goals(:vacation_italy)
    assert @item.valid?

    other_goal = families(:empty).goals.build(name: "Elsewhere", target_amount: 100, currency: "USD")
    @item.goal = other_goal

    assert_not @item.valid?
    assert @item.errors.added?(:goal, :invalid)
  end

  test "linking a goal does not change the goal's progress" do
    goal = goals(:vacation_italy)
    before = [ goal.current_balance, goal.remaining_amount, goal.progress_percent ]

    @item.update!(goal: goal, target_price: 4_200)

    assert_equal before, [ goal.reload.current_balance, goal.remaining_amount, goal.progress_percent ]
  end

  test "a wishlist quote does not change net worth" do
    before = BalanceSheet.new(@family).net_worth

    @item.quotes.create!(
      price: 3_900,
      samples: [ { "platform" => "Xianyu", "price" => "3900.0" } ],
      observed_on: Date.current,
      source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{Date.current.iso8601} (grade: B)"
    )

    assert_equal before, BalanceSheet.new(@family).net_worth
  end

  test "a quote is a price history row, not a valuation or a balance change" do
    assert_no_difference [ "Account.count", "Entry.count", "Valuation.count" ] do
      @item.quotes.create!(
        price: 4_200,
        samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => "4200.0", "observed_on" => Date.current.iso8601, "url" => "https://example.test/listing" } ],
        observed_on: Date.current,
        source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{Date.current.iso8601} (grade: B)"
      )
    end

    assert_equal 4_200.to_d, @item.latest_quote_price
  end

  test "quote history orders by observation date" do
    older = @item.quotes.create!(price: 4_000, samples: [ { "platform" => "Xianyu" } ], observed_on: 2.weeks.ago.to_date, source: "older")
    newer = @item.quotes.create!(price: 3_800, samples: [ { "platform" => "Xianyu" } ], observed_on: Date.current, source: "newer")

    assert_equal newer, @item.latest_quote
    assert_equal [ newer.id, older.id ], @item.quotes.order(observed_on: :desc).ids
  end

  test "cooling off is measured from the day the item was added" do
    @item.update!(created_at: 31.days.ago)
    assert_equal @item.created_at.to_date + 30.days, @item.cooling_off_ends_on
    assert_not @item.reload.cooling_off_active?

    @item.update!(created_at: 2.days.ago)
    assert @item.reload.cooling_off_active?
    assert_equal 2, @item.days_observed
  end

  test "quote due follows the interval and a forced refresh ignores it from the job" do
    assert @item.quote_due?

    @item.update_columns(quote_last_synced_on: Date.current)
    assert_not @item.quote_due?

    @item.update_columns(quote_last_synced_on: 8.days.ago.to_date)
    assert @item.quote_due?
  end

  test "abandoning only changes the status" do
    assert_no_difference [ "Account.count", "Entry.count" ] do
      @item.abandon!
    end

    assert @item.reload.abandoned?
  end

  test "metadata is limited to the selected category's keys" do
    @item.update!(subtype: "cameras_lenses", item_metadata: { "mount" => "E-mount", "storage" => "1TB" })

    assert_equal({ "mount" => "E-mount" }, @item.reload.item_metadata)
  end
end
