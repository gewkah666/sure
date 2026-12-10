class WishlistQuote < ApplicationRecord
  CONCLUSIONS = %w[waiting already_owned above_target falling suitable observing].freeze

  belongs_to :wishlist_item

  validates :price, numericality: { greater_than: 0 }
  validates :source, presence: true
  validates :observed_on, presence: true
  validates :confidence, inclusion: { in: %w[low medium high] }, allow_nil: true
  validates :conclusion, inclusion: { in: CONCLUSIONS }, allow_nil: true
  validates :days_observed, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :price_to_surplus_ratio, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :goal_delay_days, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validate :samples_include_a_listing

  # The model writes a note about the listings, never a purchase instruction.
  # A direct write that slips one through loses the note rather than storing it
  # beside the program's conclusion.
  before_validation :drop_purchase_directive

  private
    def samples_include_a_listing
      return if Array(samples).any?

      errors.add(:samples, "need at least one listing")
    end

    def drop_purchase_directive
      return if explanation.blank?
      return unless explanation.match?(WishlistItem::Advice::PURCHASE_DIRECTIVE)

      self.explanation = nil
    end
end
