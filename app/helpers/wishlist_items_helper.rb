module WishlistItemsHelper
  def wishlist_item_name(item)
    item.display_name
  end

  def wishlist_conclusion_label(quote)
    return if quote.conclusion.blank?

    I18n.t("wishlist_quotes.conclusions.#{quote.conclusion}", default: quote.conclusion.humanize)
  end

  def wishlist_conclusion_tone(quote)
    case quote.conclusion
    when "suitable" then :green
    when "already_owned" then :amber
    when "above_target" then :red
    when "falling" then :indigo
    when "waiting" then :violet
    else :gray
    end
  end

  # The program's explanation for a saved conclusion. The model's note is kept
  # separate and can never replace these lines.
  def wishlist_advice_lines(quote)
    item = quote.wishlist_item
    lines = case quote.conclusion
    when "waiting"
      [ I18n.t("wishlist_quotes.advice.waiting", days: quote.days_observed.to_i) ]
    when "already_owned"
      owned = [ I18n.t("wishlist_quotes.advice.already_owned") ]
      if (account = item.replacement_account || item.held_overlap_account)
        owned << I18n.t("wishlist_quotes.advice.held_value", name: account.name, value: account.balance_money.format)
      end
      owned
    when "above_target"
      [ I18n.t("wishlist_quotes.advice.above_target", target: item.target_price_money&.format) ]
    when "falling"
      [ I18n.t("wishlist_quotes.advice.falling") ]
    when "suitable"
      suitable = [ I18n.t("wishlist_quotes.advice.suitable") ]
      if quote.price_to_surplus_ratio.present?
        suitable << I18n.t("wishlist_quotes.advice.surplus_ratio", percent: (quote.price_to_surplus_ratio * 100).round)
      end
      if quote.goal_delay_days.present? && item.goal
        suitable << I18n.t("wishlist_quotes.advice.goal_delay", days: quote.goal_delay_days, goal: item.goal.name)
      end
      suitable
    when "observing"
      [ I18n.t("wishlist_quotes.advice.observing") ]
    else
      []
    end

    lines.compact_blank
  end
end
