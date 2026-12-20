require "test_helper"

class AccountsPurchaseLineViewTest < ActionView::TestCase
  # The fixture is an Other Asset with no recorded purchase price, so the list
  # row and sidebar render no cost line and no zero or dash placeholder.
  setup do
    @account = accounts(:other_asset)
  end

  test "no purchase price means no cost line in a list row" do
    assert_nil @account.listed_purchase_price

    render partial: "accounts/purchase_line", locals: { account: @account }

    assert_select "p", count: 0
  end

  test "a recorded purchase price shows the cost line" do
    @account.other_asset.update!(initial_balance: 1200, purchase_date: 1.month.ago.to_date)

    render partial: "accounts/purchase_line", locals: { account: @account }

    assert_select "p", text: /#{Regexp.escape(I18n.t("accounts.purchase.price_short"))}/
  end
end
