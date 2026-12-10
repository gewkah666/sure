class AddAdviceToWishlistQuotes < ActiveRecord::Migration[8.1]
  def change
    add_column :wishlist_quotes, :conclusion, :string
    add_column :wishlist_quotes, :explanation, :text
    add_column :wishlist_quotes, :days_observed, :integer
    add_column :wishlist_quotes, :price_to_surplus_ratio, :decimal, precision: 8, scale: 4
    add_column :wishlist_quotes, :goal_delay_days, :integer

    add_check_constraint :wishlist_quotes,
      "conclusion IS NULL OR conclusion IN ('waiting', 'already_owned', 'above_target', 'falling', 'suitable', 'observing')",
      name: "wishlist_quotes_conclusion_check"
    add_check_constraint :wishlist_quotes,
      "days_observed IS NULL OR days_observed >= 0",
      name: "wishlist_quotes_days_observed_check"
    add_check_constraint :wishlist_quotes,
      "price_to_surplus_ratio IS NULL OR price_to_surplus_ratio >= 0",
      name: "wishlist_quotes_surplus_ratio_check"
    add_check_constraint :wishlist_quotes,
      "goal_delay_days IS NULL OR goal_delay_days >= 0",
      name: "wishlist_quotes_goal_delay_check"
  end
end
