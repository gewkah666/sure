require "test_helper"

class Balance::SameDayOpeningAnchorTest < ActiveSupport::TestCase
  include BalanceTestHelper

  setup do
    @family = families(:empty)
    Account::MarketDataImporter.any_instance.stubs(:import_all)
  end

  test "a non-cash account opened today keeps its anchor balance after a windowed sync" do
    account = create_anchored_account(balance: 3666, anchor_date: Date.current)

    Balance::Materializer.new(account, strategy: :forward).materialize_balances
    assert_equal 3666, account.reload.balance

    sync = account.syncs.create!(window_start_date: Date.current)
    sync.perform

    account.reload
    assert_equal 3666, account.balance.to_d
    today = account.balances.find_by(date: Date.current)
    assert_not_nil today, "today's balance row must survive the sync"
    assert_equal 3666, today.end_balance.to_d
  end

  test "a zero balance on the day before a same-day anchor does not wipe the anchor during an incremental sync" do
    account = create_anchored_account(balance: 3666, anchor_date: Date.current)
    Balance::Materializer.new(account, strategy: :forward).materialize_balances

    create_balance(account: account, date: Date.yesterday, balance: 0, cash_balance: 0)

    Balance::Materializer.new(account, strategy: :forward, window_start_date: Date.current).materialize_balances

    account.reload
    assert_equal 3666, account.balance.to_d
    today = account.balances.find_by(date: Date.current)
    assert_not_nil today, "today's balance row must survive the incremental sync"
    assert_equal 3666, today.end_balance.to_d
  end

  # Shanghai is still on the 10th while UTC is on the 9th. A sync running on
  # the earlier clock used to treat the anchor as future, write the 9th as
  # zero, and delete the 10th.
  test "a sync still on the previous calendar day keeps a non-cash anchor dated the next day" do
    anchor_date = Date.new(2026, 12, 10)
    account = nil

    Time.use_zone("Asia/Shanghai") do
      travel_to Time.find_zone("Asia/Shanghai").local(2026, 12, 10, 0, 30) do
        assert_equal anchor_date, Date.current
        account = create_anchored_account(balance: 3666, anchor_date: Date.current)
        Balance::Materializer.new(account, strategy: :forward).materialize_balances
        assert_equal 3666, account.reload.balance.to_d
      end
    end

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 9, 16, 30) do
        assert_equal Date.new(2026, 12, 9), Date.current
        sync = account.syncs.create!(window_start_date: Date.current)
        sync.perform
      end
    end

    account.reload
    assert_equal 3666, account.balance.to_d
    anchored = account.balances.find_by(date: anchor_date)
    assert_not_nil anchored, "the anchor day's row must survive the earlier clock"
    assert_equal 3666, anchored.end_balance.to_d
  end

  test "a valuation recorded on the next calendar day still sets an other asset's current value" do
    account = nil

    Time.use_zone("Asia/Shanghai") do
      travel_to Time.find_zone("Asia/Shanghai").local(2026, 12, 10, 0, 30) do
        account = @family.accounts.create_and_sync(
          {
            name: "Xiaomi 14",
            balance: 3666,
            currency: "USD",
            accountable_type: "OtherAsset",
            accountable_attributes: {
              subtype: "digital_electronics",
              initial_balance: 3666,
              purchase_date: Date.current
            }
          },
          skip_initial_sync: true
        )
      end
    end

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 9, 16, 30) do
        sync = account.syncs.create!(window_start_date: Date.current)
        sync.perform
      end
    end

    account.reload
    assert_equal 3666, account.balance.to_d
    assert_equal 0, account.opening_anchor_balance
    assert_equal 3666, account.other_asset.purchase_price.amount
    assert_equal Date.new(2026, 12, 10), account.other_asset.purchase_date
    valued = account.balances.find_by(date: Date.new(2026, 12, 10))
    assert_not_nil valued
    assert_equal 3666, valued.end_balance.to_d
  end

  test "an opening anchor two days out does not become the current balance" do
    account = create_anchored_account(balance: 3666, anchor_date: Date.current + 2.days)

    Balance::Materializer.new(account, strategy: :forward).materialize_balances

    assert_equal 0, account.reload.balance.to_d
    assert_nil account.balances.find_by(date: Date.current + 2.days)
  end

  test "creating an other asset valued today keeps that value after the creation sync" do
    account = @family.accounts.create_and_sync(
      {
        name: "Xiaomi 14",
        balance: 3666,
        currency: "USD",
        accountable_type: "OtherAsset",
        accountable_attributes: {
          subtype: "digital_electronics",
          initial_balance: 3666,
          purchase_date: Date.current
        }
      }
    )

    account.syncs.pending.each(&:perform)

    account.reload
    assert_equal 3666, account.balance.to_d
    today = account.balances.find_by(date: Date.current)
    assert_not_nil today
    assert_equal 3666, today.end_balance.to_d
    assert_equal 3666, account.other_asset.purchase_price.amount
    assert_equal 0, account.opening_anchor_balance
  end

  private
    def create_anchored_account(balance:, anchor_date:)
      account = @family.accounts.create!(
        name: "Camera",
        balance: balance,
        cash_balance: 0,
        currency: "USD",
        accountable: OtherAsset.new(subtype: "cameras_lenses")
      )
      account.entries.create!(
        name: "Opening Balance",
        date: anchor_date,
        amount: balance,
        currency: "USD",
        entryable: Valuation.new(kind: "opening_anchor")
      )
      account
    end
end
