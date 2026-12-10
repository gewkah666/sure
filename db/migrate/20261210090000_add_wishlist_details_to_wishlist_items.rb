class AddWishlistDetailsToWishlistItems < ActiveRecord::Migration[8.1]
  def change
    add_column :wishlist_items, :intent, :string, null: false, default: "want"
    add_column :wishlist_items, :target_price, :decimal, precision: 19, scale: 4
    add_column :wishlist_items, :cooling_off_days, :integer, null: false, default: 30
    add_column :wishlist_items, :auto_quote_enabled, :boolean, null: false, default: false
    add_column :wishlist_items, :quote_provider, :string
    add_column :wishlist_items, :quote_interval_days, :integer, null: false, default: 7
    add_column :wishlist_items, :quote_last_synced_on, :date
    add_column :wishlist_items, :quote_last_error, :string
    add_reference :wishlist_items, :replacement_account, type: :uuid, foreign_key: { to_table: :accounts, on_delete: :nullify }
    add_reference :wishlist_items, :goal, type: :uuid, foreign_key: { on_delete: :nullify }

    add_check_constraint :wishlist_items,
      "intent IN ('need', 'want', 'replace')",
      name: "wishlist_items_intent_check"
    add_check_constraint :wishlist_items,
      "cooling_off_days BETWEEN 0 AND 365",
      name: "wishlist_items_cooling_off_days_check"
    add_check_constraint :wishlist_items,
      "quote_interval_days BETWEEN 1 AND 90",
      name: "wishlist_items_quote_interval_days_check"
    add_check_constraint :wishlist_items,
      "target_price IS NULL OR target_price > 0",
      name: "wishlist_items_target_price_positive"

    add_column :wishlist_quotes, :sampling_note, :text
  end
end
