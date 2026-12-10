# Decides what to say about a wishlist quote. The conclusion is fixed by this
# ordered program, never by the model: cooling-off, then an existing holding,
# then the target price, then the recent trend, then suitability. The model only
# supplies a short note about the listings, and a note that tells the reader to
# buy is discarded.
class WishlistItem::Advice
  TREND_WINDOW = 4.weeks
  TREND_MIN_POINTS = 3
  TREND_MIN_DROP = 0.02
  SURPLUS_WINDOW_DAYS = 90

  PURCHASE_DIRECTIVE = /立即购买|建议购买|推荐购买|赶快买|值得买|buy now|should buy|recommend buying|worth buying|go ahead and buy/i

  Result = Data.define(:conclusion, :days_observed, :price_to_surplus_ratio, :goal_delay_days, :held_account)

  # A model note is kept only when it describes the samples and does not tell
  # the reader what to do.
  def self.note_allowed?(note)
    text = note.to_s.strip
    return if text.blank? || text.match?(PURCHASE_DIRECTIVE)

    text.truncate(500)
  end

  def initialize(item, on: Date.current)
    @item = item
    @on = on
  end

  def call(price:, observed_on: @on)
    observed_on = observed_on.to_date
    Result.new(
      conclusion: conclusion_for(price.to_d, observed_on),
      days_observed: item.days_observed(on: on),
      price_to_surplus_ratio: price_to_surplus_ratio(price.to_d),
      goal_delay_days: goal_delay_days(price.to_d),
      held_account:
    )
  end

  def held_account
    @held_account ||= if item.replacement_account
      item.replacement_account
    elsif item.subtype.present? && item.brand.present?
      item.held_overlap_account
    end
  end

  private
    attr_reader :item, :on

    def conclusion_for(price, observed_on)
      return "waiting" if item.cooling_off_active?(on: on)
      return "already_owned" if held_account.present?

      target = item.target_price
      return "above_target" if target.present? && price > target.to_d
      return "falling" if falling?(price, observed_on)
      return "suitable" if target.present?

      "observing"
    end

    # Recent quotes, oldest first, plus the price being stored. A trend needs
    # at least three points and a clear, monotonic decline.
    def falling?(price, observed_on)
      window_start = observed_on - TREND_WINDOW
      prices = item.quotes
                   .where(observed_on: window_start..observed_on)
                   .order(:observed_on, :created_at)
                   .pluck(:price)
                   .map(&:to_d)
      prices << price

      return false if prices.size < TREND_MIN_POINTS
      return false unless prices.last <= prices.first * (1 - TREND_MIN_DROP)

      prices.each_cons(2).all? { |older, newer| newer <= older }
    end

    # Family net savings over roughly the last three months, in CNY. Nil when
    # the family spent more than it saved or no rate is available.
    def recent_surplus
      @recent_surplus ||= begin
        totals = item.family.income_statement(user: nil)
                     .totals(date_range: SURPLUS_WINDOW_DAYS.days.ago.to_date..on)
        net = totals.income_money - totals.expense_money
        return unless net.amount.positive?

        net = net.exchange_to(WishlistItem::CURRENCY, date: on) unless net.currency.iso_code == WishlistItem::CURRENCY
        net.amount.positive? ? net : nil
      rescue Money::ConversionError, Money::CurrencyMismatchError
        nil
      end
    end

    # The column holds four decimal places, so an implausibly large ratio
    # (a tiny surplus against a large price) is left unreported rather than
    # overflowing the write.
    def price_to_surplus_ratio(price)
      surplus = recent_surplus
      return unless surplus

      ratio = (price / surplus.amount).round(4)
      ratio <= 9_999 ? ratio : nil
    end

    # How much later a linked goal would finish if the price came out of the
    # recent surplus. Display-only; no goal field is written.
    def goal_delay_days(price)
      return unless item.goal && recent_surplus

      days = (price * SURPLUS_WINDOW_DAYS / recent_surplus.amount).ceil
      days <= 1_000_000 ? days : nil
    end
end
