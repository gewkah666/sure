# frozen_string_literal: true

# The single path the MCP tool and the API endpoint use to create an Other
# Asset account, so neither writes its own account-creation logic. It mirrors
# the web form: `family.accounts.create_and_sync` with the opening balance
# date, followed by `lock_saved_attributes!`.
#
# The current market value always starts at zero; a purchase price, when
# given, is recorded as the opening anchor at the purchase date, and the value
# is written later by `record_valuation` or the scheduled used-price job.
class OtherAsset::Creator
  Result = Data.define(:ok, :account, :errors, :created) do
    def success? = ok

    def error_messages
      errors.values.flatten
    end
  end

  BOOLEAN_INPUTS = {
    true => true, "true" => true, "1" => true, 1 => true,
    false => false, "false" => false, "0" => false, 0 => false
  }.freeze

  def initialize(user, attributes = {})
    @user = user
    @attributes = (attributes || {}).stringify_keys
  end

  def call
    return denied unless AccountPolicy.new(user, Account.new).create?

    values, errors = build
    return Result.new(ok: false, account: nil, errors: errors, created: false) if errors.any?

    if values[:external_id].present?
      existing = user.family.accounts.find_by(external_id: values[:external_id])
      return Result.new(ok: true, account: existing, errors: {}, created: false) if existing
    end

    account = Account.transaction do
      created = user.family.accounts.create_and_sync(
        values[:account_attributes],
        opening_balance_date: values[:opening_balance_date]
      )
      created.lock_saved_attributes!
      created
    end

    Result.new(ok: true, account: account, errors: {}, created: true)
  rescue ActiveRecord::RecordNotUnique
    existing = user.family.accounts.find_by(external_id: values[:external_id])
    return Result.new(ok: true, account: existing, errors: {}, created: false) if existing

    raise
  rescue ActiveRecord::RecordInvalid => e
    Result.new(ok: false, account: nil, errors: record_errors(e.record), created: false)
  end

  private
    attr_reader :user

    def denied
      Result.new(ok: false, account: nil, errors: { base: [ "Guests cannot create accounts" ] }, created: false)
    end

    def build
      errors = {}

      name = string_param("name")
      errors[:name] = [ "Name can't be blank" ] if name.blank?

      subtype = string_param("subtype")
      if subtype.blank?
        errors[:subtype] = [ "Subtype is required" ]
      elsif OtherAsset::SUBTYPES.keys.exclude?(subtype)
        errors[:subtype] = [ "Subtype must be one of: #{OtherAsset::SUBTYPES.keys.join(', ')}" ]
      end

      purchase_price = decimal_param("purchase_price")
      if purchase_price == :invalid
        errors[:purchase_price] = [ "Purchase price must be a number" ]
      elsif purchase_price && purchase_price.negative?
        errors[:purchase_price] = [ "Purchase price must not be negative" ]
      end

      purchase_date = date_param("purchase_date")
      if purchase_date == :invalid
        errors[:purchase_date] = [ "Purchase date must be a date in YYYY-MM-DD format" ]
      elsif purchase_date && purchase_date > Date.current
        errors[:purchase_date] = [ "Purchase date must not be in the future" ]
      end

      valuation_interval_days = integer_param("valuation_interval_days")
      if valuation_interval_days == :invalid
        errors[:valuation_interval_days] = [ "Valuation interval must be a whole number of days" ]
      end

      external_id = string_param("external_id")

      return [ nil, errors ] if errors.any?

      accountable_attributes = {
        subtype: subtype,
        brand: string_param("brand"),
        model: string_param("model"),
        specs: string_param("specs"),
        condition: string_param("condition"),
        serial_number: string_param("serial_number"),
        item_metadata: hash_param("item_metadata"),
        mainland_china: boolean_param("mainland_china"),
        auto_valuation_enabled: boolean_param("auto_valuation_enabled"),
        valuation_provider: string_param("valuation_provider"),
        valuation_interval_days: valuation_interval_days
      }.compact
      accountable_attributes[:initial_balance] = purchase_price if purchase_price

      account_attributes = {
        name: name,
        balance: 0,
        currency: user.family.currency,
        accountable_type: "OtherAsset",
        owner: user,
        accountable_attributes: accountable_attributes
      }
      account_attributes[:external_id] = external_id if external_id.present?

      values = {
        account_attributes: account_attributes,
        opening_balance_date: (purchase_date || Date.current),
        external_id: external_id
      }

      [ values, errors ]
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

    def date_param(key)
      raw = @attributes[key]
      return nil if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

      Date.iso8601(raw.to_s)
    rescue Date::Error, ArgumentError
      :invalid
    end

    def integer_param(key)
      raw = @attributes[key]
      return nil if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

      Integer(raw.to_s)
    rescue ArgumentError, TypeError
      :invalid
    end

    def boolean_param(key)
      raw = @attributes[key]
      return nil if raw.nil?

      BOOLEAN_INPUTS[raw.is_a?(String) ? raw.strip.downcase : raw]
    end

    def hash_param(key)
      raw = @attributes[key]
      raw if raw.is_a?(Hash)
    end

    def record_errors(record)
      errors = record.errors.to_hash.transform_values(&:dup)
      accountable = record.respond_to?(:accountable) ? record.accountable : nil
      if accountable&.errors&.any?
        accountable.errors.to_hash.each do |field, messages|
          errors[field] = Array(errors[field]) + messages
        end
      end
      errors
    end
end
