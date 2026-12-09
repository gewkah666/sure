class AddUsedPriceFieldsToOtherAssets < ActiveRecord::Migration[8.1]
  def change
    change_table :other_assets, bulk: true do |t|
      t.boolean :auto_valuation_enabled, null: false, default: false
      t.boolean :mainland_china, null: false, default: false
      t.string :valuation_provider
      t.integer :valuation_interval_days, null: false, default: 7
      t.date :valuation_last_synced_on
      t.string :valuation_confidence
      t.decimal :valuation_price_low, precision: 19, scale: 4
      t.decimal :valuation_price_high, precision: 19, scale: 4
      t.text :valuation_last_error
      t.jsonb :valuation_samples, null: false, default: []
    end

    add_index :other_assets, :valuation_last_synced_on,
      order: { valuation_last_synced_on: "ASC NULLS FIRST" },
      where: "auto_valuation_enabled AND valuation_provider IS NOT NULL",
      name: "index_other_assets_on_used_price_sync"

    add_check_constraint :other_assets,
      "valuation_provider IS NULL OR valuation_provider IN ('deepseek')",
      name: "other_assets_valuation_provider_check"
    add_check_constraint :other_assets,
      "valuation_interval_days BETWEEN 1 AND 90",
      name: "other_assets_valuation_interval_check"
    add_check_constraint :other_assets,
      "auto_valuation_enabled = false OR (valuation_provider IS NOT NULL AND mainland_china = true)",
      name: "other_assets_auto_valuation_check"
  end
end
