class WishlistQuote < ApplicationRecord
  belongs_to :wishlist_item

  validates :price, numericality: { greater_than: 0 }
  validates :source, presence: true
  validates :observed_on, presence: true
  validates :confidence, inclusion: { in: %w[low medium high] }, allow_nil: true
  validate :samples_include_a_listing

  private
    def samples_include_a_listing
      return if Array(samples).any?

      errors.add(:samples, "need at least one listing")
    end
end
