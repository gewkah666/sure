class OtherAssetsController < ApplicationController
  include AccountableResource

  permitted_accountable_attributes(
    :id, :subtype, :brand, :model, :specs, :condition, :serial_number,
    { item_metadata: {} }
  )
end
