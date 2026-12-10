require "test_helper"

class SyncWishlistQuotesJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    # Advice reads the family's recent surplus. Keep it at zero here so these
    # tests do not reach for an exchange rate provider.
    totals = IncomeStatement::ScopeTotals.new(
      transactions_count: 0,
      income_money: Money.new(0, @family.currency),
      expense_money: Money.new(0, @family.currency),
      invested_money: Money.new(0, @family.currency)
    )
    IncomeStatement.any_instance.stubs(:totals).returns(totals)
  end

  test "an item that is not opted in is left alone" do
    create_item(auto_quote_enabled: false, quote_provider: nil)
    Ai::GenerationRun.expects(:enqueue).never

    SyncWishlistQuotesJob.perform_now
  end

  test "a paused or abandoned item is not quoted" do
    create_item(status: "paused")
    create_item(status: "abandoned")
    Ai::GenerationRun.expects(:enqueue).never

    SyncWishlistQuotesJob.perform_now
  end

  test "the job waits for the item's interval and a forced refresh ignores it" do
    item = create_item
    item.update_columns(quote_last_synced_on: Date.current)
    stub_used_price_provider
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).never

    SyncWishlistQuotesJob.perform_now

    Ai::GenerationRun.expects(:enqueue).with(
      :quote_used_price, has_entries(family: @family, ids: [ item.id ], kind: "wishlist")
    ).returns(true)

    SyncWishlistQuotesJob.perform_now(wishlist_item_id: item.id, force: true)
  end

  test "never-quoted items come before items that succeeded recently" do
    never = create_item
    recent = create_item
    recent.update_columns(quote_last_synced_on: 10.days.ago.to_date)
    stub_used_price_provider
    use_ai_routes

    Ai::GenerationRun.expects(:enqueue).with(
      :quote_used_price, has_entries(ids: [ never.id, recent.id ], kind: "wishlist")
    ).returns(true)

    SyncWishlistQuotesJob.perform_now
  end

  test "a family without the preview feature is skipped" do
    create_item
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))
    stub_used_price_provider
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).never

    SyncWishlistQuotesJob.perform_now
  end

  test "a missing provider records the failure and does not enqueue" do
    item = create_item
    registry = Provider::Registry.for_concept(:used_prices)
    registry.stubs(:get_provider).returns(nil)
    Provider::Registry.stubs(:for_concept).with(:used_prices).returns(registry)
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).never

    assert_difference -> { DebugLogEntry.where(family: @family, category: "provider_sync_error").count }, 1 do
      SyncWishlistQuotesJob.perform_now
    end

    assert_equal "not_configured", item.reload.quote_last_error
    assert_nil item.quote_last_synced_on
  end

  test "a family that has not turned AI on is not quoted" do
    item = create_item
    stub_used_price_provider
    use_ai_routes
    @family.users.where(role: %w[admin super_admin]).update_all(ai_enabled: false)
    Ai::GenerationRun.expects(:enqueue).never

    SyncWishlistQuotesJob.perform_now

    assert_equal "no_family_consent", item.reload.quote_last_error
  end

  test "a checkable sample saves a quote with the program's conclusion and no valuation" do
    item = create_item(target_price: 5_000)
    stub_used_price_provider
    use_ai_routes
    requests = stub_ai(:quote_used_price) { |request| usable_quote(request, price: 4_900, note: "Two Xianyu listings") }

    clear_enqueued_jobs

    assert_no_difference [ "Account.count", "Entry.count", "Valuation.count" ] do
      assert_difference "WishlistQuote.count", 1 do
        perform_enqueued_jobs { SyncWishlistQuotesJob.perform_now }
      end
    end

    item.reload
    quote = item.quotes.last
    assert_equal Date.current, item.quote_last_synced_on
    assert_nil item.quote_last_error
    assert_equal 4_900.to_d, quote.price
    assert_equal "suitable", quote.conclusion
    assert_equal 40, quote.days_observed
    assert_equal "Two Xianyu listings", quote.explanation
    assert_equal "闲鱼", quote.samples.first["platform"]
    assert_includes requests.first.input, "Seiko"
  end

  test "a quote without a checkable sample saves no quote and records the reason" do
    item = create_item
    stub_used_price_provider
    use_ai_routes
    stub_ai(:quote_used_price) { |request| unusable_quote(request) }

    clear_enqueued_jobs

    assert_no_difference "WishlistQuote.count" do
      perform_enqueued_jobs { SyncWishlistQuotesJob.perform_now }
    end

    item.reload
    assert_nil item.quote_last_synced_on
    assert_equal "No listing for this model", item.quote_last_error
    assert item.quote_failure_message.present?
  end

  test "a model note that tells the reader to buy is discarded, not stored as guidance" do
    item = create_item
    stub_used_price_provider
    use_ai_routes
    stub_ai(:quote_used_price) { |request| usable_quote(request, price: 4_900, note: "建议立即购买") }

    clear_enqueued_jobs
    perform_enqueued_jobs { SyncWishlistQuotesJob.perform_now }

    quote = item.reload.quotes.last
    assert_equal "suitable", quote.conclusion
    assert_nil quote.explanation
  end

  private
    def create_item(**attributes)
      defaults = {
        user: @user,
        subtype: "watches",
        brand: "Seiko",
        model: "SARB033",
        target_price: 5_000,
        auto_quote_enabled: true,
        quote_provider: "deepseek",
        quote_interval_days: 7,
        created_at: 40.days.ago
      }
      @family.wishlist_items.create!(defaults.merge(attributes))
    end

    def stub_used_price_provider
      registry = Provider::Registry.for_concept(:used_prices)
      registry.stubs(:get_provider).returns(Provider::Deepseek.new)
      Provider::Registry.stubs(:for_concept).with(:used_prices).returns(registry)
    end

    def usable_quote(request, price:, note:)
      id = request.schema.dig(:properties, :quotes, :items, :properties, :asset_id, :enum).first
      {
        quotes: [ {
          asset_id: id, matched: true, price: price, currency: "CNY", low: price - 100, high: price + 100,
          confidence: "medium", reason: nil, note: note,
          samples: [ {
            platform: "闲鱼", title: "Seiko SARB033", price: price, observed_on: Date.current.iso8601,
            url: "https://example.test/listing"
          } ]
        } ]
      }
    end

    def unusable_quote(request)
      id = request.schema.dig(:properties, :quotes, :items, :properties, :asset_id, :enum).first
      {
        quotes: [ {
          asset_id: id, matched: false, price: nil, currency: "CNY", low: nil, high: nil,
          confidence: nil, reason: "No listing for this model", note: nil, samples: []
        } ]
      }
    end
end
