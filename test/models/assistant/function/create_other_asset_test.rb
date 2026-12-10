require "test_helper"

class Assistant::Function::CreateOtherAssetTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::CreateOtherAsset.new(@user)
  end

  test "creates an other asset account with identity and a zero current value" do
    result = nil
    assert_difference -> { Account.count } => 1, -> { OtherAsset.count } => 1 do
      result = @function.call(params)
    end

    assert result[:success], result[:message]
    account = Account.find(result[:account_id])

    assert_equal "iPhone 15 Pro", account.name
    assert_equal "digital_electronics", account.subtype
    assert_equal "Apple", account.other_asset.brand
    assert_equal "A3104", account.other_asset.model
    assert_equal 0, account.balance, "the current value starts at zero"
    assert_equal 6_000.to_d, account.other_asset.purchase_price.amount
    assert_equal 1.year.ago.to_date, account.other_asset.purchase_date
    assert account.other_asset.purchase_recorded?
  end

  test "returns the item identity get_accounts reports" do
    result = @function.call(params)

    assert result[:success]
    assert_equal "digital_electronics", result[:item][:category]
    assert_equal "Apple", result[:item][:brand]
    assert_equal "A3104", result[:item][:model]
    assert_equal "digital_electronics", result[:account][:subtype]
    assert_equal result[:account_id], result[:account][:id]
  end

  test "a member can create an other asset" do
    result = Assistant::Function::CreateOtherAsset.new(users(:family_member)).call(params)

    assert result[:success], result[:message]
  end

  test "a guest is refused" do
    assert_no_difference "Account.count" do
      result = Assistant::Function::CreateOtherAsset.new(family_guest).call(params)
      assert_not result[:success]
      assert_equal "guest_cannot_write", result[:error]
    end
  end

  test "rejects a blank name" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("name" => "  "))
    end

    assert_not result[:success]
    assert_equal "validation_failed", result[:error]
    assert_match(/Name/, result[:message])
  end

  test "rejects an unknown subtype" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("subtype" => "antique_books"))
    end

    assert_not result[:success]
    assert_match(/Subtype must be one of/, result[:message])
  end

  test "rejects a negative purchase price" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("purchase_price" => -1))
    end

    assert_not result[:success]
    assert_match(/must not be negative/, result[:message])
  end

  test "rejects a future purchase date" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("purchase_date" => (Date.current + 1).iso8601))
    end

    assert_not result[:success]
    assert_match(/must not be in the future/, result[:message])
  end

  test "rejects an unparseable purchase date" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("purchase_date" => "June 30th"))
    end

    assert_not result[:success]
    assert_match(/must be a date/, result[:message])
  end

  test "is idempotent by external_id" do
    first = @function.call(params("external_id" => "item-123"))
    assert first[:success]

    assert_no_difference "Account.count" do
      second = @function.call(params("external_id" => "item-123"))
      assert second[:success]
      assert_equal first[:account_id], second[:account_id]
    end
  end

  test "creates a CNY item with automatic valuation enabled" do
    @user.family.update!(currency: "CNY")

    result = @function.call(params(
      "mainland_china" => true,
      "auto_valuation_enabled" => true,
      "valuation_provider" => "deepseek",
      "valuation_interval_days" => 30
    ))

    assert result[:success], result[:message]
    asset = Account.find(result[:account_id]).other_asset
    assert asset.auto_valuation_enabled?
    assert asset.mainland_china?
    assert_equal "deepseek", asset.valuation_provider
    assert_equal 30, asset.valuation_interval_days
  end

  test "automatic valuation without a provider is a readable error" do
    result = nil
    assert_no_difference "Account.count" do
      result = @function.call(params("mainland_china" => true, "auto_valuation_enabled" => true))
    end

    assert_not result[:success]
    assert_equal "validation_failed", result[:error]
    assert_match(/must be selected/, result[:message])
  end

  private
    def params(overrides = {})
      {
        "name" => "iPhone 15 Pro",
        "subtype" => "digital_electronics",
        "brand" => "Apple",
        "model" => "A3104",
        "purchase_price" => 6_000,
        "purchase_date" => 1.year.ago.to_date.iso8601
      }.merge(overrides)
    end
end
