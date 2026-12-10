require "test_helper"

class SyncOtherAssetValuationsJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @family = families(:dylan_family)
  end

  test "an item that is not opted in is left to manual value changes" do
    account = create_asset
    Ai::GenerationRun.expects(:enqueue).never

    account.set_current_balance(8_100)
    SyncOtherAssetValuationsJob.perform_now

    assert_equal 8_100, account.reload.balance
    assert_nil account.other_asset.valuation_last_error
  end

  test "a new CNY account in mainland China can opt in as it is created" do
    account = create_asset(auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek")

    assert account.other_asset.auto_valuation_enabled?
  end

  test "a CNY account outside mainland China cannot opt in" do
    account = create_asset

    assert_not account.other_asset.update(auto_valuation_enabled: true, mainland_china: false, valuation_provider: "deepseek")
    assert account.other_asset.errors.added?(:auto_valuation_enabled, :requires_mainland_china)
  end

  test "a non-CNY account cannot opt in" do
    account = create_asset(currency: "USD")

    assert_not account.other_asset.update(auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek")
    assert account.other_asset.errors.added?(:auto_valuation_enabled, :requires_cny)
  end

  test "a new non-CNY account cannot opt in either" do
    error = assert_raises(ActiveRecord::RecordInvalid) do
      create_asset(currency: "USD", auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek")
    end

    assert_match(/CNY/, error.message)
  end

  test "the interval is 7 days unless set between 1 and 90" do
    account = create_asset
    asset = account.other_asset

    assert_equal 7, asset.valuation_interval_days
    assert asset.update(valuation_interval_days: 90)
    assert_not asset.update(valuation_interval_days: 0)
    assert_not asset.update(valuation_interval_days: 91)
  end

  test "the schedule prefers the item that succeeded least recently and skips items still inside their interval" do
    never = enable!(create_asset)
    older = enable!(create_asset)
    older.update_columns(valuation_last_synced_on: 10.days.ago.to_date)
    recent = enable!(create_asset)
    recent.update_columns(valuation_last_synced_on: Date.current)
    widened = enable!(create_asset, interval: 30)
    widened.update_columns(valuation_last_synced_on: 3.days.ago.to_date)
    shortened = enable!(create_asset, interval: 1)
    shortened.update_columns(valuation_last_synced_on: 3.days.ago.to_date)
    stub_used_price_provider
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).with(
      :quote_used_price,
      has_entries(family: @family, ids: [ never.id, older.id, shortened.id ])
    ).returns(true)

    SyncOtherAssetValuationsJob.perform_now
  end

  test "widening the interval makes the scheduled job wait" do
    asset = enable!(create_asset, interval: 30)
    asset.update_columns(valuation_last_synced_on: 3.days.ago.to_date)
    stub_used_price_provider
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).never

    SyncOtherAssetValuationsJob.perform_now
  end

  test "shortening the interval lets the scheduled job run, and a forced refresh ignores the interval" do
    asset = enable!(create_asset, interval: 1)
    asset.update_columns(valuation_last_synced_on: 3.days.ago.to_date)
    stub_used_price_provider
    use_ai_routes
    Ai::GenerationRun.expects(:enqueue).with(:quote_used_price, has_entries(ids: [ asset.id ])).returns(true)

    SyncOtherAssetValuationsJob.perform_now

    asset.update!(valuation_interval_days: 30)
    Ai::GenerationRun.expects(:enqueue).with(:quote_used_price, has_entries(ids: [ asset.id ])).returns(true)
    SyncOtherAssetValuationsJob.perform_now(other_asset_id: asset.id, force: true)
  end

  test "a missing compatible endpoint records the failure and does not change the value" do
    account = create_asset(balance: 8_000, initial_balance: 5_000)
    asset = enable!(account)
    registry = Provider::Registry.for_concept(:used_prices)
    registry.stubs(:get_provider).returns(nil)
    Provider::Registry.stubs(:for_concept).with(:used_prices).returns(registry)

    assert_difference -> { DebugLogEntry.where(account: account, category: "provider_sync_error").count }, 1 do
      SyncOtherAssetValuationsJob.perform_now
    end

    assert_equal 8_000, account.reload.balance
    assert_equal 0, account.opening_anchor_balance
    assert_equal 5_000, asset.reload.purchase_price.amount
    assert_equal "not_configured", asset.reload.valuation_last_error
    assert_nil asset.valuation_last_synced_on
  end

  test "a family that has not turned AI on is not quoted" do
    asset = enable!(create_asset)
    stub_used_price_provider
    use_ai_routes
    @family.users.where(role: %w[admin super_admin]).update_all(ai_enabled: false)
    Ai::GenerationRun.expects(:enqueue).never

    SyncOtherAssetValuationsJob.perform_now

    assert_equal "no_family_consent", asset.reload.valuation_last_error
  end

  test "a checkable sample updates the current value, stores the listing, and leaves the purchase price" do
    account = create_asset(balance: 8_000, initial_balance: 5_000)
    asset = enable!(account)
    stub_used_price_provider
    use_ai_routes
    requests = stub_ai(:quote_used_price) { |request| usable_quote(request, price: 4_200) }

    clear_enqueued_jobs
    perform_enqueued_jobs { SyncOtherAssetValuationsJob.perform_now }

    account.reload
    asset.reload
    assert_equal 4_200, account.balance
    assert_equal 0, account.opening_anchor_balance
    assert_equal Money.new(5_000, "CNY"), asset.purchase_price
    assert_equal Date.current, asset.valuation_last_synced_on
    assert_nil asset.valuation_last_error
    assert_equal "闲鱼", asset.valuation_samples.first["platform"]
    assert_equal "https://example.test/listing", asset.valuation_samples.first["url"]
    assert_includes requests.first.input, "Canon"
    assert_not_includes requests.first.input, "SECRET-SERIAL-9"
  end

  test "a quote without a checkable sample keeps the current value and shows the reason" do
    account = create_asset(balance: 8_000, initial_balance: 5_000)
    asset = enable!(account)
    stub_used_price_provider
    use_ai_routes
    stub_ai(:quote_used_price) { |request| unusable_quote(request) }

    clear_enqueued_jobs
    perform_enqueued_jobs { SyncOtherAssetValuationsJob.perform_now }

    account.reload
    asset.reload
    assert_equal 8_000, account.balance
    assert_equal 0, account.opening_anchor_balance
    assert_nil asset.valuation_last_synced_on
    assert_equal "No listing for this model", asset.valuation_last_error
    assert_equal "No listing for this model", asset.valuation_failure_message
    assert DebugLogEntry.where(account: account, category: "provider_sync_error").exists?
  end

  private
    def create_asset(currency: "CNY", balance: 8_000, initial_balance: nil, **asset_attributes)
      attributes = {
        subtype: "cameras_lenses", brand: "Canon", model: "R6", serial_number: "SECRET-SERIAL-9"
      }.merge(asset_attributes)
      attributes[:initial_balance] = initial_balance if initial_balance
      @family.accounts.create_and_sync(
        { name: "Camera #{SecureRandom.hex(4)}", balance: balance, currency: currency, accountable_type: "OtherAsset",
          accountable_attributes: attributes },
        opening_balance_date: 2.years.ago.to_date
      )
    end

    def enable!(account, interval: 7)
      account.other_asset.tap do |asset|
        asset.update!(
          auto_valuation_enabled: true,
          mainland_china: true,
          valuation_provider: "deepseek",
          valuation_interval_days: interval
        )
      end
    end

    def stub_used_price_provider
      registry = Provider::Registry.for_concept(:used_prices)
      registry.stubs(:get_provider).returns(Provider::Deepseek.new)
      Provider::Registry.stubs(:for_concept).with(:used_prices).returns(registry)
    end

    def usable_quote(request, price:)
      id = request.schema.dig(:properties, :quotes, :items, :properties, :asset_id, :enum).first
      {
        quotes: [ {
          asset_id: id, matched: true, price: price, currency: "CNY", low: 4_000, high: 4_500,
          confidence: "medium", reason: nil,
          samples: [ {
            platform: "闲鱼", title: "Canon R6", price: price, observed_on: Date.current.iso8601,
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
          confidence: nil, reason: "No listing for this model", samples: []
        } ]
      }
    end
end
