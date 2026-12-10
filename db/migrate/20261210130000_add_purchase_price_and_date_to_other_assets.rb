# GNI-17: decouple an Other Asset's purchase price from its current value.
#
# The purchase price and purchase date become their own columns, and the
# opening anchor stops carrying the purchase price. A purchase-recorded
# asset's anchor is moved to the new columns, then zeroed and re-dated the
# same way a freshly created Other Asset's anchor is dated, so the account
# balance no longer starts from the purchase price and the item reads as
# "unvalued" until a real valuation arrives. No data is lost: the anchor's
# amount and date become purchase_price / purchase_date.
class AddPurchasePriceAndDateToOtherAssets < ActiveRecord::Migration[8.1]
  def change
    change_table :other_assets, bulk: true do |t|
      t.decimal :purchase_price, precision: 19, scale: 4
      t.date :purchase_date
    end

    reversible do |dir|
      dir.up { decouple_purchase_price_from_opening_anchor }
    end
  end

  private
    def decouple_purchase_price_from_opening_anchor
      OtherAsset.reset_column_information

      OtherAsset.where(purchase_recorded: true).find_each do |asset|
        account = asset.account
        next unless account

        anchor = account.valuations.opening_anchor.includes(:entry).first
        next unless anchor

        entry = anchor.entry
        asset.update_columns(
          purchase_price: entry.amount,
          purchase_date: entry.date
        )

        entry.update_columns(amount: 0, date: default_anchor_date(account, entry))
      end
    end

    # The date a freshly created Other Asset anchor would get: the day before
    # the oldest other entry, or two years ago, whichever is earlier. Always
    # strictly before every other entry, so re-dating the anchor keeps the
    # one-valuation-per-date uniqueness intact and leaves the purchase date
    # free for a same-day valuation.
    def default_anchor_date(account, anchor_entry)
      oldest = account.entries.where.not(id: anchor_entry.id).minimum(:date)

      [ (oldest - 1.day if oldest), 2.years.ago.to_date ].compact.min
    end
end
