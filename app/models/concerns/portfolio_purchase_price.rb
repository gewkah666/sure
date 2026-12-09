# Investment and crypto accounts do not keep a second account-level purchase
# price once they have trades. The purchase figure is the cost of the open
# positions, which market-price updates do not rewrite. With no trades, the
# optional whole-account price stands in until a trade arrives.
module PortfolioPurchasePrice
  extend ActiveSupport::Concern

  included do
    validates :account_purchase_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
    validate :purchased_on_not_after_valuations, if: -> { will_save_change_to_account_purchased_on? && account_purchased_on.present? }
    after_save :forget_purchase_price
  end

  def reload(*)
    forget_purchase_price
    super
  end

  def purchase_price
    return @purchase_price if defined?(@purchase_price)

    @purchase_price = if trades_take_precedence?
      trade_cost_total
    elsif account_purchase_price.nil? || account.nil?
      nil
    else
      Money.new(account_purchase_price, account.currency)
    end
  end

  def purchase_date
    return nil if trades_take_precedence? || account_purchase_price.nil?

    account_purchased_on
  end

  def trend
    return @trend if defined?(@trend)

    price = purchase_price
    @trend = price && account ? Trend.new(current: account.balance_money, previous: price) : nil
  end

  def trades_take_precedence?
    return @trades_take_precedence if defined?(@trades_take_precedence)

    @trades_take_precedence = account&.trades&.exists? || false
  end

  private
    def trade_cost_total
      holdings = latest_holdings.to_a
      return nil if holdings.empty?

      # One replay for every position that has no stored cost, matching the
      # holdings list. Per-row avg_cost would query trades once per position.
      Holding.preload_avg_costs(holdings)

      total = holdings.sum(BigDecimal(0)) do |holding|
        unit = holding.avg_cost
        next BigDecimal(0) unless unit

        holding.qty * unit.amount
      end
      Money.new(total, account.currency)
    end

    def latest_holdings
      account.holdings
             .select("DISTINCT ON (holdings.security_id) holdings.*")
             .order("holdings.security_id, holdings.date DESC")
    end

    def purchased_on_not_after_valuations
      earliest = account&.entries&.valuations&.minimum(:date)
      return if earliest.nil? || account_purchased_on <= earliest

      errors.add(:account_purchased_on, :must_precede_entries)
    end

    def forget_purchase_price
      remove_instance_variable(:@purchase_price) if defined?(@purchase_price)
      remove_instance_variable(:@trend) if defined?(@trend)
      remove_instance_variable(:@trades_take_precedence) if defined?(@trades_take_precedence)
    end

    def ignored_enrichable_attributes
      super + %w[account_purchase_price account_purchased_on]
    end
end

# One cost lookup for every investment and crypto account in a family.
# List rows, including the sidebar on other pages, share it. Walking each
# account's trades would add a query per account to pages that only list them.
class PortfolioPurchasePrice::Totals
  def self.for(family)
    return new(nil) unless family

    store = Current.portfolio_purchase_totals ||= {}
    store[family.id] ||= new(family).tap(&:load)
  end

  def initialize(family)
    @family = family
    @prices = {}
  end

  def price_for(account)
    @prices[account.id]
  end

  def load
    return self unless @family

    accounts = @family.accounts.where(accountable_type: %w[Investment Crypto]).includes(:accountable).to_a
    return self if accounts.empty?

    with_trades = Entry.where(account_id: accounts.map(&:id), entryable_type: "Trade").distinct.pluck(:account_id).to_set
    holdings = if with_trades.any?
      Holding.where(account_id: with_trades.to_a)
        .select("DISTINCT ON (holdings.account_id, holdings.security_id) holdings.*")
        .order(Arel.sql("holdings.account_id, holdings.security_id, holdings.date DESC"))
        .to_a
    else
      []
    end
    Holding.preload_avg_costs(holdings) if holdings.any?

    sums = {}
    holdings.each do |holding|
      sums[holding.account_id] ||= BigDecimal(0)
      unit = holding.avg_cost
      sums[holding.account_id] += holding.qty * unit.amount if unit
    end

    accounts.each do |account|
      if with_trades.include?(account.id)
        total = sums[account.id]
        @prices[account.id] = Money.new(total, account.currency) if total
      elsif (amount = account.accountable&.account_purchase_price)
        @prices[account.id] = Money.new(amount, account.currency)
      end
    end
    self
  end
end
