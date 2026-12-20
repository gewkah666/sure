class OtherAsset < ApplicationRecord
  include Accountable

  PHYSICAL = :physical
  VIRTUAL = :virtual

  # First-wave item categories. Adding a category means a key here, locale
  # copy, and optional metadata keys — not a new Accountable type.
  SUBTYPES = {
    "digital_electronics" => { short: "Electronics", long: "Digital Electronics", kind: PHYSICAL },
    "jewelry" => { short: "Jewelry", long: "Jewelry", kind: PHYSICAL },
    "watches" => { short: "Watches", long: "Watches", kind: PHYSICAL },
    "cameras_lenses" => { short: "Cameras", long: "Cameras & Lenses", kind: PHYSICAL },
    "musical_instruments" => { short: "Instruments", long: "Musical Instruments", kind: PHYSICAL },
    "furniture_home" => { short: "Furniture", long: "Furniture & Home", kind: PHYSICAL },
    "collectibles" => { short: "Collectibles", long: "Collectibles", kind: PHYSICAL },
    "vehicle_accessories" => { short: "Vehicle Gear", long: "Vehicle Accessories", kind: PHYSICAL },
    "other_physical" => { short: "Other Physical", long: "Other Physical Item", kind: PHYSICAL },
    "domain_names" => { short: "Domains", long: "Domain Names", kind: VIRTUAL },
    "game_assets" => { short: "Game Assets", long: "Game Assets", kind: VIRTUAL },
    "digital_collectibles" => { short: "Digital Collectibles", long: "Digital Collectibles", kind: VIRTUAL },
    "software_licenses" => { short: "Software", long: "Software & Licenses", kind: VIRTUAL },
    "other_virtual" => { short: "Other Virtual", long: "Other Virtual Item", kind: VIRTUAL }
  }.freeze

  # Extension keys the form may show for a category. Unknown keys are dropped
  # on save so the UI and stored JSON stay aligned.
  METADATA_KEYS = {
    "digital_electronics" => %w[storage color],
    "jewelry" => %w[material metal_purity],
    "watches" => %w[case_size_mm movement],
    "cameras_lenses" => %w[focal_length mount],
    "musical_instruments" => %w[finish],
    "furniture_home" => %w[dimensions material],
    "collectibles" => %w[edition year],
    "vehicle_accessories" => %w[compatible_models],
    "other_physical" => [],
    "domain_names" => %w[registrar expiry_date],
    "game_assets" => %w[platform game],
    "digital_collectibles" => %w[platform token_id],
    "software_licenses" => %w[license_type seats],
    "other_virtual" => []
  }.freeze

  CONDITIONS = %w[new like_new excellent good fair poor].freeze
  PROVIDERS = %w[deepseek].freeze

  # Form input for the purchase price, copied to the purchase_price column on
  # save. The purchase price and date are historical records only: they never
  # seed the account balance, which stays at zero ("unvalued") until a real
  # valuation arrives. A blank price is not filled from the current market value.
  attribute :initial_balance, :decimal
  attribute :initial_balance_shown, :decimal

  # Transient form flag for "value this item now" on create. Never persisted;
  # the controller reads it to queue one forced lookup right after creation.
  attribute :immediate_valuation, :boolean

  validates :subtype, inclusion: { in: SUBTYPES.keys }, allow_blank: true
  validates :condition, inclusion: { in: CONDITIONS }, allow_blank: true
  validates :valuation_provider, inclusion: { in: PROVIDERS }, allow_nil: true
  validates :valuation_interval_days, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 90 }
  validates :valuation_confidence, inclusion: { in: %w[low medium high] }, allow_nil: true
  validate :purchase_date_is_valid, if: :persisted?
  validate :auto_valuation_is_allowed, if: :auto_valuation_enabled?

  scope :quoting, -> {
    joins(:account).where(auto_valuation_enabled: true, mainland_china: true, valuation_provider: PROVIDERS)
      .where(accounts: { currency: "CNY", status: "active" })
  }

  before_validation :normalize_item_metadata
  before_save :assign_purchase_recorded

  def changed_for_autosave?
    super || invalid_purchase_date?
  end

  # The recorded purchase price, if any. Historical record only — not the
  # current value, which comes from valuations and used-price quotes.
  def purchase_price
    amount = self[:purchase_price]
    return nil if amount.blank? || account.nil?

    Money.new(amount, account.currency)
  end

  # A real current value exists once a reconciliation (a manual valuation or a
  # used-price quote) has been recorded on or before today. The zero opening
  # anchor is not a valuation, and a future-dated valuation has not happened yet.
  def valued?
    account&.entries&.balance_updates&.where(date: ..Date.current)&.exists?
  end

  def unvalued?
    !valued?
  end

  def trend
    price = purchase_price
    return nil unless price && valued?

    Trend.new(current: account.balance_money, previous: price)
  end

  def eligible_for_used_price?
    auto_valuation_enabled? && mainland_china? && valuation_provider.in?(PROVIDERS) &&
      account&.active? && account.currency == "CNY"
  end

  # Due when this item has never had a successful quote, or the last success
  # is at least valuation_interval_days ago. A forced refresh ignores this.
  def valuation_due?(on: Date.current)
    valuation_last_synced_on.blank? || valuation_last_synced_on <= on - valuation_interval_days
  end

  # Identity sent to the model. Serial numbers, the purchase price, and the
  # current balance stay out of the prompt.
  def used_price_prompt_item
    {
      id: id.to_s,
      category: subtype.to_s,
      brand: brand.to_s,
      model: model.to_s,
      specs: specs.to_s,
      condition: condition.to_s,
      details: item_metadata.to_h.map { |key, value| "#{key}: #{value}" }.join(", ")
    }
  end

  def valuation_failure_message
    return if valuation_last_error.blank?
    return I18n.t("other_assets.tabs.overview.errors.#{valuation_last_error}") if Provider::UsedPriceConcept::FAILURE_CODES.include?(valuation_last_error)

    valuation_last_error
  end

  # Writes the current market value. The recorded purchase price is not part of
  # this update.
  def apply_used_price!(quote)
    result = nil
    transaction do
      result = account.set_current_balance(quote.price.to_d)
      raise ActiveRecord::Rollback unless result&.success?

      update!(
        valuation_last_synced_on: Date.current,
        valuation_last_error: nil,
        valuation_confidence: %w[low medium high].include?(quote.confidence) ? quote.confidence : nil,
        valuation_price_low: optional_amount(quote.low),
        valuation_price_high: optional_amount(quote.high),
        valuation_samples: quote.samples.map(&:as_stored)
      )
    end
    return true if result&.success?

    record_valuation_failure!("balance_update_failed", message: result&.error, source: self.class.name)
    false
  end

  def record_valuation_failure!(code, message: nil, source: self.class.name)
    stored = code.to_s == "request_failed" && message.present? ? message.truncate(300) : code.to_s.truncate(300)
    update!(valuation_last_error: stored)
    DebugLogEntry.capture(
      category: "provider_sync_error",
      level: "error",
      message: message.presence || "Used price lookup failed: #{code}",
      source: source,
      provider_key: valuation_provider,
      account: account,
      metadata: { other_asset_id: id, code: code.to_s }
    )
  end

  class << self
    def color
      "#12B76A"
    end

    def icon
      "plus"
    end

    def classification
      "asset"
    end

    def metadata_keys_for(subtype)
      METADATA_KEYS.fetch(subtype.to_s, [])
    end

    def kind_for(subtype)
      SUBTYPES.dig(subtype.to_s, :kind)
    end

    def kind_label_for(kind)
      I18n.t("other_assets.kinds.#{kind}", default: kind.to_s.humanize)
    end

    # Grouped options for the create/edit select: physical then virtual.
    def subtypes_grouped_for_select
      SUBTYPES.group_by { |_, meta| meta[:kind] }.map do |kind, entries|
        [
          kind_label_for(kind),
          entries.map { |key, _| [ long_subtype_label_for(key), key ] }
        ]
      end
    end

    def condition_options_for_select
      CONDITIONS.map { |key| [ condition_label_for(key), key ] }
    end

    def condition_label_for(condition)
      I18n.t("other_assets.conditions.#{condition}", default: condition.to_s.humanize)
    end

    def metadata_label_for(key)
      I18n.t("other_assets.metadata.#{key}", default: key.to_s.humanize)
    end
  end

  def physical?
    self.class.kind_for(subtype) == PHYSICAL
  end

  def virtual?
    self.class.kind_for(subtype) == VIRTUAL
  end

  def metadata_keys
    self.class.metadata_keys_for(subtype)
  end

  private
    def assign_purchase_recorded
      if purchase_price_cleared?
        self.purchase_recorded = false
        self[:purchase_price] = nil
        self.purchase_date = nil
      elsif initial_balance.present? && (new_record? || purchase_price_edited? || purchase_date_edited?)
        self.purchase_recorded = true
        self[:purchase_price] = initial_balance
      end
    end

    def purchase_price_edited?
      return false if initial_balance.blank?

      shown = initial_balance_shown
      shown = purchase_price.amount if shown.nil? && purchase_price
      return true if shown.nil?

      round_to_currency(initial_balance) != round_to_currency(shown)
    end

    def purchase_price_cleared?
      purchase_recorded? && initial_balance.blank? && !initial_balance_before_type_cast.nil?
    end

    def purchase_date_edited?
      purchase_date_changed?
    end

    def invalid_purchase_date?
      purchase_date.nil? && purchase_date_before_type_cast.present?
    end

    def purchase_date_is_valid
      errors.add(:purchase_date, :invalid) if invalid_purchase_date?
    end

    def round_to_currency(amount)
      amount.round(Money::Currency.new(account.currency).default_precision)
    end

    def auto_valuation_is_allowed
      errors.add(:valuation_provider, :blank) if valuation_provider.blank?
      # On create, `account` is still nil: Account#used_price_needs_cny checks
      # the currency on the row being saved.
      errors.add(:auto_valuation_enabled, :requires_cny) if account && account.currency != "CNY"
      errors.add(:auto_valuation_enabled, :requires_mainland_china) unless mainland_china?
    end

    def optional_amount(value)
      return nil if value.nil?

      decimal = value.to_d
      decimal.positive? ? decimal : nil
    end

    def ignored_enrichable_attributes
      super + %w[
        initial_balance initial_balance_shown immediate_valuation purchase_price purchase_date
        valuation_last_synced_on valuation_last_error valuation_confidence
        valuation_price_low valuation_price_high valuation_samples
      ]
    end

    def normalize_item_metadata
      allowed = self.class.metadata_keys_for(subtype)
      raw = item_metadata.is_a?(Hash) ? item_metadata : {}
      self.item_metadata = raw.stringify_keys.slice(*allowed).transform_values { |v| v.to_s.strip.presence }.compact
    end
end
