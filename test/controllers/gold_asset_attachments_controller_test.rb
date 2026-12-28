require "test_helper"

class GoldAssetAttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @gold_asset = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 5,
      purchase_price_per_gram: 5000
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Gold with invoice",
      accountable: @gold_asset,
      balance: 30000,
      currency: "EGP",
      owner: @user
    )
  end

  test "uploads and appends attachments" do
    file = fixture_file_upload("profile_image.png", "image/png")

    assert_difference "@gold_asset.attachments.count", 1 do
      post gold_asset_attachments_path(@account), params: { attachments: [ file ] }
    end

    second = fixture_file_upload("square-placeholder.png", "image/png")
    assert_difference "@gold_asset.attachments.count", 1 do
      post gold_asset_attachments_path(@account), params: { attachments: [ second ] }
    end

    assert_equal 2, @gold_asset.attachments.count
  end

  test "rejects unsupported mime types using Marcel detection" do
    file = fixture_file_upload("test.txt", "text/plain")

    assert_no_difference "@gold_asset.attachments.count" do
      post gold_asset_attachments_path(@account), params: { attachments: [ file ] }
    end
  end
end
