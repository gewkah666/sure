class CreateWishlistItemsAndQuotes < ActiveRecord::Migration[8.1]
  def change
    create_table :wishlist_items, id: :uuid do |t|
      t.references :family, null: false, type: :uuid, foreign_key: true
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :status, null: false, default: "observing"
      t.string :subtype
      t.string :brand
      t.string :model
      t.string :specs
      t.string :condition
      t.string :serial_number
      t.jsonb :item_metadata, null: false, default: {}
      t.timestamps
    end

    add_index :wishlist_items, [ :family_id, :status ]
    add_check_constraint :wishlist_items,
      "status IN ('observing', 'paused', 'purchased', 'abandoned')",
      name: "wishlist_items_status_check"

    create_table :wishlist_quotes, id: :uuid do |t|
      t.references :wishlist_item, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.decimal :price, precision: 19, scale: 4, null: false
      t.decimal :price_low, precision: 19, scale: 4
      t.decimal :price_high, precision: 19, scale: 4
      t.string :confidence
      t.jsonb :samples, null: false, default: []
      t.date :observed_on, null: false
      t.text :source, null: false
      t.timestamps
    end

    add_index :wishlist_quotes, [ :wishlist_item_id, :observed_on ]
    add_check_constraint :wishlist_quotes, "price > 0", name: "wishlist_quotes_price_positive"
  end
end
