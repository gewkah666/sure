require "test_helper"

class Ai::Generations::QuoteUsedPriceTest < ActiveSupport::TestCase
  test "a quote for an item in the batch is kept" do
    generation = Ai::Generations::QuoteUsedPrice.new(items: [ { id: "a1" } ], family: nil)

    value = generation.coerce({
      "quotes" => [ {
        "asset_id" => "a1",
        "matched" => false,
        "price" => nil,
        "currency" => "CNY",
        "low" => nil,
        "high" => nil,
        "confidence" => nil,
        "reason" => "none",
        "samples" => []
      } ]
    })

    assert_equal "a1", value[:quotes].first[:asset_id]
    assert_equal false, value[:quotes].first[:matched]
    assert_equal [], value[:quotes].first[:samples]
  end
end
