# Let an external agent create a wishlist item through MCP.
#
# A wishlist item created from the web form identifies itself by category,
# brand and model; the MCP tool instead takes one required free-text `name`,
# which is also the idempotency key (another observing item in the same family
# with the same name is returned as a duplicate instead of being created).
# `note` is a free-form note and `source` is the reference source (for example
# a product page URL) the user saw the item on. Web-created rows leave these
# three columns nil and keep deriving their display name from brand and model.
class AddNameNoteAndSourceToWishlistItems < ActiveRecord::Migration[8.1]
  def change
    add_column :wishlist_items, :name, :string
    add_column :wishlist_items, :note, :text
    add_column :wishlist_items, :source, :string
  end
end
