# Mainland China used-price provider. Lookups go through the quote_used_price
# generation on the instance's OpenAI-compatible endpoint, which is how DeepSeek
# is configured. This class does not open its own HTTP client.
class Provider::Deepseek
  include Provider::UsedPriceConcept

  def self.valuation_currency
    "CNY"
  end

  def self.supported_country
    "CN"
  end
end
