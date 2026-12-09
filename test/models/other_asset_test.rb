require "test_helper"

class OtherAssetTest < ActiveSupport::TestCase
  test "accepts first-wave physical and virtual categories" do
    OtherAsset::SUBTYPES.each_key do |subtype|
      asset = OtherAsset.new(subtype: subtype)

      assert asset.valid?, "#{subtype} should be valid: #{asset.errors.full_messages}"
    end
  end

  test "rejects unknown category" do
    asset = OtherAsset.new(subtype: "spaceship")

    assert_not asset.valid?
    assert_includes asset.errors[:subtype], "is not included in the list"
  end

  test "groups categories into physical and virtual for the form" do
    groups = OtherAsset.subtypes_grouped_for_select

    assert_equal 2, groups.size
    assert_equal OtherAsset.kind_label_for(OtherAsset::PHYSICAL), groups.first.first
    assert_equal OtherAsset.kind_label_for(OtherAsset::VIRTUAL), groups.second.first
    assert_includes groups.first.last.map(&:last), "digital_electronics"
    assert_includes groups.second.last.map(&:last), "domain_names"
  end

  test "keeps only metadata keys allowed for the category" do
    asset = OtherAsset.new(
      subtype: "digital_electronics",
      item_metadata: { "storage" => "256GB", "color" => "black", "ignored" => "x", "platform" => "steam" }
    )

    assert asset.valid?
    assert_equal({ "storage" => "256GB", "color" => "black" }, asset.item_metadata)
  end

  test "clears metadata keys when category has none" do
    asset = OtherAsset.new(
      subtype: "other_physical",
      item_metadata: { "storage" => "256GB" }
    )

    assert asset.valid?
    assert_equal({}, asset.item_metadata)
  end

  test "rejects unknown condition" do
    asset = OtherAsset.new(condition: "mint")

    assert_not asset.valid?
    assert_includes asset.errors[:condition], "is not included in the list"
  end

  test "physical? and virtual? follow the category kind" do
    assert OtherAsset.new(subtype: "watches").physical?
    assert OtherAsset.new(subtype: "domain_names").virtual?
    assert_not OtherAsset.new(subtype: nil).physical?
  end
end
