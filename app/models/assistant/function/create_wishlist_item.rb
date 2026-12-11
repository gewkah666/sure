# frozen_string_literal: true

class Assistant::Function::CreateWishlistItem < Assistant::Function
  class << self
    def name
      "create_wishlist_item"
    end

    def description
      <<~INSTRUCTIONS
        Create an observing wishlist item for the family — something they might
        buy. It is not an account, it is not part of net worth, and it has no
        balance. Do not call `record_valuation` or `set_current_balance` for it.

        `name` is required and is the idempotency key: an observing item in
        this family with the same name is returned as `duplicate: true` instead
        of being created again. `target_price` is an optional maximum price in
        CNY and must be positive. The market is mainland China only, so `region`
        is fixed to CN and the currency to CNY.

        `subtype`, `brand`, `model`, `specs`, `condition`, `serial_number` and
        `item_metadata` are the same identity fields the web form uses and that
        `get_wishlist_items` reports; they are all optional. Only admins and
        members can create an item; a guest is refused.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[name],
      properties: {
        name: {
          type: "string",
          description: "What the user wants, e.g. \"iPhone 15 Pro 256GB\". Same-name observing items in this family are deduplicated."
        },
        note: {
          type: "string",
          description: "Optional free-form note about the item."
        },
        target_price: {
          type: "number",
          description: "Optional maximum price in CNY. Must be positive."
        },
        source: {
          type: "string",
          description: "Optional reference source, e.g. a product page URL or where the user saw the item."
        },
        region: {
          type: "string",
          enum: %w[CN],
          description: "The market region. Only mainland China (CN) is supported."
        },
        subtype: {
          type: "string",
          enum: OtherAsset::SUBTYPES.keys,
          description: "Optional item category, e.g. digital_electronics. Must be one of these keys."
        },
        brand: {
          type: "string",
          description: "Optional brand or maker, e.g. \"Apple\"."
        },
        model: {
          type: "string",
          description: "Optional model name, e.g. \"A3104\"."
        },
        specs: {
          type: "string",
          description: "Optional short spec summary, e.g. \"256GB, black\"."
        },
        condition: {
          type: "string",
          enum: OtherAsset::CONDITIONS,
          description: "Optional condition. One of new, like_new, excellent, good, fair, poor."
        },
        serial_number: {
          type: "string",
          description: "Optional serial number. Do not put it into a public search or a citation."
        },
        item_metadata: {
          type: "object",
          description: "Optional category-specific details, the same object get_wishlist_items reports as details. Unknown keys are dropped."
        }
      }
    )
  end

  def call(params = {})
    return error("guest_cannot_write", "A guest can read the wishlist but cannot create an item.") if user.guest?

    result = WishlistItem::Creator.new(user, params).call
    return error("validation_failed", result.error_messages.join("; ")) unless result.success?

    item = result.item
    {
      success: true,
      duplicate: !result.created,
      region: "CN",
      currency: "CNY",
      item: item.assistant_payload,
      message: result.created ? "Created wishlist item \"#{item.name}\"." : "An observing wishlist item named \"#{item.name}\" already exists; returned it."
    }
  end

  private
    def error(key, message)
      { success: false, error: key, message: message }
    end
end
