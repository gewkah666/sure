class WishlistItem < ApplicationRecord
  STATUSES = %w[observing paused purchased abandoned].freeze
  INTENTS = %w[need want replace].freeze
  PROVIDERS = OtherAsset::PROVIDERS
  CURRENCY = "CNY"
  REGION = "CN"

  belongs_to :family
  belongs_to :user, optional: true
  belongs_to :replacement_account, class_name: "Account", optional: true
  belongs_to :purchased_account, class_name: "Account", optional: true
  belongs_to :goal, optional: true
  has_many :quotes, class_name: "WishlistQuote", dependent: :destroy, inverse_of: :wishlist_item

  validates :status, inclusion: { in: STATUSES }
  validates :intent, inclusion: { in: INTENTS }
  validates :subtype, inclusion: { in: OtherAsset::SUBTYPES.keys }, allow_blank: true
  validates :condition, inclusion: { in: OtherAsset::CONDITIONS }, allow_blank: true
  validates :target_price, numericality: { greater_than: 0 }, allow_nil: true
  validates :cooling_off_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 365 }
  validates :quote_interval_days, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 90 }
  validates :quote_provider, inclusion: { in: PROVIDERS }, allow_nil: true
  validate :replacement_is_a_held_item
  validate :goal_belongs_to_family
  validate :auto_quote_is_allowed, if: :auto_quote_enabled?
  before_validation :normalize_item_metadata

  scope :observing, -> { where(status: "observing") }
  # Only an observing item with auto quoting on and a provider is looked up.
  scope :quoting, -> { observing.where(auto_quote_enabled: true).where.not(quote_provider: nil) }

  STATUSES.each do |status|
    define_method(:"#{status}?") { self.status == status }
  end

  def latest_quote
    quotes.max_by { |quote| [ quote.observed_on, quote.created_at ] }
  end

  def latest_quote_price
    latest_quote&.price&.to_d
  end

  # The day the item was added starts the cooling-off period. A nil created_at
  # (a new record) has observed nothing yet.
  def cooling_off_ends_on
    return unless created_at

    created_at.to_date + cooling_off_days
  end

  def cooling_off_active?(on: Date.current)
    ends_on = cooling_off_ends_on
    return true unless ends_on

    on < ends_on
  end

  def days_observed(on: Date.current)
    return 0 unless created_at

    [ (on - created_at.to_date).to_i, 0 ].max
  end

  def target_price_money
    Money.new(target_price, CURRENCY) if target_price.present?
  end

  def metadata_keys
    OtherAsset.metadata_keys_for(subtype)
  end

  # A held Other Asset with the same category and brand, used by the advice
  # rules to say "you already own one of these".
  def held_overlap_account
    return if subtype.blank? || brand.blank?

    family.accounts
          .where(accountable_type: "OtherAsset", status: "active")
          .includes(:accountable)
          .find { |account| same_item?(account.accountable) }
  end

  # Identity sent to the model for a wishlist price lookup.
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

  # Stores one successful lookup and the advice decided by WishlistItem::Advice.
  # The quote is a price history row; it never creates a valuation or touches a
  # balance.
  def apply_wishlist_quote!(quote, advice)
    transaction do
      quotes.create!(
        price: quote.price.to_d,
        price_low: optional_amount(quote.low),
        price_high: optional_amount(quote.high),
        confidence: %w[low medium high].include?(quote.confidence) ? quote.confidence : nil,
        samples: quote.samples.map(&:as_stored),
        observed_on: Date.current,
        source: quote_source(quote),
        explanation: WishlistItem::Advice.note_allowed?(quote.note),
        conclusion: advice.conclusion,
        days_observed: advice.days_observed,
        price_to_surplus_ratio: advice.price_to_surplus_ratio,
        goal_delay_days: advice.goal_delay_days
      )
      update!(quote_last_synced_on: Date.current, quote_last_error: nil)
    end
    true
  end

  def quote_failure_message
    return if quote_last_error.blank?
    return I18n.t("wishlist_items.show.errors.#{quote_last_error}", default: quote_last_error) if Provider::UsedPriceConcept::FAILURE_CODES.include?(quote_last_error)

    quote_last_error
  end

  def record_quote_failure!(code, message: nil, source: self.class.name)
    stored = code.to_s == "request_failed" && message.present? ? message.truncate(300) : code.to_s.truncate(300)
    update!(quote_last_error: stored)
    DebugLogEntry.capture(
      category: "provider_sync_error",
      level: "error",
      message: message.presence || "Wishlist quote lookup failed: #{code}",
      source:,
      provider_key: quote_provider,
      family_id:,
      metadata: { wishlist_item_id: id, code: code.to_s }
    )
  end

  def display_name
    name.presence ||
      [ brand, model ].compact_blank.join(" ").presence ||
      OtherAsset.long_subtype_label_for(subtype) ||
      I18n.t("wishlist_items.index.untitled")
  end

  # The item structure the assistant tools report. `get_wishlist_items` and
  # `create_wishlist_item` both use it so a created item serializes exactly
  # like a listed one.
  def assistant_payload
    latest = latest_quote
    {
      id: id,
      status: status,
      name: name,
      note: note,
      source: source,
      category: subtype,
      brand: brand,
      model: model,
      specs: specs,
      condition: condition,
      serial_number: serial_number,
      details: item_metadata || {},
      target_price: target_price&.to_s("F"),
      quote_count: quotes.size,
      latest_quote: (assistant_quote_payload(latest) if latest)
    }
  end

  def assistant_quote_payload(quote)
    {
      id: quote.id,
      price: quote.price.to_s("F"),
      currency: "CNY",
      observed_on: quote.observed_on.iso8601,
      confidence: quote.confidence,
      source: quote.source
    }
  end

  # How much more is needed to afford the item from the linked goal's current
  # balance. This is a display figure only; the goal's own progress is never
  # changed. Nil when there is no target price, no goal, or the goal is in
  # another currency (Money refuses to subtract across currencies).
  def goal_shortfall_money
    return unless target_price.present? && goal
    return unless goal.currency == CURRENCY

    remaining = target_price.to_d - goal.current_balance.to_d
    Money.new([ remaining, 0 ].max, CURRENCY)
  end

  def pause!
    update!(status: "paused")
  end

  def resume!
    update!(status: "observing")
  end

  # Abandoning only changes the status. It never creates an account or a
  # valuation, and the item drops out of automatic quoting.
  def abandon!
    update!(status: "abandoned")
  end

  def purchasable?
    observing? || paused?
  end

  # Due when this item has never been quoted, or the last success is at least
  # quote_interval_days ago. A forced refresh ignores this.
  def quote_due?(on: Date.current)
    quote_last_synced_on.blank? || quote_last_synced_on <= on - quote_interval_days
  end

  class << self
    def intent_label_for(intent)
      I18n.t("wishlist_items.intents.#{intent}", default: intent.to_s.humanize)
    end

    def status_label_for(status)
      I18n.t("wishlist_items.statuses.#{status}", default: status.to_s.humanize)
    end

    def intent_options_for_select
      INTENTS.map { |intent| [ intent_label_for(intent), intent ] }
    end
  end

  private
    def same_item?(asset)
      asset.respond_to?(:subtype) &&
        asset.subtype.to_s == subtype.to_s &&
        asset.brand.to_s.strip.casecmp?(brand.to_s.strip)
    end

    def optional_amount(value)
      return if value.nil?

      decimal = value.to_d
      decimal.positive? ? decimal : nil
    end

    def quote_source(quote)
      sample = quote.samples.first
      "estimated: #{sample.platform} #{sample.title.to_s.truncate(60)}, #{sample.observed_on.iso8601} (grade: B)"
    end

    def replacement_is_a_held_item
      if intent == "replace"
        errors.add(:replacement_account, :blank) if replacement_account.blank?
      elsif replacement_account_id.present?
        errors.add(:replacement_account, :not_allowed)
      end

      return unless replacement_account

      unless replacement_account.family_id == family_id && replacement_account.other_asset?
        errors.add(:replacement_account, :invalid)
      end
    end

    def goal_belongs_to_family
      return unless goal && family_id

      errors.add(:goal, :invalid) unless goal.family_id == family_id
    end

    def auto_quote_is_allowed
      errors.add(:quote_provider, :blank) if quote_provider.blank?
    end

    def normalize_item_metadata
      allowed = OtherAsset.metadata_keys_for(subtype)
      raw = item_metadata.is_a?(Hash) ? item_metadata : {}
      self.item_metadata = raw.stringify_keys.slice(*allowed).transform_values { |v| v.to_s.strip.presence }.compact
    end
end
