require "test_helper"

class Assistant::Function::RecordValuationTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @account = accounts(:other_asset)
    @function = Assistant::Function::RecordValuation.new(@user)
    @source = "Appraisal report 2024-06-30 (grade: A)"
  end

  test "records a valuation and stores the citation on the entry" do
    result = nil

    assert_difference "@account.entries.valuations.count", 1 do
      result = @function.call(params)
    end

    assert result[:success]
    assert_not result[:replaced_existing]
    assert_equal "A", result[:provenance][:grade]

    entry = Entry.find(result[:entry_id])
    assert_equal @source, entry.notes
    assert_equal 1234.56.to_d, entry.amount
  end

  test "flags when an existing valuation on the same date is replaced" do
    @function.call(params)

    result = @function.call(params(amount: 2000))

    assert result[:success]
    assert result[:replaced_existing]
  end

  test "preserves a human note when replacing a valuation" do
    first = @function.call(params)
    Entry.find(first[:entry_id]).update!(notes: "Appraiser said the roof needs work")

    result = @function.call(params(amount: 2000))

    notes = Entry.find(result[:entry_id]).notes
    assert_includes notes, "Appraiser said the roof needs work"
    assert_includes notes, @source
  end

  test "re-recording with the same citation does not stack it" do
    @function.call(params)
    @function.call(params(amount: 2000))
    result = @function.call(params(amount: 3000))

    notes = Entry.find(result[:entry_id]).notes
    assert_equal @source, notes
  end

  test "appends a changed citation so the provenance trail survives" do
    first = @function.call(params)
    revised = "Revised appraisal 2024-07-15 (grade: A)"

    result = @function.call(params(source: revised))

    notes = Entry.find(result[:entry_id]).notes
    assert_includes notes, @source
    assert_includes notes, revised
    assert_equal first[:entry_id], result[:entry_id]
  end

  test "rejects a citation that does not follow the grammar" do
    result = @function.call(params(source: "estimated: pulled from a spreadsheet"))

    assert_not result[:success]
    assert_equal "invalid_source_citation", result[:error]
    assert_match(/reliability grade/, result[:message])
  end

  test "rejects a missing citation" do
    result = @function.call(params(source: ""))

    assert_not result[:success]
    assert_equal "invalid_source_citation", result[:error]
  end

  test "reports a failed reconciliation and creates no entry" do
    failure = OpenStruct.new(success?: false, error_message: "Balance is invalid")
    Account.any_instance.stubs(:create_reconciliation).returns(failure)

    result = nil
    assert_no_difference "@account.entries.valuations.count" do
      result = @function.call(params)
    end

    assert_not result[:success]
    assert_equal "valuation_failed", result[:error]
    assert_equal "Balance is invalid", result[:message]
  end

  test "rejects an unparseable date" do
    result = @function.call(params(date: "June 30th"))

    assert_not result[:success]
    assert_equal "invalid_date", result[:error]
  end

  test "rejects a non-numeric amount" do
    result = @function.call(params(amount: "a lot"))

    assert_not result[:success]
    assert_equal "invalid_amount", result[:error]
  end

  test "rejects an account the user cannot write to" do
    result = Assistant::Function::RecordValuation.new(users(:family_member)).call(params)

    assert_not result[:success]
    assert_equal "account_not_found", result[:error]
  end

  test "accepts an estimated citation carrying a grade" do
    result = @function.call(params(source: "estimated: linear interpolation over 2024-01 / 2024-12 anchors (grade: C)"))

    assert result[:success]
    assert result[:provenance][:estimated]
    assert_equal "C", result[:provenance][:grade]
  end

  test "a mainland CNY used price with a listing updates the value and keeps the purchase price" do
    account = mainland_account(initial_balance: 5_000)

    result = nil
    assert_difference "account.entries.valuations.count", 1 do
      result = @function.call(used_params(account))
    end

    assert result[:success], result[:message]
    assert result[:provenance][:estimated]
    assert_equal "B", result[:provenance][:grade]
    assert_equal 4_200.to_d, Entry.find(result[:entry_id]).amount

    account.reload
    assert_equal 0, account.opening_anchor_balance
    assert_equal 5_000.to_d, account.accountable.purchase_price.amount
    assert_equal "Xianyu", account.accountable.valuation_samples.first["platform"]
    assert_nil account.accountable.valuation_last_synced_on
  end

  test "a mainland CNY used price without a listing is refused and leaves the purchase price" do
    account = mainland_account(initial_balance: 5_000)

    result = nil
    assert_no_difference "account.entries.valuations.count" do
      result = @function.call(used_params(account, samples: nil).except("samples"))
    end

    assert_not result[:success]
    assert_equal "missing_samples", result[:error]
    account.reload
    assert_equal 0, account.opening_anchor_balance
    assert_equal 5_000.to_d, account.accountable.purchase_price.amount
    assert_empty account.accountable.valuation_samples
  end

  test "a grade C used price is refused and is not stored as a valuation" do
    account = mainland_account
    source = "estimated: Xianyu, Seiko SARB033, https://example.com/listing/sarb033, #{Date.current.iso8601} (grade: C)"

    result = nil
    assert_no_difference "account.entries.valuations.count" do
      result = @function.call(used_params(account, source: source))
    end

    assert_not result[:success]
    assert_equal "insufficient_evidence", result[:error]
    assert_match(/not a buy recommendation/, result[:message])
  end

  test "depreciation is refused even when a listing is attached" do
    account = mainland_account
    source = "estimated: depreciated from retail, https://example.com/listing/sarb033, #{Date.current.iso8601} (grade: B)"

    result = @function.call(used_params(account, source: source))

    assert_not result[:success]
    assert_equal "depreciation_forbidden", result[:error]
    assert_empty account.reload.accountable.valuation_samples
  end

  test "samples cannot change an account that is not a mainland CNY Other Asset" do
    account = accounts(:depository)
    balance = account.balance

    result = nil
    assert_no_difference "account.entries.valuations.count" do
      result = @function.call(used_params(account))
    end

    assert_not result[:success]
    assert_equal "used_price_account_only", result[:error]
    assert_equal balance, account.reload.balance
  end

  test "the scheduled job owns a mainland item until the user asks for a correction" do
    account = mainland_account(auto: true)

    refused = nil
    assert_no_difference "account.entries.valuations.count" do
      refused = @function.call(used_params(account))
    end

    assert_equal "internal_valuation_owns_item", refused[:error]
    assert_nil account.reload.accountable.valuation_last_synced_on

    corrected = @function.call(used_params(account, correction: true))

    assert corrected[:success], corrected[:message]
    assert_equal Date.current, account.reload.accountable.valuation_last_synced_on
    assert_equal 0, account.opening_anchor_balance
  end

  test "a CNY item outside mainland China still accepts a document citation" do
    account = mainland_account(mainland: false)

    result = @function.call(params(
      account_id: account.id,
      date: Date.yesterday.iso8601,
      source: "Appraisal report 2024-06-30 (grade: A)"
    ))

    assert result[:success], result[:message]
    assert_equal "A", result[:provenance][:grade]
  end

  private
    def mainland_account(auto: false, mainland: true, initial_balance: nil)
      attributes = {
        subtype: "watches",
        brand: "Seiko",
        model: "SARB033",
        condition: "good",
        mainland_china: mainland,
        auto_valuation_enabled: auto,
        valuation_provider: ("deepseek" if auto)
      }
      attributes[:initial_balance] = initial_balance if initial_balance

      @user.family.accounts.create_and_sync(
        {
          name: "Mainland watch",
          balance: 8_000,
          currency: "CNY",
          accountable_type: "OtherAsset",
          accountable_attributes: attributes
        },
        opening_balance_date: 1.year.ago.to_date,
        skip_initial_sync: true
      )
    end

    def listing
      {
        "platform" => "Xianyu",
        "title" => "Seiko SARB033",
        "price" => 4_200,
        "observed_on" => Date.current.iso8601,
        "url" => "https://example.com/listing/sarb033"
      }
    end

    def used_params(account, overrides = {})
      {
        "account_id" => account.id,
        "date" => Date.yesterday.iso8601,
        "amount" => 4_200,
        "source" => "estimated: Xianyu, Seiko SARB033, https://example.com/listing/sarb033, #{Date.current.iso8601} (grade: B)",
        "samples" => [ listing ],
        "confidence" => "medium"
      }.merge(overrides.transform_keys(&:to_s))
    end

    def params(overrides = {})
      {
        "account_id" => @account.id,
        "date" => "2024-06-30",
        "amount" => 1234.56,
        "source" => @source
      }.merge(overrides.transform_keys(&:to_s))
    end
end
