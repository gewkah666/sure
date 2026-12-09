require "test_helper"

class Assistant::Function::GetWishlistItemsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::GetWishlistItems.new(@user)
  end

  test "returns only this family's observing items" do
    watching = wishlist_item(status: "observing", model: "SARB033")
    wishlist_item(status: "paused", model: "Hidden pause")
    WishlistItem.create!(family: families(:empty), status: "observing", brand: "Other", model: "Other family")

    result = @function.call

    assert_equal "CN", result[:region]
    assert_equal "CNY", result[:currency]
    assert_equal [ watching.id ], result[:items].map { |item| item[:id] }
    assert_equal "watches", result[:items].first[:category]
    assert_equal "Seiko", result[:items].first[:brand]
    assert_equal "SARB033", result[:items].first[:model]
    assert_nil result[:items].first[:latest_quote]
  end

  test "includes the latest stored quote" do
    item = wishlist_item
    item.quotes.create!(
      price: 4100,
      samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => "4100.0", "observed_on" => Date.current.iso8601, "url" => "https://example.com/listing" } ],
      observed_on: Date.current,
      source: "estimated: Xianyu, Seiko SARB033, https://example.com/listing, #{Date.current.iso8601} (grade: B)"
    )

    quote = @function.call[:items].first[:latest_quote]

    assert_equal "4100.0", quote[:price]
    assert_equal "CNY", quote[:currency]
    assert_equal Date.current.iso8601, quote[:observed_on]
  end

  private
    def wishlist_item(status: "observing", model: "SARB033")
      @user.family.wishlist_items.create!(
        user: @user,
        status: status,
        subtype: "watches",
        brand: "Seiko",
        model: model,
        condition: "good"
      )
    end
end
