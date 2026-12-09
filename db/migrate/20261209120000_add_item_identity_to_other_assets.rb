class AddItemIdentityToOtherAssets < ActiveRecord::Migration[8.1]
  def change
    change_table :other_assets, bulk: true do |t|
      t.string :brand
      t.string :model
      t.string :specs
      t.string :condition
      t.string :serial_number
      t.jsonb :item_metadata, null: false, default: {}
    end
  end
end
