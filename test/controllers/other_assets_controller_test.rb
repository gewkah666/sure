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

  test "new form offers immediate valuation when preview features are on" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get new_other_asset_url

    assert_response :success
    assert_select "input[name=?]", "account[accountable_attributes][immediate_valuation]"
  end

  test "new form hides immediate valuation until preview features are on" do
    get new_other_asset_url

    assert_response :success
    assert_select "input[name=?]", "account[accountable_attributes][immediate_valuation]", count: 0
  end

  test "create enqueues a forced lookup when immediate valuation is ticked" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    post other_assets_url, params: {
      account: {
        name: "Used camera",
        balance: 4200,
        currency: "CNY",
        accountable_type: "OtherAsset",
        accountable_attributes: {
          subtype: "cameras_lenses",
          brand: "Sony",
          auto_valuation_enabled: true,
          mainland_china: true,
          valuation_provider: "deepseek",
          immediate_valuation: true
        }
      }
    }

    account = Account.order(:created_at).last
    assert_redirected_to account
    assert_enqueued_with(job: SyncOtherAssetValuationsJob, args: [ { other_asset_id: account.other_asset.id, force: true } ])
    assert_includes flash[:notice], I18n.t("other_assets.create.immediate_valuation_queued")
  end

  test "create skips immediate valuation when the item is not eligible" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    assert_no_enqueued_jobs only: SyncOtherAssetValuationsJob do
      post other_assets_url, params: {
        account: {
          name: "Used camera",
          balance: 4200,
          currency: "CNY",
          accountable_type: "OtherAsset",
          accountable_attributes: {
            subtype: "cameras_lenses",
            brand: "Sony",
            immediate_valuation: true
          }
        }
      }
    end

    account = Account.order(:created_at).last
    assert_redirected_to account
    assert_not account.other_asset.eligible_for_used_price?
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

  test "edit form offers automatic pricing when preview features are on" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get edit_other_asset_url(@account)

    assert_response :success
    assert_select "input[name=?]", "account[accountable_attributes][auto_valuation_enabled]"
    assert_select "input[name=?]", "account[accountable_attributes][valuation_interval_days]"
  end

  test "edit form hides automatic pricing until preview features are on" do
    get edit_other_asset_url(@account)

    assert_response :success
    assert_select "input[name=?]", "account[accountable_attributes][auto_valuation_enabled]", count: 0
  end

  test "refresh queues a forced lookup for an opted-in item" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    use_ai_routes
    @account.update!(currency: "CNY")
    @account.other_asset.update!(auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek")

    assert_enqueued_with(job: SyncOtherAssetValuationsJob, args: [ { other_asset_id: @account.other_asset.id, force: true } ]) do
      post refresh_valuation_other_asset_path(@account)
    end

    assert_redirected_to account_path(@account)
  end

  test "refresh does nothing until automatic pricing is on" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    use_ai_routes

    assert_no_enqueued_jobs only: SyncOtherAssetValuationsJob do
      post refresh_valuation_other_asset_path(@account)
    end

    assert_redirected_to account_path(@account)
  end

  test "refresh stays behind the preview gate" do
    @account.update!(currency: "CNY")
    @account.other_asset.update!(auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek")

    assert_no_enqueued_jobs only: SyncOtherAssetValuationsJob do
      post refresh_valuation_other_asset_path(@account)
    end

    assert_redirected_to root_path
  end

  test "overview shows a failed lookup when preview pricing is on" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @account.update!(currency: "CNY")
    @account.other_asset.update!(
      auto_valuation_enabled: true, mainland_china: true, valuation_provider: "deepseek",
      valuation_last_error: "insufficient_sample"
    )

    get account_url(@account, tab: "overview")

    assert_response :success
    assert_match I18n.t("other_assets.tabs.overview.errors.insufficient_sample"), response.body
  end

  test "show overview includes category label" do
    @account.other_asset.update!(subtype: "watches", brand: "Seiko", model: "Presage")

    get account_url(@account, tab: "overview")

    assert_response :success
    assert_match(/Watches/, response.body)
    assert_match(/Seiko Presage/, response.body)
  end

  test "overview shows an unvalued item as unvalued with no gain" do
    account = @user.family.accounts.create_and_sync(
      { name: "Unvalued camera", balance: 0, currency: "USD", accountable_type: "OtherAsset",
        accountable_attributes: { subtype: "cameras_lenses", brand: "Sony", initial_balance: 1200, purchase_date: 1.month.ago.to_date } },
      skip_initial_sync: true
    )

    get account_url(account, tab: "overview")

    assert_response :success
    assert_match I18n.t("accounts.purchase.unvalued"), response.body
    assert_no_match I18n.t("accounts.purchase.difference"), response.body
  end

  test "overview shows the current value and difference once valued" do
    account = @user.family.accounts.create_and_sync(
      { name: "Valued camera", balance: 0, currency: "USD", accountable_type: "OtherAsset",
        accountable_attributes: { subtype: "cameras_lenses", brand: "Sony", initial_balance: 1200, purchase_date: 1.month.ago.to_date } },
      skip_initial_sync: true
    )
    account.set_current_balance(900)

    get account_url(account, tab: "overview")

    assert_response :success
    assert_no_match I18n.t("accounts.purchase.unvalued"), response.body
    assert_match I18n.t("accounts.purchase.difference"), response.body
    assert_match I18n.t("accounts.purchase.price"), response.body
  end

  test "overview hides the purchase price block until a price is recorded" do
    account = @user.family.accounts.create_and_sync(
      { name: "Unpriced camera", balance: 0, currency: "USD", accountable_type: "OtherAsset",
        accountable_attributes: { subtype: "cameras_lenses", brand: "Sony" } },
      skip_initial_sync: true
    )

    get account_url(account, tab: "overview")

    assert_response :success
    assert_no_match I18n.t("accounts.purchase.price"), response.body
    assert_no_match I18n.t("accounts.purchase.date"), response.body

    account.other_asset.update!(initial_balance: 1200, purchase_date: 1.month.ago.to_date)

    get account_url(account, tab: "overview")

    assert_response :success
    assert_match I18n.t("accounts.purchase.price"), response.body
    assert_match I18n.t("accounts.purchase.date"), response.body
  end
end
