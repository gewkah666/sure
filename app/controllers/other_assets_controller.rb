class OtherAssetsController < ApplicationController
  include AccountableResource

  permitted_accountable_attributes(
    :id, :subtype, :brand, :model, :specs, :condition, :serial_number,
    :initial_balance, :initial_balance_shown, :purchase_date,
    { item_metadata: {} }
  )
end
