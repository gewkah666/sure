class CryptosController < ApplicationController
  include AccountableResource

  permitted_accountable_attributes :id, :subtype, :tax_treatment, :account_purchase_price, :account_purchased_on
end
