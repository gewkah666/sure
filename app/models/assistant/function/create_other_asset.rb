# frozen_string_literal: true

class Assistant::Function::CreateOtherAsset < Assistant::Function
  class << self
    def name
      "create_other_asset"
    end

    def description
      <<~INSTRUCTIONS
        Create an Other Asset account for the family — a thing they own that is
        not cash, property, a vehicle or an investment, such as an iPhone, a
        watch, a camera, a domain name or a software licence.

        `subtype` must be one of the categories below (physical or virtual).
        `purchase_price` is what they paid for it and `purchase_date` when they
        bought it; both are optional, and the item's current market value always
        starts at 0. Use `record_valuation` afterwards to write the current
        value from a document or a checkable mainland China used-price listing.

        `item_metadata` is the same object `get_accounts` reports as
        `item.details` (category-specific keys such as storage, mount,
        license_type). Unknown keys are dropped.

        Only admins and members can create an account; a guest is refused.
        Confirm the name and subtype with the user before calling this.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[name subtype],
      properties: {
        name: {
          type: "string",
          description: "What the user calls this item, e.g. \"iPhone 15 Pro\"."
        },
        subtype: {
          type: "string",
          enum: OtherAsset::SUBTYPES.keys,
          description: "The item category. Physical or virtual; must be one of these keys."
        },
        purchase_price: {
          type: "number",
          description: "Optional. What they paid, in the family currency. Must not be negative. Omit when unknown."
        },
        purchase_date: {
          type: "string",
          description: "Optional. YYYY-MM-DD they bought it. Defaults to today. Not a future date."
        },
        brand: {
          type: "string",
          description: "Optional. Brand or maker, e.g. \"Apple\"."
        },
        model: {
          type: "string",
          description: "Optional. Model name, e.g. \"A3104\"."
        },
        specs: {
          type: "string",
          description: "Optional. Short spec summary, e.g. \"256GB, black\"."
        },
        condition: {
          type: "string",
          enum: OtherAsset::CONDITIONS,
          description: "Optional. One of new, like_new, excellent, good, fair, poor."
        },
        serial_number: {
          type: "string",
          description: "Optional. Serial number. Do not put it into a public search or a citation."
        },
        item_metadata: {
          type: "object",
          description: "Optional. Category-specific details, the same object get_accounts reports as item.details. Unknown keys are dropped."
        },
        mainland_china: {
          type: "boolean",
          description: "Optional. True when the item is in mainland China, for used-price lookups."
        },
        auto_valuation_enabled: {
          type: "boolean",
          description: "Optional. True to let the scheduled used-price job own the value. Requires mainland_china, a CNY currency and a valuation_provider."
        },
        valuation_provider: {
          type: "string",
          enum: OtherAsset::PROVIDERS,
          description: "Optional. The used-price provider. Only deepseek is supported."
        },
        valuation_interval_days: {
          type: "integer",
          minimum: 1,
          maximum: 90,
          description: "Optional. Days between automatic used-price lookups (1-90, default 7)."
        },
        external_id: {
          type: "string",
          description: "Optional. A client-generated idempotency key. Resubmitting the same key returns the existing account instead of creating a duplicate."
        }
      }
    )
  end

  def call(params = {})
    return error("guest_cannot_write", "Guests can read accounts but cannot create one.") if user.guest?

    result = OtherAsset::Creator.new(user, params).call
    return error("validation_failed", result.error_messages.join("; ")) unless result.success?

    account = result.account
    asset = account.accountable

    {
      success: true,
      account_id: account.id,
      account: {
        id: account.id,
        name: account.name,
        balance: account.balance.to_s("F"),
        currency: account.currency,
        classification: account.classification,
        type: account.accountable_type,
        subtype: account.subtype,
        status: account.status
      },
      item: {
        category: asset.subtype,
        brand: asset.brand,
        model: asset.model,
        specs: asset.specs,
        condition: asset.condition,
        serial_number: asset.serial_number,
        details: asset.item_metadata || {},
        mainland_china: asset.mainland_china,
        auto_valuation_enabled: asset.auto_valuation_enabled
      },
      message: "Created Other Asset \"#{account.name}\" (#{account.subtype}). Its current value starts at 0; use record_valuation to write the market value."
    }
  end

  private
    def error(key, message)
      { success: false, error: key, message: message }
    end
end
