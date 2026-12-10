# Asks the configured OpenAI-compatible model for a mainland China second-hand
# price. A quote is only usable when the model marks it as the same item and
# includes at least one checkable listing. Applying that rule is the requester's job.
class Ai::Generations::QuoteUsedPrice < Ai::Generation
  feature :quote_used_price
  prompt "quote_used_price"
  schema_name "mainland_used_price_quotes"
  batch :items
  merge :quotes, by: :asset_id
  required :asset_id
  blank_item { _1[:asset_id].blank? }

  def initialize(items:, family:)
    super(family:)
    @items = items
  end

  def prompt_locals = { items: items }

  def schema
    {
      type: "object",
      properties: {
        quotes: {
          type: "array",
          description: "One second-hand quote per item",
          items: {
            type: "object",
            properties: {
              asset_id: { type: "string", description: "The item id", enum: items.map { _1[:id].to_s } },
              matched: { type: "boolean", description: "True only when a sample is the same item" },
              price: { type: %w[number null], description: "Suggested price in CNY, or null when there is no checkable sample" },
              currency: { type: "string", enum: %w[CNY] },
              low: { type: %w[number null] },
              high: { type: %w[number null] },
              confidence: { type: %w[string null], enum: [ "low", "medium", "high", nil ] },
              reason: { type: %w[string null], description: "Why no price was suggested, or null" },
              note: { type: %w[string null], description: "One or two short sentences describing the listings. Never a purchase instruction." },
              samples: {
                type: "array",
                items: {
                  type: "object",
                  properties: {
                    platform: { type: "string" },
                    title: { type: "string" },
                    price: { type: "number" },
                    observed_on: { type: "string", description: "Observation date, YYYY-MM-DD" },
                    url: { type: "string" }
                  },
                  required: %w[platform title price observed_on url],
                  additionalProperties: false
                }
              }
            },
            required: %w[asset_id matched price currency low high confidence reason note samples],
            additionalProperties: false
          }
        }
      },
      required: %w[quotes],
      additionalProperties: false
    }
  end
end
