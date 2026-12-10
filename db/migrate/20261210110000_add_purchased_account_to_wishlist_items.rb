class AddPurchasedAccountToWishlistItems < ActiveRecord::Migration[8.1]
  def change
    add_reference :wishlist_items, :purchased_account,
      type: :uuid, foreign_key: { to_table: :accounts, on_delete: :nullify }
  end
end
