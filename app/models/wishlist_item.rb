class WishlistItem < ApplicationRecord
  STATUSES = %w[observing paused purchased abandoned].freeze

  belongs_to :family
  belongs_to :user, optional: true
  has_many :quotes, class_name: "WishlistQuote", dependent: :destroy

  validates :status, inclusion: { in: STATUSES }
  validates :subtype, inclusion: { in: OtherAsset::SUBTYPES.keys }, allow_blank: true
  validates :condition, inclusion: { in: OtherAsset::CONDITIONS }, allow_blank: true

  scope :observing, -> { where(status: "observing") }

  def latest_quote
    quotes.max_by { |quote| [ quote.observed_on, quote.created_at ] }
  end
end
