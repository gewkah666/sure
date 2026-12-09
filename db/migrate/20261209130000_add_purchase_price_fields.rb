class AddPurchasePriceFields < ActiveRecord::Migration[8.1]
  def change
    add_column :other_assets, :purchase_recorded, :boolean, null: false, default: false

    change_table :investments, bulk: true do |t|
      t.decimal :account_purchase_price, precision: 19, scale: 4
      t.date :account_purchased_on
    end

    change_table :cryptos, bulk: true do |t|
      t.decimal :account_purchase_price, precision: 19, scale: 4
      t.date :account_purchased_on
    end
  end
end
