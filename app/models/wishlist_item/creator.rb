# frozen_string_literal: true

# The single path the MCP tool uses to create a wishlist item, so the tool
# does not write its own item-creation logic. It mirrors the web form's
# invariants — the row belongs to the family, the region is mainland China and
# the currency is CNY (both fixed on the model) — and adds the one required
# free-text `name` the agent supplies. `name` is also the idempotency key: an
# observing item in the same family with the same name is returned as a
# duplicate instead of being created again.
class WishlistItem::Creator
  Result = Data.define(:ok, :item, :errors, :created) do
    def success? = ok

    def error_messages
      errors.values.flatten
    end
  end

  def initialize(user, attributes = {})
    @user = user
    @attributes = (attributes || {}).stringify_keys
  end

  def call
    values, errors = build
    return Result.new(ok: false, item: nil, errors: errors, created: false) if errors.any?

    existing = @user.family.wishlist_items.observing.find_by(name: values[:name])
    return Result.new(ok: true, item: existing, errors: {}, created: false) if existing

    item = @user.family.wishlist_items.create!(values[:attributes].merge(user: @user))
    Result.new(ok: true, item: item, errors: {}, created: true)
  rescue ActiveRecord::RecordInvalid => e
    Result.new(ok: false, item: nil, errors: record_errors(e.record), created: false)
  end

  private
    def build
      errors = {}

      name = string_param("name")
      errors[:name] = [ "Name can't be blank" ] if name.blank?

      region = string_param("region").presence || "CN"
      errors[:region] = [ "Region must be CN" ] unless region == "CN"

      target_price = decimal_param("target_price")
      if target_price == :invalid
        errors[:target_price] = [ "Target price must be a number" ]
      elsif target_price && !target_price.positive?
        errors[:target_price] = [ "Target price must be a positive CNY amount" ]
      end

      return [ nil, errors ] if errors.any?

      attributes = {
        name: name,
        note: string_param("note"),
        source: string_param("source"),
        target_price: target_price,
        subtype: string_param("subtype"),
        brand: string_param("brand"),
        model: string_param("model"),
        specs: string_param("specs"),
        condition: string_param("condition"),
        serial_number: string_param("serial_number"),
        item_metadata: hash_param("item_metadata")
      }.compact

      [ { attributes: attributes, name: name }, errors ]
    end

    def string_param(key)
      raw = @attributes[key]
      return nil if raw.nil?

      raw.to_s.strip.presence
    end

    def decimal_param(key)
      raw = @attributes[key]
      return nil if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

      BigDecimal(raw.to_s)
    rescue ArgumentError, TypeError
      :invalid
    end

    def hash_param(key)
      raw = @attributes[key]
      raw if raw.is_a?(Hash)
    end

    def record_errors(record)
      record.errors.to_hash.transform_values(&:dup)
    end
end
