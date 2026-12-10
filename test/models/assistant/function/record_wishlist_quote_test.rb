require "test_helper"

class Assistant::Function::RecordWishlistQuoteTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @item = @user.family.wishlist_items.create!(
      user: @user,
      status: "observing",
      subtype: "watches",
      brand: "Seiko",
      model: "SARB033",
      condition: "good"
    )
    @function = Assistant::Function::RecordWishlistQuote.new(@user)
  end

  test "stores a listing-backed quote without a valuation or a balance change" do
    Account.any_instance.expects(:set_current_balance).never
    Account.any_instance.expects(:create_reconciliation).never

    result = nil
    assert_no_difference [ "Entry.count", "Valuation.count" ] do
      assert_difference "WishlistQuote.count", 1 do
        result = @function.call(params)
      end
    end

    assert result[:success], result[:message]
    assert_equal "B", result[:provenance][:grade]
    assert result[:provenance][:estimated]
    assert_equal @item.id, result[:wishlist_item_id]
    assert_equal "4200.0", result[:price]

    quote = WishlistQuote.find(result[:quote_id])
    assert_equal "Xianyu", quote.samples.first["platform"]
    assert_equal 4_200.to_d, quote.price
    assert_equal "Same model, excellent condition or better", quote.sampling_note
    assert_equal "Same model, excellent condition or better", quote.explanation
    assert_equal "waiting", quote.conclusion
    assert_equal "waiting", result[:conclusion]
  end

  test "drops a sampling note that tells the reader to buy and keeps the program conclusion" do
    result = @function.call(params(sampling_note: "建议立即购买"))

    assert result[:success], result[:message]
    quote = WishlistQuote.find(result[:quote_id])
    assert_equal "waiting", quote.conclusion
    assert_nil quote.sampling_note
    assert_nil quote.explanation
  end

  test "refuses a quote with no complete listing" do
    result = nil
    assert_no_difference "WishlistQuote.count" do
      result = @function.call(params(samples: []))
    end

    assert_not result[:success]
    assert_equal "missing_samples", result[:error]
  end

  test "refuses a grade C quote and does not call it a buy recommendation" do
    source = "estimated: Xianyu, Seiko SARB033, https://example.com/listing/sarb033, #{Date.current.iso8601} (grade: C)"

    result = nil
    assert_no_difference "WishlistQuote.count" do
      result = @function.call(params(source: source))
    end

    assert_equal "insufficient_evidence", result[:error]
    assert_match(/not a buy recommendation/, result[:message])
  end

  test "refuses a quote on an item that is not being observed" do
    @item.update!(status: "paused")

    result = @function.call(params)

    assert_equal "wishlist_item_not_observing", result[:error]
    assert_equal 0, @item.quotes.count
  end

  test "refuses a quote for another family's item" do
    other = WishlistItem.create!(family: families(:empty), status: "observing", brand: "Other", model: "Elsewhere")

    result = @function.call(params(wishlist_item_id: other.id))

    assert_equal "wishlist_item_not_found", result[:error]
    assert_equal 0, other.quotes.count
  end

  test "a guest cannot store a quote" do
    result = Assistant::Function::RecordWishlistQuote.new(family_guest).call(params)

    assert_equal "guest_cannot_write", result[:error]
    assert_equal 0, @item.quotes.count
  end

  private
    def params(overrides = {})
      {
        "wishlist_item_id" => @item.id,
        "price" => 4_200,
        "observed_on" => Date.current.iso8601,
        "source" => "estimated: Xianyu, Seiko SARB033, https://example.com/listing/sarb033, #{Date.current.iso8601} (grade: B)",
        "samples" => [
          {
            "platform" => "Xianyu",
            "title" => "Seiko SARB033",
            "price" => 4_200,
            "observed_on" => Date.current.iso8601,
            "url" => "https://example.com/listing/sarb033"
          }
        ],
        "confidence" => "medium",
        "sampling_note" => "Same model, excellent condition or better"
      }.merge(overrides.transform_keys(&:to_s))
    end
end
