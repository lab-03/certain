require "test_helper"

class GoldAssetAttachmentAuthorizationTest < ActionDispatch::IntegrationTest
  setup do
    @user_a = users(:family_admin)
    @user_b = users(:empty)
    @gold_asset = GoldAsset.create!(
      subtype: "coin",
      karat: "gold_pound",
      coin_quantity: 1,
      purchase_price_per_gram: 40000
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Protected gold",
      accountable: @gold_asset,
      balance: 42000,
      currency: "EGP",
      owner: @user_a
    )
    @gold_asset.attachments.attach(
      io: StringIO.new("%PDF-1.4 gold invoice"),
      filename: "invoice.pdf",
      content_type: "application/pdf"
    )
    @attachment = @gold_asset.attachments.first
  end

  test "same family can access gold asset attachments" do
    sign_in @user_a

    get rails_blob_path(@attachment)
    assert_response :redirect
  end

  test "another family cannot access gold asset attachments" do
    sign_in @user_b

    get rails_blob_path(@attachment)
    assert_response :not_found
  end
end
