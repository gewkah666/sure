require "test_helper"

class WishlistItemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    @user = users(:family_admin)
    sign_in @user
    @family = @user.family
    @item = @family.wishlist_items.create!(
      user: @user, subtype: "watches", brand: "Seiko", model: "SARB033",
      intent: "want", target_price: 4_200
    )
  end

  test "the wishlist is behind the preview gate" do
    get wishlist_items_url

    assert_redirected_to root_path
  end

  test "index lists the family's items by status" do
    enable_preview(@user)

    get wishlist_items_url

    assert_response :success
    assert_select "h1", text: I18n.t("wishlist_items.index.title")
    assert_select "a[href=?]", wishlist_item_path(@item)
    assert_select "body", text: /Seiko SARB033/
  end

  test "a member can add an item with identity, intent, price and quote settings" do
    member = users(:family_member)
    enable_preview(member)
    sign_in member

    assert_difference "WishlistItem.count", 1 do
      post wishlist_items_url, params: {
        wishlist_item: {
          subtype: "cameras_lenses",
          brand: "Sony",
          model: "A7IV",
          specs: "body only",
          condition: "good",
          serial_number: "SN-1",
          item_metadata: { mount: "E-mount", storage: "ignored" },
          intent: "want",
          target_price: 12_000,
          cooling_off_days: 14,
          auto_quote_enabled: true,
          quote_provider: "deepseek",
          quote_interval_days: 10
        }
      }
    end

    item = WishlistItem.order(:created_at).last
    assert_redirected_to wishlist_item_path(item)
    assert_equal users(:family_member), item.user
    assert_equal "cameras_lenses", item.subtype
    assert_equal({ "mount" => "E-mount" }, item.item_metadata)
    assert_equal 12_000.to_d, item.target_price
    assert_equal 14, item.cooling_off_days
    assert item.auto_quote_enabled?
    assert_equal "deepseek", item.quote_provider
    assert_equal 10, item.quote_interval_days
  end

  test "a replacement item can be selected for a replace intent" do
    enable_preview(@user)

    patch wishlist_item_url(@item), params: {
      wishlist_item: { intent: "replace", replacement_account_id: accounts(:other_asset).id }
    }

    assert_redirected_to wishlist_item_path(@item)
    assert_equal accounts(:other_asset), @item.reload.replacement_account
  end

  test "a linked goal is shown without changing the goal" do
    enable_preview(@user)
    @item.update!(goal: goals(:vacation_italy))
    before = [ goals(:vacation_italy).current_balance, goals(:vacation_italy).progress_percent ]

    get wishlist_item_url(@item)

    assert_response :success
    assert_select "a[href=?]", goal_path(goals(:vacation_italy))
    assert_equal before, [ goals(:vacation_italy).reload.current_balance, goals(:vacation_italy).progress_percent ]
  end

  test "quote history is shown newest first" do
    enable_preview(@user)
    older = @item.quotes.create!(
      price: 4_500, samples: [ { "platform" => "Xianyu" } ], observed_on: 2.weeks.ago.to_date,
      source: "older", sampling_note: "Older note"
    )
    newer = @item.quotes.create!(
      price: 4_100, samples: [ { "platform" => "Xianyu" } ], observed_on: Date.current,
      source: "newer", sampling_note: "Newer note"
    )

    get wishlist_item_url(@item)

    assert_response :success
    older_position = response.body.index(older.sampling_note)
    newer_position = response.body.index(newer.sampling_note)
    assert newer_position < older_position
    assert_select "body", text: /Newer note/
  end

  test "the latest quote shows the program conclusion and the model note separately" do
    enable_preview(@user)
    @item.update!(created_at: 40.days.ago, target_price: 4_000, goal: goals(:vacation_italy))
    @item.quotes.create!(
      price: 3_900,
      samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => "3900.0", "observed_on" => Date.current.iso8601, "url" => "https://example.test/listing" } ],
      observed_on: Date.current,
      source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{Date.current.iso8601} (grade: B)",
      conclusion: "suitable",
      explanation: "Two Xianyu listings, excellent condition",
      days_observed: 40,
      price_to_surplus_ratio: 0.13,
      goal_delay_days: 12
    )

    get wishlist_item_url(@item)

    assert_response :success
    assert_select "body", text: /#{I18n.t("wishlist_quotes.conclusions.suitable")}/
    assert_select "body", text: /#{I18n.t("wishlist_quotes.advice.suitable")}/
    assert_select "body", text: /13%/
    assert_select "body", text: /12 days/
    assert_select "body", text: /Two Xianyu listings/
  end

  test "a member can pause, resume and abandon an item" do
    enable_preview(@user)

    patch pause_wishlist_item_url(@item)
    assert @item.reload.paused?

    patch resume_wishlist_item_url(@item)
    assert @item.reload.observing?

    assert_no_difference [ "Account.count", "Entry.count" ] do
      patch abandon_wishlist_item_url(@item)
    end
    assert @item.reload.abandoned?
  end

  test "an invalid transition is refused" do
    enable_preview(@user)
    @item.update!(status: "abandoned")

    patch pause_wishlist_item_url(@item)

    assert_redirected_to wishlist_item_path(@item)
    assert_equal "abandoned", @item.reload.status
  end

  test "the purchase form shows the latest quote" do
    enable_preview(@user)
    @item.quotes.create!(
      price: 3_900,
      samples: [ { "platform" => "Xianyu", "title" => "Seiko SARB033", "price" => "3900.0", "observed_on" => Date.current.iso8601, "url" => "https://example.test/listing" } ],
      observed_on: Date.current,
      source: "estimated: Xianyu, Seiko SARB033, https://example.test/listing, #{Date.current.iso8601} (grade: B)"
    )

    get purchase_wishlist_item_url(@item)

    assert_response :success
    assert_select "body", text: /3,900/
    assert_select "form[action=?]", purchase_wishlist_item_path(@item)
  end

  test "confirming a purchase creates the held item" do
    enable_preview(@user)

    assert_difference -> { Account.count } => 1, -> { OtherAsset.count } => 1 do
      post purchase_wishlist_item_url(@item), params: {
        purchase: { paid_amount: "4200", purchased_on: Date.current.iso8601 }
      }
    end

    asset = OtherAsset.order(:created_at).last
    account = asset.account
    assert_redirected_to account_path(account)
    assert_equal 4_200.to_d, account.opening_anchor_balance
    assert_equal 0, account.balance
    assert @item.reload.purchased?
    assert_equal account, @item.purchased_account
    assert_not @item.auto_quote_enabled?
  end

  test "confirming without an amount or quote is refused" do
    enable_preview(@user)

    assert_no_difference "Account.count" do
      post purchase_wishlist_item_url(@item), params: { purchase: { paid_amount: "" } }
    end

    assert_redirected_to wishlist_item_path(@item)
    assert_equal I18n.t("wishlist_items.purchase.errors.missing_purchase_price"), flash[:alert]
    assert @item.reload.observing?
  end

  test "a guest cannot purchase" do
    guest = family_guest
    enable_preview(guest)
    sign_in guest

    get purchase_wishlist_item_url(@item)
    assert_redirected_to accounts_path

    assert_no_difference "Account.count" do
      post purchase_wishlist_item_url(@item), params: { purchase: { paid_amount: "4200" } }
    end
    assert_redirected_to accounts_path
  end

  test "a guest can read but cannot write" do
    guest = family_guest
    enable_preview(guest)
    sign_in guest

    get wishlist_items_url
    assert_response :success

    get wishlist_item_url(@item)
    assert_response :success
    assert_select "a[href=?]", edit_wishlist_item_path(@item), count: 0

    assert_no_difference "WishlistItem.count" do
      post wishlist_items_url, params: { wishlist_item: { brand: "Guest", model: "Nope" } }
    end
    assert_redirected_to accounts_path

    patch wishlist_item_url(@item), params: { wishlist_item: { model: "Changed" } }
    assert_redirected_to accounts_path
    assert_equal "SARB033", @item.reload.model

    patch pause_wishlist_item_url(@item)
    assert_redirected_to accounts_path
    assert @item.reload.observing?
  end

  test "the new form calls out that a wishlist item does not affect an account" do
    enable_preview(@user)

    get new_wishlist_item_url

    assert_response :success
    assert_select "body", text: /#{I18n.t("wishlist_items.new.subtitle")}/
  end

  private
    def enable_preview(user)
      user.update!(preferences: (user.preferences || {}).merge("preview_features_enabled" => true))
    end
end
