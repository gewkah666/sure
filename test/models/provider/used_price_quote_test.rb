require "test_helper"

class Provider::UsedPriceQuoteTest < ActiveSupport::TestCase
  def sample(overrides = {})
    {
      platform: "闲鱼",
      title: "Canon R6",
      price: 4200,
      observed_on: Date.current.iso8601,
      url: "https://example.test/listing"
    }.merge(overrides)
  end

  def quote(overrides = {})
    Provider::UsedPriceConcept::Quote.from_hash({
      price: 4200,
      currency: "CNY",
      matched: true,
      samples: [ sample ]
    }.merge(overrides))
  end

  test "a matching CNY quote with one listing is acceptable" do
    parsed = quote

    assert parsed.acceptable?
    assert_equal 1, parsed.samples.size
    assert_equal "https://example.test/listing", parsed.samples.first.url
  end

  test "a quote without a complete sample is not acceptable" do
    parsed = quote(samples: [])

    assert_not parsed.acceptable?
    assert_equal "insufficient_sample", parsed.rejection_code
  end

  test "a different model is not acceptable even when a listing is attached" do
    parsed = quote(matched: false, reason: nil)

    assert_not parsed.acceptable?
    assert_equal "model_mismatch", parsed.rejection_code
  end

  test "a non-CNY price is not acceptable" do
    assert_not quote(currency: "USD").acceptable?
  end

  test "a sample without an http url is dropped" do
    parsed = quote(samples: [ sample(url: "not a url") ])

    assert_not parsed.acceptable?
  end

  test "a sample observed in the future is dropped" do
    parsed = quote(samples: [ sample(observed_on: Date.tomorrow.iso8601) ])

    assert_not parsed.acceptable?
  end

  test "the model's explanation is kept when the quote cannot be used" do
    parsed = quote(matched: false, samples: [], reason: "No listing for this model")

    assert_equal "No listing for this model", parsed.rejection_code
  end

  test "the model's note is kept with a usable quote" do
    parsed = quote(note: "Two Xianyu listings in excellent condition")

    assert_equal "Two Xianyu listings in excellent condition", parsed.note
  end
end
