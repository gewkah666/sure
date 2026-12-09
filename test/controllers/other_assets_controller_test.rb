require "test_helper"

class OtherAssetsControllerTest < ActionDispatch::IntegrationTest
  include AccountableResourceInterfaceTest

  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
    @account = accounts(:other_asset)
  end

  test "new form lists physical and virtual category groups" do
    get new_other_asset_url

    assert_response :success
    assert_select "select[name=?]", "account[accountable_attributes][subtype]" do
      assert_select "optgroup[label=?]", I18n.t("other_assets.kinds.physical")
      assert_select "optgroup[label=?]", I18n.t("other_assets.kinds.virtual")
      assert_select "option[value=digital_electronics]"
      assert_select "option[value=domain_names]"
    end
  end

  test "create stores item identity and category metadata" do
    assert_difference -> { Account.count } => 1, -> { OtherAsset.count } => 1 do
      post other_assets_url, params: {
        account: {
          name: "Used camera",
          balance: 4200,
          currency: "CNY",
          accountable_type: "OtherAsset",
          accountable_attributes: {
            subtype: "cameras_lenses",
            brand: "Sony",
            model: "A7IV",
            specs: "body only",
            condition: "good",
            serial_number: "SN-1",
            item_metadata: { focal_length: "", mount: "E-mount", ignored: "nope" }
          }
        }
      }
    end

    account = Account.order(:created_at).last
    asset = account.other_asset

    assert_redirected_to account
    assert_equal "cameras_lenses", asset.subtype
    assert_equal "Sony", asset.brand
    assert_equal "A7IV", asset.model
    assert_equal "body only", asset.specs
    assert_equal "good", asset.condition
    assert_equal "SN-1", asset.serial_number
    assert_equal({ "mount" => "E-mount" }, asset.item_metadata)
    assert_equal 4200, account.balance
  end

  test "update changes category without adding an accountable type" do
    patch other_asset_url(@account), params: {
      account: {
        name: @account.name,
        accountable_attributes: {
          id: @account.other_asset.id,
          subtype: "software_licenses",
          brand: "JetBrains",
          model: "All Products",
          item_metadata: { license_type: "personal", seats: "1" }
        }
      }
    }

    @account.reload
    asset = @account.other_asset

    assert_redirected_to account_path(@account)
    assert_equal "OtherAsset", @account.accountable_type
    assert_equal "software_licenses", asset.subtype
    assert_equal({ "license_type" => "personal", "seats" => "1" }, asset.item_metadata)
    assert_equal "Software", @account.short_subtype_label
  end

  test "show overview includes category label" do
    @account.other_asset.update!(subtype: "watches", brand: "Seiko", model: "Presage")

    get account_url(@account, tab: "overview")

    assert_response :success
    assert_match(/Watches/, response.body)
    assert_match(/Seiko Presage/, response.body)
  end
end
