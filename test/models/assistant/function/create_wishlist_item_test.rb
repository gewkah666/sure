require "test_helper"

class Assistant::Function::CreateWishlistItemTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::CreateWishlistItem.new(@user)
  end

  test "creates an observing item without touching accounts, entries or valuations" do
    result = nil
    assert_no_difference [ "Account.count", "Entry.count", "Valuation.count" ] do
      assert_difference "WishlistItem.count", 1 do
        result = @function.call(params)
      end
    end

    assert result[:success], result[:message]
    assert_equal false, result[:duplicate]
    assert_equal "CN", result[:region]
    assert_equal "CNY", result[:currency]

    item = WishlistItem.find(result[:item][:id])
    assert_equal "observing", item.status
    assert_equal @user.family, item.family
    assert_equal @user, item.user
    assert_equal "iPhone 15 Pro 256GB", item.name
    assert_equal "Black, wants it before the trip", item.note
    assert_equal 6_000.to_d, item.target_price
    assert_equal "https://www.apple.com.cn/iphone-15-pro/", item.source
    assert_equal "digital_electronics", item.subtype
    assert_equal "Apple", item.brand
  end

  test "returns the item structure get_wishlist_items reports" do
    result = @function.call(params)

    assert result[:success]
    assert_equal "digital_electronics", result[:item][:category]
    assert_equal "Apple", result[:item][:brand]
    assert_equal "A3104", result[:item][:model]
    assert_equal "iPhone 15 Pro 256GB", result[:item][:name]
    assert_equal "Black, wants it before the trip", result[:item][:note]
    assert_equal "https://www.apple.com.cn/iphone-15-pro/", result[:item][:source]
    assert_equal "6000.0", result[:item][:target_price]
    assert_equal 0, result[:item][:quote_count]
    assert_nil result[:item][:latest_quote]
  end

  test "a member can create an item" do
    result = Assistant::Function::CreateWishlistItem.new(users(:family_member)).call(params)

    assert result[:success], result[:message]
  end

  test "a guest is refused" do
    assert_no_difference "WishlistItem.count" do
      result = Assistant::Function::CreateWishlistItem.new(family_guest).call(params)
      assert_not result[:success]
      assert_equal "guest_cannot_write", result[:error]
    end
  end

  test "rejects a blank name" do
    result = nil
    assert_no_difference "WishlistItem.count" do
      result = @function.call(params("name" => "  "))
    end

    assert_not result[:success]
    assert_equal "validation_failed", result[:error]
    assert_match(/Name/, result[:message])
  end

  test "rejects a negative target price" do
    result = nil
    assert_no_difference "WishlistItem.count" do
      result = @function.call(params("target_price" => -1))
    end

    assert_not result[:success]
    assert_match(/must be a positive CNY amount/, result[:message])
  end

  test "rejects a non-CN region" do
    result = nil
    assert_no_difference "WishlistItem.count" do
      result = @function.call(params("region" => "US"))
    end

    assert_not result[:success]
    assert_equal "validation_failed", result[:error]
    assert_match(/Region must be CN/, result[:message])
  end

  test "is idempotent by name and returns the existing observing item" do
    first = @function.call(params)
    assert first[:success]

    assert_no_difference "WishlistItem.count" do
      second = @function.call(params("target_price" => 5_000, "source" => "https://example.com/other"))
      assert second[:success]
      assert_equal true, second[:duplicate]
      assert_equal first[:item][:id], second[:item][:id]
    end

    assert_equal 6_000.to_d, WishlistItem.find(first[:item][:id]).target_price,
      "a duplicate call must not change the existing item"
  end

  private
    def params(overrides = {})
      {
        "name" => "iPhone 15 Pro 256GB",
        "note" => "Black, wants it before the trip",
        "target_price" => 6_000,
        "source" => "https://www.apple.com.cn/iphone-15-pro/",
        "subtype" => "digital_electronics",
        "brand" => "Apple",
        "model" => "A3104",
        "condition" => "good"
      }.merge(overrides)
    end
end
